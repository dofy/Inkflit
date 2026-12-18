"""CLI-only regression tests. Never start AppKit, the observer or the app."""
import contextlib
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from native_guard import Failed, supervise


# Both halves use ordinary Python processes and files in a fresh directory.
MONITOR = """
import os, pathlib, select, sys, time
root = pathlib.Path(sys.argv[1])
mode = sys.argv[2]
if mode == 'startup': sys.exit(1)
if mode == 'startup-hang': time.sleep(5)
if mode == 'malformed': os.write(1, b'?'); sys.exit(1)
(root/'ready').touch()
os.write(1, b'R')
while True:
    if select.select([0], [], [], .01)[0]:
        if os.read(0, 1) != b'F' or mode == 'late': sys.exit(1)
        if mode == 'final-stall': time.sleep(5)
        if mode == 'bad-report':
            os.write(int(os.environ['INKFLIT_GUARD_REPORT_FD']), b'Pointer changes final count=0 private-data\\n')
        elif mode != 'no-report':
            os.write(int(os.environ['INKFLIT_GUARD_REPORT_FD']), b'Pointer changes final count=0 first_ms=- last_ms=- elapsed_ms=1\\n')
        if mode == 'lost-after-report': sys.exit(1)
        os.write(1, b'D?' if mode == 'bad-final' else b'D')
        if mode == 'failed-exit': sys.exit(2)
        if mode == 'hung-exit': time.sleep(5)
        break
    os.write(1, b'.')
    if (root/'armed').exists():
        if mode == 'death': sys.exit(1)
        if mode == 'bad-heartbeat': os.write(1,b'?')
        if mode == 'stall': time.sleep(5)
        if mode == 'alarm':
            import signal
            os.write(int(os.environ["INKFLIT_GUARD_REPORT_FD"]), b"Abort test process activated\\n")
            os.killpg(int(sys.argv[3]), signal.SIGKILL)
            sys.exit(2)
"""

QUEUE = """
import pathlib, sys, time, subprocess
root = pathlib.Path(sys.argv[1])
assert (root/'ready').exists()
(root/'started').touch()
if sys.argv[2] == 'fail': sys.exit(7)
if sys.argv[2] == 'move':
    (root/'armed').touch()
    for _ in range(200):
        if (root/'sampled').exists(): break
        time.sleep(.01)
    else: sys.exit(8)
if sys.argv[2] in ('alarm','death','stall','invalid','missing','lost','identity','bad-heartbeat'):
    subprocess.run([sys.executable,'-c',
        'import os,sys,time,pathlib; pid=pathlib.Path(sys.argv[1]); pid.write_text(str(os.getpid())); pid.with_name("armed").touch(); time.sleep(10)',
        str(root/'pid')], check=True)
(root/'next').touch()
"""


class Supervision(unittest.TestCase):
    def run_queue(self, root, mode):
        monitor = [sys.executable, "-c", MONITOR, str(root), mode]
        if mode.startswith("swift-"):
            monitor = [fixture, str(root)]
            mode = mode.removeprefix("swift-")
            (root/"scenario").write_text(mode)
        self.output = io.StringIO()
        with contextlib.redirect_stderr(self.output):
            return supervise([sys.executable, "-c", QUEUE, str(root), mode],
                             monitor, os.environ, startup_timeout=1 if mode == "startup-hang" else 5)

    def test_pointer_changes_continue(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.assertEqual(self.run_queue(root, "swift-move"), 0)
            self.assertTrue((root/"next").exists())
            log = self.output.getvalue()
            details = re.findall(r"^WARN pointer position changed count=(\d+) at_ms=(\d+)$", log, re.M)
            self.assertEqual([int(n) for n, _ in details], [1, 2, 3, 4])
            times = [int(t) for _, t in details]
            summary = re.search(r"^Pointer changes final count=6 first_ms=(\d+) last_ms=(\d+) elapsed_ms=(\d+)$", log, re.M)
            self.assertIsNotNone(summary, log)
            first, last, elapsed = map(int, summary.groups())
            self.assertEqual(first, times[0])
            self.assertEqual(sorted(times + [last, elapsed]), times + [last, elapsed])
            self.assertNotIn("test.unique", log)
            self.assertNotIn("CGPoint", log)
            self.assertIn("Native guard completed final sample", log)

    def test_pointer_at_final_sample(self):
        with tempfile.TemporaryDirectory() as directory:
            self.assertEqual(self.run_queue(Path(directory), "swift-final"), 0)
            log = self.output.getvalue()
            self.assertRegex(log, r"WARN pointer position changed count=1 at_ms=(\d+)\n"
                                  r"Pointer changes final count=1 first_ms=\1 last_ms=\1 elapsed_ms=\1\n")

    def expect_abort(self, root, mode, phase, reason):
        with self.assertRaises(Failed) as caught:
            self.run_queue(root, mode)
        failure = caught.exception
        # Check the primary error before inspecting any optional artifact.
        self.assertEqual((failure.phase, failure.reason), (phase, reason), str(failure))
        self.assertTrue(failure.reaped)
        self.assertGreater(failure.group, 1)
        with self.assertRaises(ProcessLookupError):
            os.killpg(failure.group, 0)

    def test_cannot_start(self):
        for mode, reason in {
            "startup": "guard exited without final sample",
            "startup-hang": "guard stalled",
            "malformed": "invalid guard heartbeat",
            "swift-baseline": "pointer unavailable",
        }.items():
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                self.expect_abort(root, mode, "startup", reason)
                self.assertFalse((root/"started").exists())
                self.assertIn("Total unknown", self.output.getvalue())
                self.assertNotIn("count=0", self.output.getvalue())

    def test_abort_group_only(self):
        bystander = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"])
        try:
            for mode, reason in {
                "alarm": "test process activated",
                "death": "guard exited without final sample",
                "stall": "guard stalled",
                "bad-heartbeat": "invalid guard heartbeat",
                "swift-alarm": "test process activated",
                "swift-invalid": "pointer unavailable",
                "swift-missing": "pointer unavailable",
                "swift-identity": "application identity unavailable",
                "swift-lost": "guard exited without final sample",
            }.items():
                with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    self.expect_abort(root, mode, "running", reason)
                    self.assertTrue((root/"armed").is_file(), "injection never armed")
                    pid = int((root/"pid").read_text())
                    for _ in range(100):
                        try:
                            os.kill(pid, 0)
                        except ProcessLookupError:
                            break
                        time.sleep(.01)
                    else:
                        self.fail("grandchild survived abort")
                    self.assertFalse((root/"next").exists())
                    self.assertIsNone(bystander.poll())
                    log = self.output.getvalue()
                    self.assertIn("Total unknown", log)
                    self.assertNotIn("count=0", log)
                    if mode.startswith("swift-"):
                        self.assertRegex(log, r"WARN pointer position changed count=1 at_ms=\d+")
                        if mode != "swift-lost":
                            self.assertRegex(log, r"Pointer changes interrupted count=1 first_ms=(\d+) last_ms=\1 elapsed_ms=\d+")
        finally:
            bystander.terminate()
            bystander.wait(timeout=2)

    def test_final_sample_required(self):
        for mode, reason in {
            "late": "guard exited without final sample",
            "no-report": "guard exited without a final pointer report",
            "bad-report": "invalid final pointer report",
            "lost-after-report": "guard lost after pointer report",
            "final-stall": "guard stalled",
            "bad-final": "invalid guard heartbeat",
            "failed-exit": "guard failed at exit",
            "hung-exit": "guard did not exit",
            "swift-invalid-final": "pointer unavailable",
        }.items():
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                self.expect_abort(Path(directory), mode, "final", reason)
                self.assertIn("Total unknown", self.output.getvalue())
                self.assertNotIn("count=0", self.output.getvalue())
                self.assertNotIn("private-data", self.output.getvalue())

    def test_status(self):
        for mode, status in (("normal", 0), ("fail", 7), ("swift-normal", 0), ("swift-fail", 7)):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                self.assertEqual(self.run_queue(root, mode), status)
                self.assertEqual((root/"next").exists(), status == 0)
                log = self.output.getvalue()
                self.assertRegex(log, r"Pointer changes final count=0 first_ms=- last_ms=- elapsed_ms=\d+")
                self.assertNotIn("WARN", log)


if __name__ == "__main__":
    fixture = sys.argv.pop()
    unittest.main(verbosity=2)

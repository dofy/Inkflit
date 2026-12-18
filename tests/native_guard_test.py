"""CLI-only regression tests. Never start AppKit, the observer or the app."""
import os
from pathlib import Path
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
if mode == 'malformed': os.write(1, b'?')
(root/'ready').touch()
os.write(1, b'R')
while True:
    if select.select([0], [], [], .01)[0]:
        if os.read(0, 1) != b'F' or mode == 'late': sys.exit(1)
        os.write(1, b'D')
        break
    os.write(1, b'.')
    if (root/'pid').exists():
        if mode == 'death': sys.exit(1)
        if mode == 'stall': time.sleep(5)
        if mode == 'alarm':
            import signal
            os.killpg(int(sys.argv[3]), signal.SIGKILL)
            sys.exit(2)
"""

QUEUE = """
import pathlib, sys, time, subprocess
root = pathlib.Path(sys.argv[1])
assert (root/'ready').exists()
(root/'started').touch()
if sys.argv[2] == 'fail': sys.exit(7)
if sys.argv[2] in ('alarm','death','stall'):
    subprocess.run([sys.executable,'-c',
        'import os,sys,time; open(sys.argv[1],"w").write(str(os.getpid())); time.sleep(5)',
        str(root/'pid')], check=True)
(root/'next').touch()
"""


class Supervision(unittest.TestCase):
    def run_queue(self, root, mode):
        monitor = [sys.executable, "-c", MONITOR, str(root), mode]
        if mode.startswith("swift-"):
            monitor = [fixture, str(root)]
            mode = mode.removeprefix("swift-")
        return supervise([sys.executable, "-c", QUEUE, str(root), mode],
                         monitor, os.environ, startup_timeout=1)

    def test_cannot_start(self):
        for mode in ("startup", "startup-hang", "malformed"):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                with self.assertRaises(Failed):
                    self.run_queue(root, mode)
                self.assertFalse((root/"started").exists())

    def test_abort_group_only(self):
        bystander = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(10)"])
        try:
            for mode in ("alarm", "death", "stall", "swift-alarm"):
                with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    with self.assertRaises(Failed):
                        self.run_queue(root, mode)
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
        finally:
            bystander.terminate()
            bystander.wait(timeout=2)

    def test_final_sample_required(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(Failed):
                self.run_queue(Path(directory), "late")

    def test_status(self):
        for mode, status in (("normal", 0), ("fail", 7), ("swift-normal", 0), ("swift-fail", 7)):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                self.assertEqual(self.run_queue(root, mode), status)
                self.assertEqual((root/"next").exists(), status == 0)


if __name__ == "__main__":
    fixture = sys.argv.pop()
    unittest.main()

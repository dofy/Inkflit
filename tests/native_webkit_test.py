"""All roots and processes are synthetic. Never query the system WebKit store."""
from contextlib import redirect_stderr
import io
import os
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import native_webkit as wk
from native_guard import Failed, supervise_native

SOURCE = b'\1[{"action":{"type":"block"},"trigger":{"url-filter":"abc"}}]'
RULE_BYTES = struct.pack("<I5QI2Q", 22, len(SOURCE), 1, 1, 0, 0, 0, 0, 0) + SOURCE + b"xx"


class Artifacts(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.web = self.root / "web"
        self.temp = self.root / "temp"
        self.temp.mkdir()
        self.web.mkdir()
        self.bundle = "local.inkflit.tests.nativetest." + str(uuid.uuid4()).upper()
        self.base = self.web / self.bundle
        self.rule = self.base / "ContentRuleLists" / wk.RULE
        self.services = [self.temp / ("com.apple.WebKit." + name + "+" + self.bundle) for name in wk.SERVICES]
        mock = patch.object(wk, "roots", return_value=(self.web, self.temp))
        mock.start()
        self.addCleanup(mock.stop)
        stream = io.StringIO()
        capture = redirect_stderr(stream)
        capture.__enter__()
        self.addCleanup(capture.__exit__, None, None, None)
        self.addCleanup(self.assert_redacted, stream)

    def assert_redacted(self, stream):
        for private in (str(self.root), self.bundle, "sensitive"):
            self.assertNotIn(private, stream.getvalue())

    def create(self):
        self.rule.parent.mkdir(parents=True)
        self.rule.write_bytes(RULE_BYTES)

    def run_case(self, create):
        with wk.RunArtifacts(self.bundle) as run:
            create()
            run.reaped = True

    def test_known_only(self):
        other = self.web / ("local.inkflit.tests.nativetest." + str(uuid.uuid4()))
        other.mkdir()
        (other / "keep").touch()
        with wk.RunArtifacts(self.bundle) as run:
            self.create()
            for service in self.services:
                service.mkdir()
            run.reaped = True
        self.assertEqual(list(self.web.iterdir()), [other])
        self.assertTrue((other / "keep").exists())
        self.assertFalse(list(self.temp.iterdir()))
        self.run_case(lambda: self.base.mkdir())
        self.assertFalse(self.base.exists())
        self.run_case(lambda: self.rule.parent.mkdir(parents=True))
        self.assertFalse(self.base.exists())

    def test_protected(self):
        with patch.object(wk, "protected", side_effect=lambda info: any(
                p.exists() and os.path.samestat(info, p.stat()) for p in self.services)):
            with patch.object(os, "rmdir", wraps=os.rmdir) as rmdir:
                self.run_case(lambda: [service.mkdir() for service in self.services])
                self.run_case(lambda: None)  # Protected directories also stay excluded on entry.
                rmdir.assert_not_called()
        self.assertTrue(all(service.is_dir() for service in self.services))

    def test_bundle(self):
        for bad in ("", "../" + self.bundle, self.bundle + "/..", self.bundle + "\n",
                    "local.inkflit.tests.nativetest", "local.inkflit.tests.unknown." + uuid.uuid4().hex,
                    "local.inkflit.tests.settings." + "0" * 32, "xyz.phpz.app.inkflit"):
            with self.assertRaises(wk.Unsafe):
                wk.RunArtifacts(bad)
        wk.validate_bundle("local.inkflit.tests.settings." + uuid.uuid4().hex)

    def test_prior_objects(self):
        self.create()
        with self.assertRaises(wk.Unsafe):
            self.run_case(lambda: self.fail("preexisting artifact released"))
        self.assertEqual(self.rule.read_bytes(), RULE_BYTES)
        self.base.rename(self.web / "unrelated")
        self.services[0].mkdir()
        with self.assertRaises(wk.Unsafe):
            self.run_case(lambda: self.fail("preexisting directory released"))
        self.assertTrue(self.services[0].is_dir())

    def test_unknown(self):
        with self.assertRaises(wk.Unsafe), wk.RunArtifacts(self.bundle) as run:
            self.create()
            (self.base / "sensitive").touch()
            self.services[0].mkdir()
            (self.services[0] / "sensitive").touch()
            run.reaped = True
        self.assertTrue(self.rule.is_file())
        self.assertTrue((self.services[0] / "sensitive").is_file())

    def test_previous_file_moved_into_new_directory(self):
        saved = self.temp / "old"
        saved.write_bytes(RULE_BYTES)
        with self.assertRaises(wk.Unsafe), wk.RunArtifacts(self.bundle) as run:
            self.rule.parent.mkdir(parents=True)
            saved.rename(self.rule)
            run.reaped = True
        self.assertEqual(self.rule.read_bytes(), RULE_BYTES)

    def test_unexpected_rule(self):
        with self.assertRaises(wk.Unsafe), wk.RunArtifacts(self.bundle) as run:
            self.create()
            self.rule.write_bytes(b"sensitive")
            run.reaped = True
        self.assertEqual(self.rule.read_bytes(), b"sensitive")

    def test_hard_link(self):
        with self.assertRaises(wk.Unsafe), wk.RunArtifacts(self.bundle) as run:
            self.create()
            os.link(self.rule, self.temp / "sensitive")
            run.reaped = True
        self.assertEqual(self.rule.stat().st_nlink, 2)

    def test_links(self):
        for path in (self.base, self.rule.parent, self.rule, self.services[0]):
            with self.subTest(part=path.name), self.assertRaises((wk.Unsafe, OSError)):
                with wk.RunArtifacts(self.bundle) as run:
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.symlink_to(self.temp)
                    run.reaped = True
            self.assertTrue(path.is_symlink())
            path.unlink()
            if self.base.exists():
                self.base.rename(self.web / uuid.uuid4().hex)
        self.web.rename(self.root / "other")
        self.web.symlink_to(self.root / "other")
        with self.assertRaises(OSError):
            self.run_case(self.create)

    def test_replacements(self):
        for path in (self.rule, self.rule.parent, self.base, self.web):
            with self.subTest(part=path.name), self.assertRaises(wk.Unsafe):
                with wk.RunArtifacts(self.bundle) as run:
                    self.create()
                    run.stop.set()
                    run.worker.join()
                    run.observe()
                    path.rename(self.root / uuid.uuid4().hex)
                    self.rule.parent.mkdir(parents=True, exist_ok=True)
                    self.rule.write_bytes(RULE_BYTES)
                    run.reaped = True
            self.assertTrue(self.rule.is_file())
            self.base.rename(self.root / uuid.uuid4().hex)

    def test_unreaped(self):
        with wk.RunArtifacts(self.bundle):
            self.create()
        self.assertTrue(self.rule.is_file())

    def test_supervisor(self):
        monitor = """
import os, select, sys, time, pathlib
os.write(1,b'R')
while True:
    if select.select([0],[],[],.01)[0]:
        assert os.read(0,1)==b'F'
        os.write(int(os.environ["INKFLIT_GUARD_REPORT_FD"]),
            b'Pointer changes final count=0 first_ms=- last_ms=- elapsed_ms=5\\n')
        os.write(1,b'D')
        break
    if sys.argv[1]=='abort' and pathlib.Path(sys.argv[2]).exists(): sys.exit(1)
    os.write(1,b'.')
"""
        queue = """
import pathlib, sys, time, subprocess
p = pathlib.Path(sys.argv[2])
p.parent.mkdir(parents=True)
p.write_bytes(bytes.fromhex(sys.argv[3]))
if sys.argv[1]=='abort': time.sleep(10)
if sys.argv[1]=='exception': sys.exit(7)
if sys.argv[1]=='timeout':
    try: subprocess.run([sys.executable,'-c','import time;time.sleep(5)'],timeout=.05)
    except subprocess.TimeoutExpired: sys.exit(8)
"""
        for mode, expected in (("pass", 0), ("exception", 7), ("timeout", 8), ("abort", None)):
            with self.subTest(mode=mode):
                command = [sys.executable, "-c", queue, mode, str(self.rule), RULE_BYTES.hex()]
                observer = [sys.executable, self.bundle, "-c", monitor, mode, str(self.rule)]
                # The supervisor verifies monitor[1] == bundle. Wrap only the
                # subprocess constructor to translate that into Python argv.
                import subprocess
                spawn = subprocess.Popen

                def fixture(argv, **options):
                    if argv[:2] == observer[:2]:
                        argv = [argv[0], *argv[2:]]
                    return spawn(argv, **options)

                with patch.object(subprocess, "Popen", side_effect=fixture):
                    def execute():
                        return supervise_native(command, observer, dict(os.environ, INKFLIT_TEST_BUNDLE=self.bundle))
                    if expected is None:
                        with self.assertRaises(Failed) as caught:
                            execute()
                        error = caught.exception
                        self.assertEqual((error.phase, error.reason), ("running", "guard exited without final sample"))
                        self.assertTrue(error.reaped)
                        with self.assertRaises(ProcessLookupError):
                            os.killpg(error.group, 0)
                    else:
                        self.assertEqual(execute(), expected)
                self.assertFalse(self.base.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)

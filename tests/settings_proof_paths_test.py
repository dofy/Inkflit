"""Headless macOS path regression. No AppKit, observer or proof invocation."""
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

scripts = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(scripts))
proof = runpy.run_path(str(scripts / "settings-proof.py"))

# Match the Foundation path operations in NativeDesktop.preflight. The
# executable names below are empty stand-ins and are never launched.
CHECK = """
import Foundation
let root = CommandLine.arguments[1]
let base = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL
func contained(_ path: String) -> Bool {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(base.path + "/")
}
let observer = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
print(contained(root + "/SettingsProof.app"), contained(root + "/store/index.json"),
      contained(root + "-other/index.json"), observer.path == base.appendingPathComponent("FocusGuard").path)
"""


class ProofPaths(unittest.TestCase):
    def fixture(self, parent):
        with patch.object(tempfile, "tempdir", str(parent)):
            root = proof["temporary_root"]()
        for folder in ("home", "tmp", "store", "images"):
            (root / folder).mkdir()
        app = root / proof["APP"]
        app.parent.mkdir(parents=True)
        for path in (app, root / "FocusGuard"):
            path.touch(mode=0o700)
        return root

    def test_missing_index(self):
        for base in (tempfile.gettempdir(), "/tmp"):
            with tempfile.TemporaryDirectory(dir=base) as parent:
                for spelling in (Path(parent), Path(parent).resolve()):
                    root = self.fixture(spelling)
                    proof["check_layout"](root, root.lstat())
                    self.assertFalse((root / "store/index.json").exists())
                    env = dict(os.environ, HOME=str(root / "home"), CFFIXED_USER_HOME=str(root / "home"),
                               TMPDIR=str(root / "tmp"))
                    result = subprocess.check_output(["swift", "-e", CHECK, root, root.resolve() / "FocusGuard"],
                                                     env=env, text=True)
                    self.assertEqual(result.split(), ["true", "true", "false", "true"])

    def test_replacements(self):
        with tempfile.TemporaryDirectory() as parent:
            root = self.fixture(parent)
            original = root.lstat()
            sibling = root.with_name(root.name + "-other")
            sibling.mkdir()
            for name in ("store", "SettingsProof.app/Contents", proof["APP"], "FocusGuard"):
                path = root / name
                saved = path.rename(root / "saved")
                path.symlink_to(sibling if name == "store" else saved)
                with self.assertRaises((OSError, proof["Failed"])):
                    proof["check_layout"](root, original)
                path.unlink()
                saved.rename(path)
            (root / "store/index.json").symlink_to(sibling / "missing")
            with self.assertRaises(proof["Failed"]):
                proof["check_layout"](root, original)
            root.rename(sibling / "old")
            root.mkdir()
            with self.assertRaisesRegex(proof["Failed"], "temporary root changed"):
                proof["check_layout"](root, original)


if __name__ == "__main__":
    unittest.main()

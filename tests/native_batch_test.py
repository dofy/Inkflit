"""Exercise the actual fixture plans and pipes with desktop-free Python and Swift peers."""
import contextlib
from functools import partial
import io
import json
import runpy
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from native_batch import Batch
from native_scenarios import native, recovery, settings, commands, automation_ui


APP = """
import json, os, sys, time
from pathlib import Path
flags = dict(os.environ)
fd = int(flags["INKFLIT_SCENE_FD"])
root = Path(flags["INKFLIT_TEST_ROOT"])
while True:
    name = flags["INKFLIT_SCENE"]
    path = Path(flags["INKFLIT_DATA_PATH"])
    folder = path.parent
    assert folder.is_dir() and root in folder.parents
    with (root/"scenes").open("a") as output:
        print(json.dumps([os.getpid(), name, str(path.relative_to(root)),
                          flags["INKFLIT_SCENE_FRESH"], flags.get("INKFLIT_NATIVE_INDENT")]), file=output)
    if name == "fail": sys.exit(7)
    if name == "early": sys.exit(0)
    if name == "hang": time.sleep(5)
    if name == "wrong": os.write(fd, b"T"); sys.exit(0)
    if name == "en-US": path.write_text(json.dumps(dict(notes=[dict(id="keep")])))
    if name == "scripts":
        moved = folder.parent/"moved"/"notes"
        moved.mkdir(parents=True)
        (moved/"YQ.md").write_text("original")
    if name.startswith("AUTOSAVE"):
        values = ("abcdone","xyztwo") if name == "AUTOSAVE" else ("x"*15+"one","two")
        for file, value in zip(("Zmlyc3Q.md","c2Vjb25k.md"), values):
            (folder/"notes"/file).write_text(value)
    if name == "quit":
        (folder/"notes/YQ.md").write_text("external")
        record = folder/"inkflit-save-conflict-test.json"
        record.touch(mode=0o600)
        record.write_text(json.dumps(dict(bodies=[dict(after="local-alpha")])))
    if name == "quit-merge":
        (folder/"ready-to-quit").touch()
        while not (folder/"request-quit").exists(): time.sleep(.01)
        (folder/"notes/YQ.md").write_text("local-alpha")
        (folder/"notes/Yg.md").write_text("external")
    if name in ("quit", "quit-merge", "order-edit", "scripts", "AUTOSAVE"):
        os.write(fd, b"T")
        break
    os.write(fd, b"S")
    line = input()
    if line == "end": break
    flags = json.loads(line)
"""


class Plans(unittest.TestCase):
    def batch(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        batch = Batch("unused", self.root, {"INKFLIT_TEST_ROOT": str(self.root)})
        batch.command = [sys.executable, "-I", "-B", "-c", APP]
        return batch

    def rows(self):
        return [json.loads(line) for line in (self.root / "scenes").read_text().splitlines()]

    def plan(self, entry, selection, expected):
        with self.batch() as batch, contextlib.redirect_stdout(io.StringIO()):
            entry(batch, selection)
        rows = self.rows()
        self.assertEqual(batch.launches, len(expected))
        self.assertEqual([row[1] for row in rows], " ".join(expected).split())
        self.assertEqual(len(set(row[0] for row in rows)), len(expected))
        groups = []
        previous = None
        seen = {}
        for pid, name, path, fresh, indent in rows:
            if previous != pid:
                groups.append([])
                previous = pid
            groups[-1].append(name)
            if name in ("guide-restart", "quit-restart", "journal-0", "theme-restart", "history-1", "order-restart"):
                self.assertIn(path, seen)
                self.assertNotEqual(pid, seen[path])
            else:
                self.assertNotIn(path, seen)
            seen[path] = pid
            self.assertEqual(fresh == "0", name in ("theme", "theme-restart", "numbers-1", "history-1", "quit-restart"))
            self.assertEqual(indent, name if name in ("spaces2", "spaces4", "tabs") else None)
        self.assertEqual([" ".join(group) for group in groups], expected)

    def test_default(self):
        self.plan(native, "", [
            "attachments spaces2 spaces4 tabs type type-vim files comment layout group boundary plain "
            "AUTOSAVE_STREAM en-US zh-CN zh-TW ja-JP fr-FR regenerate collision reading checklist scripts",
            "guide-restart AUTOSAVE", "journal-1 reopen quit",
            "quit-restart journal-0 rebuild palettes quit-merge",
        ])

    def test_recovery(self):
        self.plan(recovery, "", ["journal-1 reopen quit", "quit-restart journal-0 rebuild palettes quit-merge"])

    def test_specialties(self):
        self.plan(commands, "", ["history-0", "history-1 order-edit", "order-restart default compact"])
        self.plan(commands, "--protection", ["default compact"])
        self.plan(settings, "", ["theme", "theme-restart numbers-0", "numbers-1"])
        self.plan(automation_ui, "", ["github-light github-dark"])
        for flag, scene in [("attachments", "attachments"), ("vim-clipboard", "attachments"),
                            ("focus-probe", "probe"), ("text-scripts", "scripts")]:
            self.plan(native, "--" + flag, [scene])

    def test_abort(self):
        for mode in ("fail", "early", "hang", "wrong"):
            with self.subTest(mode=mode), self.batch() as batch, contextlib.redirect_stdout(io.StringIO()):
                data = self.root / "test" / "index.json"
                data.parent.mkdir()
                batch.run("first", data, timeout=2, check=True)
                app = batch.app
                if mode == "hang":
                    with self.assertRaisesRegex(SystemExit, "hang timed out"):
                        batch.run(mode, data, timeout=.15, check=True)
                else:
                    with self.assertRaisesRegex(RuntimeError, "unexpected scene completion"):
                        batch.run(mode, data, timeout=2, check=True)
                self.assertIsNotNone(app.returncode)
                with self.assertRaisesRegex(RuntimeError, "invalid native batch state"):
                    batch.run("later", data, timeout=2, check=True)
                self.assertEqual([row[1] for row in self.rows()], ["first", mode])

    def test_cleanup_does_not_replace_first_error(self):
        for mode in ("wrong", "hang"):
            with self.subTest(mode=mode), self.batch() as batch, contextlib.redirect_stdout(io.StringIO()):
                data = self.root / "test" / "index.json"
                data.parent.mkdir()
                batch.run("first", data, timeout=2, check=True)
                app, reap = batch.app, batch.reap
                errors = io.StringIO()
                failure = (RuntimeError, "unexpected scene completion") if mode == "wrong" else (SystemExit, "hang timed out")
                with self.assertRaisesRegex(*failure), contextlib.redirect_stderr(errors), \
                        patch.object(batch, "reap", side_effect=OSError("secondary")), batch:
                    batch.run(mode, data, timeout=2 if mode == "wrong" else .15, check=True)
                reap()
                self.assertIsNotNone(app.returncode)
                self.assertEqual(errors.getvalue(), "Native batch cleanup also failed\n" * 2)
                self.assertTrue(batch.failed)


class Receivers(unittest.TestCase):
    def test_only_the_three_l4_receivers_change(self):
        root = Path(__file__).resolve().parents[1]
        bind = runpy.run_path(str(root / "scripts/native-test-sources.py"))["bind_receivers"]
        source = (root / "Sources/AppDelegate.swift").read_text()
        bound = bind(source)
        for role in ("editorHandler", "scriptsHandler", "attachmentHandler"):
            receiver = f"SceneReceiver(self, .{role}, in: NativeBatch.lifetimes)"
            self.assertEqual(bound.count(receiver), 1)
            bound = bound.replace(receiver, "self")
        self.assertEqual(bound, source)
        for changed in (source.replace('"inkflitAttachment"', '"changed"'),
                        source + '\nconfig.userContentController.add(self, name: "extra")',
                        source + '\nconfig.userContentController.add(self, name: "inkflit")'):
            with self.assertRaisesRegex(SystemExit, "(Unexpected|Untracked) L4 message registration"):
                bind(changed)


class Drain(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        directory = tempfile.TemporaryDirectory()
        cls.addClassCleanup(directory.cleanup)
        cls.peer = Path(directory.name) / "scene-state"
        subprocess.run(["swiftc", "-parse-as-library", "-D", "SCENE_FIXTURE",
                        Path(__file__).with_name("NativeBatchTest.swift"),
                        Path(__file__).with_name("NativeSceneLifetimeTest.swift"), "-o", cls.peer], check=True)
        subprocess.run([cls.peer], check=True)  # immutable identity and flag replacement

    def replay(self, hold=None):
        with tempfile.TemporaryDirectory() as folder, tempfile.TemporaryFile() as log, \
                patch.object(subprocess, "Popen", partial(subprocess.Popen, stderr=log)), \
                contextlib.redirect_stdout(io.StringIO()), Batch(self.peer, folder, {}) as batch:
            batch.command.append("--replay")
            if hold:
                batch.base["INKFLIT_HOLD"] = hold
                with self.assertRaisesRegex(RuntimeError, "missing or unexpected scene completion"):
                    commands(batch, "--protection")
                self.assertFalse((Path(folder) / "compact").exists())
                self.assertIsNone(batch.app)
                with self.assertRaisesRegex(RuntimeError, "invalid native batch state"):
                    batch.run("later", Path(folder), timeout=2, check=True)
            else:
                commands(batch, "--protection")
            self.assertEqual(batch.launches, 1)
            log.seek(0)
            return log.read().decode().splitlines()

    def test_delayed_release_then_next_scene_and_end(self):
        self.assertEqual(self.replay(), [
            "Native drain ownerReleased=false writerReleased=false pageReleased=false",
            "Native drain ownerReleased=true writerReleased=true pageReleased=false",
            "Native drain ownerReleased=true writerReleased=true pageReleased=true",
            "Native sending S", "Native sent S, reading next request", "Native read next request",
        ] * 2)

    def test_deadline_never_acknowledges_or_advances(self):
        for hold in ("owner", "writer", "page", "late"):
            with self.subTest(hold=hold):
                lines = self.replay(hold)
                flags = " ".join(f"{part}Released={str(part != hold).lower()}" for part in ("owner", "writer", "page"))
                self.assertEqual(lines[-2:], ["Native drain " + flags,
                                             "FAIL native isolation: scene page not released " + flags])
                self.assertTrue(all(line.startswith("Native drain ") for line in lines[:-1]))

    def test_timeout_distinguishes_held_graph_and_detached_driver(self):
        for hold, subject in (("graph", "page"), ("driver", "editor driver")):
            with self.subTest(hold=hold):
                value = str(hold == "driver").lower()
                flags = f"ownerReleased={value} writerReleased={value} pageReleased={value}"
                self.assertEqual(self.replay(hold), [
                    "Native drain " + flags, "Native drain " + flags,
                    "Native candidate editingDriver alive=true",
                    "Native candidate javaScriptPoll alive=true",
                    "Native candidate otherWindow alive=true",
                    "Native candidate traceHandler alive=false",
                    f"FAIL native isolation: scene {subject} not released " + flags,
                ])


if __name__ == "__main__":
    unittest.main(verbosity=2)

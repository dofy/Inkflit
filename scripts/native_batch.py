"""One guarded process at a time. Scene deadlines include launch and teardown."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import time


class Batch:
    def __init__(self, binary, root, env=None):
        self.command = [binary]
        self.root = Path(root)
        self.base = dict(os.environ if env is None else env)
        self.interactive = self.base.get("INKFLIT_INTERACTIVE_CASE")
        self.app = self.reader = None
        self.failed = False
        self.launches = 0

    def __enter__(self):
        return self

    def __exit__(self, kind, value, tb):
        if self.app is not None:
            if kind is None:
                self.abort()
                raise RuntimeError("unfinished native batch")
            self.abort_after_failure()

    def abort_after_failure(self):
        # Keep the triggering protocol error or deadline even if kill/wait/close
        # also fails. The context exit and outer group guard still own cleanup.
        try:
            self.abort()
        except Exception:
            print("Native batch cleanup also failed", file=sys.stderr, flush=True)

    def abort(self):
        self.failed = True
        if self.app is not None:
            if self.app.poll() is None:
                self.app.kill()
            self.reap()

    def reap(self):
        self.app.wait(timeout=2)
        self.app.stdin.close()
        os.close(self.reader)
        self.reader = self.app = None

    def start(self, flags):
        reader, writer = os.pipe()
        env = dict(self.base, **flags, INKFLIT_SCENE_FD=str(writer))
        try:
            self.app = subprocess.Popen(self.command, env=env, stdin=subprocess.PIPE,
                                        pass_fds=(writer,), bufsize=0)
        except BaseException:
            os.close(reader)
            raise
        finally:
            os.close(writer)
        self.reader = reader
        self.launches += 1

    def receive(self, deadline):
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([self.reader], [], [], remaining)[0]:
            raise subprocess.TimeoutExpired("native scene", 0)
        return os.read(self.reader, 1)

    def run(self, name, data, *, timeout, check, files=False, end=False, quit=False,
            fresh=True, **options):
        if self.failed or check is not True:
            raise RuntimeError("invalid native batch state")
        print("Native scene", name, flush=True)
        flags = {"INKFLIT_" + key: str(value) for key, value in options.items()}
        flags.update(INKFLIT_ISOLATED_TEST="1", INKFLIT_DATA_PATH=str(data),
                     INKFLIT_SCENE=name, INKFLIT_SCENE_FRESH=str(int(fresh)))
        if "INKFLIT_TEST_UI_LANGUAGE" in self.base:
            flags.setdefault("INKFLIT_TEST_UI_LANGUAGE", self.base["INKFLIT_TEST_UI_LANGUAGE"])
        if files:
            flags["INKFLIT_FILE_STORAGE_TEST"] = "1"
        if self.interactive:
            # L5 always has the original one-process-per-case semantics.
            subprocess.run(self.command, env=dict(self.base, **flags), check=check, timeout=timeout)
            return
        deadline = time.monotonic() + timeout
        try:
            if self.app is None:
                self.start(flags)
            else:
                if not fresh:
                    raise RuntimeError("restart requires a new native process")
                line = json.dumps(flags).encode() + b"\n"
                if self.app.stdin.write(line) != len(line):
                    raise RuntimeError("incomplete scene request")
            if name == "quit-merge":
                ready = data.parent / "ready-to-quit"
                for _ in range(200):
                    if ready.exists():
                        break
                    if self.app.poll() is not None:
                        raise RuntimeError("native app exited before quit request")
                    time.sleep(.05)
                else:
                    sys.exit("FAIL: window not ready for system quit")
                (data.parent / "request-quit").touch()
                deadline = time.monotonic() + timeout
            expected = b"T" if quit else b"S"
            if self.receive(deadline) != expected:
                raise RuntimeError("missing or unexpected scene completion")
            if end or quit:
                if not quit:
                    self.app.stdin.write(b"end\n")
                if self.app.wait(timeout=max(0, deadline - time.monotonic())):
                    raise RuntimeError("native process failed at exit")
                self.reap()
        except subprocess.TimeoutExpired:
            self.abort_after_failure()
            sys.exit(f"FAIL: {name} timed out ({timeout}s)")
        except BaseException:
            self.abort_after_failure()
            raise

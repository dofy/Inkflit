"""One explicitly approved settings proof. Never part of the native test suite."""
import hashlib
import os
from pathlib import Path
import shutil
import signal
import stat
import struct
import subprocess
import sys
import tempfile
import uuid

from native_guard import Failed, interrupted, supervise

APP_TIMEOUT = 30
SCENES = ("01-user", "02-failure-dark", "03-built-in", "04-snippets", "05-japanese")
REPO = Path(__file__).resolve().parents[1]


def verify(folder):
    names = {scene + ".png" for scene in SCENES}
    if set(os.listdir(folder)) != names:
        raise Failed("missing or unexpected proof output")
    hashes = set()
    for name in names:
        path = folder / name
        info = path.lstat()
        if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid()
                or info.st_mode & 0o077 or not 1024 < info.st_size < 16 * 1024 * 1024):
            raise Failed("unsafe proof output")
        data = path.read_bytes()
        size = (736, 464) if name.startswith("05-") else (784, 576)
        if (not data.startswith(b"\x89PNG\r\n\x1a\n") or not data.endswith(b"IEND\xaeB\x60\x82")
                or struct.unpack(">II", data[16:24]) not in (size, tuple(2 * n for n in size))):
            raise Failed("invalid proof image")
        hashes.add(hashlib.sha256(data).digest())
    if len(hashes) != len(names):
        raise Failed("duplicate proof images")


def run(root):
    bundle = "local.inkflit.tests.settings." + uuid.uuid4().hex
    subprocess.run(["bash", "scripts/build-settings-proof.sh", str(root), bundle],
                   cwd=REPO, check=True)
    for name in ("home", "tmp", "store", "images"):
        (root / name).mkdir(mode=0o700)
    env = dict(PATH="/usr/bin:/bin", HOME=str(root / "home"), CFFIXED_USER_HOME=str(root / "home"),
               TMPDIR=str(root / "tmp"), INKFLIT_ISOLATED_TEST="1", INKFLIT_TEST_BUNDLE=bundle,
               INKFLIT_TEST_ROOT=str(root), INKFLIT_DATA_PATH=str(root / "store/index.json"))
    # Only the private group released by the observer can reach this one launch.
    # subprocess.run kills and reaps the app on timeout. Never retry.
    app = root / "SettingsProof.app/Contents/MacOS/SettingsProof"
    command = [sys.executable, "-I", "-B", "-c",
               "import os,subprocess,sys\n"
               "try: sys.exit(subprocess.run([sys.argv[1]], cwd=os.environ['INKFLIT_TEST_ROOT'], "
               "timeout=int(sys.argv[2])).returncode)\n"
               "except subprocess.TimeoutExpired: sys.exit('FAIL settings app timeout')",
               str(app), str(APP_TIMEOUT)]
    result = supervise(command, [str(root / "FocusGuard"), bundle], env)
    if result != 0:
        raise Failed("settings proof process failed")
    # The app has exited and the supervisor has verified the final sample.
    images = root / "images"
    if images.is_symlink() or not images.is_dir():
        raise Failed("missing private output directory")
    verify(images)
    output = Path(tempfile.mkdtemp(prefix="inkflit-private-proof-"))
    try:
        for scene in SCENES:
            name = scene + ".png"
            shutil.copyfile(images / name, output / name, follow_symlinks=False)
        verify(output)
    except BaseException:
        shutil.rmtree(output)
        raise
    return output


def main():
    if sys.argv[1:] != ["--run-once"]:
        sys.exit("An explicit, separately approved --run-once is required")
    os.umask(0o077)
    for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, interrupted)
    root = Path(tempfile.mkdtemp(prefix="inkflit-settings-run-")).resolve()
    original = root.stat()
    try:
        output = run(root)
    finally:
        if not os.path.samestat(original, root.lstat()):
            raise Failed("temporary root changed, cleanup refused")
        shutil.rmtree(root)
    print("PASS one guarded settings process, five private content views:", output)


if __name__ == "__main__":
    try:
        main()
    except (Failed, OSError, subprocess.SubprocessError) as error:
        sys.exit(f"FAIL settings proof: {error}")

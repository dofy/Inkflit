"""Track four exact names for one run. No deletion by search or prefix."""
from contextlib import ExitStack
import fcntl
import json
import os
from pathlib import Path
import pwd
import stat
import struct
import sys
from threading import Event, Thread
import time
import uuid

RULE = "ContentRuleList-com.apple.WebPrivacy.DefaultContentRuleList"
SERVICES = ("GPU", "WebContent", "Networking")
DIRECTORY = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
PREFIXES = ("nativetest", "recovery", "commands", "settings", "auto", "cursortest",
            "delete", "calculation", "snippets", "boundary", "vimtest", "toolbar", "placement")


class Unsafe(Exception):
    pass


def validate_bundle(bundle):
    prefix, _, token = bundle.rpartition(".")
    try:
        identifier = uuid.UUID(token)
    except ValueError:
        raise Unsafe from None
    if (identifier.version != 4 or prefix not in {"local.inkflit.tests." + name for name in PREFIXES}
            or token not in (str(identifier).upper(), str(identifier), identifier.hex)):
        raise Unsafe


def roots():
    # Neither HOME nor TMPDIR can redirect cleanup. Darwin confstr returns
    # /var/folders/... via the system /var alias. Walk /private/var directly.
    home = Path(pwd.getpwuid(os.getuid()).pw_dir)
    temp = Path(os.confstr(65537))  # _CS_DARWIN_USER_TEMP_DIR
    if temp.parts[:3] == ("/", "var", "folders"):
        temp = Path("/private") / temp.relative_to("/")
    if temp.parts[:4] != ("/", "private", "var", "folders") or temp.name != "T":
        raise Unsafe
    return home / "Library/WebKit", temp


def open_root(path):
    if not path.is_absolute() or ".." in path.parts:
        raise Unsafe
    fd = os.open("/", DIRECTORY)
    try:
        for name in path.parts[1:]:
            child = os.open(name, DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = child
        if os.fstat(fd).st_uid != os.getuid():
            raise Unsafe
        return fd
    except BaseException:
        os.close(fd)
        raise


def validate_rule(fd, size):
    # WebKit APIContentRuleListStore.cpp, packed metadata and source.
    # Unknown layouts or unexpected content stay untouched.
    if not 64 < size <= 4 * 1024 * 1024:
        raise Unsafe
    content = os.pread(fd, size, 0)
    if len(content) != size:
        raise Unsafe
    version, source, actions, url, top, frame, *reserved = struct.unpack_from("<I5QI2Q", content)
    if (not 12 <= version <= 22 or any(reserved) or not actions or not url or source <= 1
            or 64 + source + actions + url + top + frame != size or content[64] not in (0, 1)):
        raise Unsafe
    rules = json.loads(content[65:64+source].decode("latin1" if content[64] else "utf-16le"))
    if not isinstance(rules, list) or not rules or not all(
            isinstance(rule, dict) and isinstance(rule.get("trigger"), dict)
            and isinstance(rule.get("action"), dict) for rule in rules):
        raise Unsafe


def protected(info):
    return info.st_flags & stat.SF_NOUNLINK


def exact_name(fd, name):
    # macOS volumes can fold case. Check the kernel spelling without
    # enumerating other bundles in either shared parent directory.
    raw = fcntl.fcntl(fd, fcntl.F_GETPATH, bytes(1024))
    if os.path.basename(raw.split(b"\0", 1)[0]) != os.fsencode(name):
        raise Unsafe


def inspect(parent, name):
    try:
        return os.stat(name, dir_fd=parent, follow_symlinks=False)
    except FileNotFoundError:
        return None


class Target:
    """Pin the root, each new directory and the leaf. Never follow a link."""

    def __init__(self, stack, path, names):
        self.path, self.names, self.stack = path, names, stack
        self.root = open_root(path)
        stack.callback(os.close, self.root)
        self.entries = []
        self.refused = False
        self.started = time.time()
        existing = inspect(self.root, names[0])
        self.skipped = (existing is not None and len(names) == 1
                        and stat.S_ISDIR(existing.st_mode) and protected(existing))
        if existing is not None and not self.skipped:
            raise Unsafe

    def check(self, parent, name, info):
        node = inspect(parent, name)
        if (node is None or not os.path.samestat(node, info) or node.st_uid != os.getuid()
                or node.st_dev != os.fstat(self.root).st_dev or node.st_birthtime < self.started
                or protected(node)):
            raise Unsafe
        if name == RULE:
            if (not stat.S_ISREG(node.st_mode) or node.st_nlink != 1
                    or node.st_ctime_ns != info.st_ctime_ns or node.st_size != info.st_size):
                raise Unsafe
        elif not stat.S_ISDIR(node.st_mode):
            raise Unsafe

    def observe(self):
        if self.refused or self.skipped:
            return
        parent = self.root
        for i, name in enumerate(self.names):
            if i < len(self.entries):
                fd, info = self.entries[i]
                if len(self.names) == 1 and protected(os.fstat(fd)):
                    return
                self.check(parent, name, info)
            else:
                info = inspect(parent, name)
                if info is None:
                    return
                if len(self.names) == 1 and stat.S_ISDIR(info.st_mode) and protected(info):
                    self.skipped = True
                    return  # Never open a protected service directory or try to change it.
                self.check(parent, name, info)
                flags = os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW if name == RULE else DIRECTORY
                fd = os.open(name, flags, dir_fd=parent)
                self.stack.callback(os.close, fd)
                if not os.path.samestat(info, os.fstat(fd)):
                    raise Unsafe
                exact_name(fd, name)
                self.entries.append((fd, info))
            parent = fd

    def verify(self):
        root = open_root(self.path)
        try:
            if not os.path.samestat(os.fstat(root), os.fstat(self.root)):
                raise Unsafe
        finally:
            os.close(root)
        parent = self.root
        for i, (fd, info) in enumerate(self.entries):
            name = self.names[i]
            exact_name(fd, name)
            self.check(parent, name, info)
            if name == RULE:
                validate_rule(fd, info.st_size)
                self.check(parent, name, info)
            else:
                expected = [self.names[i + 1]] if i + 1 < len(self.entries) else []
                if os.listdir(fd) != expected:
                    raise Unsafe
            parent = fd

    def clean(self):
        if self.refused:
            raise Unsafe
        while self.entries:
            if len(self.names) == 1 and protected(os.fstat(self.entries[0][0])):
                return
            self.verify()
            name = self.names[len(self.entries) - 1]
            parent = self.entries[-2][0] if len(self.entries) > 1 else self.root
            self.check(parent, name, self.entries[-1][1])
            if name == RULE:
                os.unlink(name, dir_fd=parent)
            else:
                os.rmdir(name, dir_fd=parent)
            self.entries.pop()


class RunArtifacts:
    def __init__(self, bundle):
        validate_bundle(bundle)
        self.bundle = bundle
        self.stack = ExitStack()
        self.stop = Event()
        self.reaped = False
        self.status = None

    def __enter__(self):
        try:
            webkit, temp = roots()
            self.targets = [Target(self.stack, webkit, (self.bundle, "ContentRuleLists", RULE))]
            for service in SERVICES:
                name = "com.apple.WebKit." + service + "+" + self.bundle
                self.targets.append(Target(self.stack, temp, (name,)))
            self.worker = Thread(target=self.watch, daemon=True)
            self.worker.start()
            return self
        except BaseException:
            self.stack.close()
            raise

    def watch(self):
        # Filesystem latency must not hold up the heartbeat or the abort path.
        while not self.stop.wait(.05):
            self.observe()

    def observe(self):
        for target in self.targets:
            try:
                target.observe()
            except (OSError, Unsafe):
                target.refused = True

    def __exit__(self, kind, value, tb):
        self.stop.set()
        self.worker.join()
        with self.stack:
            if not self.reaped:
                return
            self.observe()
            failed = False
            for target in self.targets:
                try:
                    target.clean()
                except (OSError, Unsafe, ValueError, RecursionError):
                    failed = True
            if failed:
                print("WebKit cleanup refused an unverified test artifact", file=sys.stderr)
                if kind is None and not self.status:
                    raise Unsafe

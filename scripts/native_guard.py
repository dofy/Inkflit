"""Supervise a single native queue, including gaps between application runs."""
import os
import re
import select
import signal
import subprocess
import sys
import time

from native_webkit import RunArtifacts, Unsafe


class Failed(Exception):
    def __init__(self, reason, phase="setup"):
        self.phase = phase
        self.reason = reason
        self.group = None
        self.reaped = False
        super().__init__(f"{phase}: {reason}")


# Accept only policy constants. Never echo arbitrary bytes from either channel.
ABORTS = {
    "application identity unavailable", "test process activated", "no frontmost application",
    "supervisor lost", "pointer unavailable", "pointer reporting failed",
    "heartbeat failed", "observer run loop exited",
}


def launch(command):
    # This process is the leader of a private session. Keep the group ID
    # reserved through the last sample, even if a fixture leaked a child.
    gate = os.read(0, 1)
    if gate not in (b"G", b"I"):
        return 2
    env = dict(os.environ, INKFLIT_QUEUE_GROUP=str(os.getpgrp()))
    if gate == b"G":
        env["INKFLIT_OBSERVER_PID"] = os.read(0, 32).decode().strip()
    elif not env.get("INKFLIT_INTERACTIVE_CASE"):
        return 2
    result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=1, env=env)
    os.write(int(env["INKFLIT_RESULT_FD"]), bytes([result.returncode & 255]))
    os.read(0, 1)
    return result.returncode


def print_pointer_report(data, finished):
    # A summary alone cannot replace the last heartbeat and clean observer
    # exit. Accept only counts and relative times on this private channel.
    lines = data.decode("ascii", errors="replace").splitlines()
    complete = False
    for index, line in enumerate(lines):
        if re.fullmatch(r"WARN pointer position changed count=[1-4] at_ms=\d+", line):
            print(line, file=sys.stderr)
        elif re.fullmatch(r"Pointer changes (final|interrupted) count="
                          r"(0 first_ms=- last_ms=-|[1-9]\d* first_ms=\d+ last_ms=\d+) elapsed_ms=\d+", line):
            complete = finished and index == len(lines) - 1 and line.startswith("Pointer changes final ")
            if complete:
                print(line, file=sys.stderr)
            elif " count=0 " not in line:
                print(line.replace("changes final ", "changes interrupted "), file=sys.stderr)
    if not complete:
        print("Pointer report incomplete. Total unknown. Any logged changes are partial.", file=sys.stderr)
    return complete


def supervise_native(command, monitor, environment):
    bundle = environment["INKFLIT_TEST_BUNDLE"]
    if monitor is None:
        if not environment.get("INKFLIT_INTERACTIVE_CASE"):
            raise Failed("missing interactive case")
    elif monitor[1] != bundle or environment.get("INKFLIT_INTERACTIVE_CASE"):
        raise Failed("guard identity mismatch")
    try:
        with RunArtifacts(bundle) as artifacts:
            if monitor is None:
                artifacts.status = _supervise(command, None, environment, 0, 0, None, {}, artifacts)
            else:
                artifacts.status = supervise(command, monitor, environment, artifacts=artifacts)
            return artifacts.status
    except (OSError, Unsafe):
        raise Failed("unverified test artifact", "WebKit") from None


def supervise(command, monitor, environment, startup_timeout=5, heartbeat_timeout=.25, artifacts=None):
    # The observer emits four warnings at most, one bounded alarm and one summary.
    # Hold them in a private pipe until cleanup so a slow log consumer cannot
    # stall a sample, delay a kill or supply a byte to the heartbeat protocol.
    reader, writer = os.pipe()
    result = failure = None
    receipt = {}
    with os.fdopen(reader, "rb", buffering=0) as reports:
        try:
            os.set_blocking(reader, False)
            os.set_blocking(writer, False)
            result = _supervise(command, monitor, environment, startup_timeout, heartbeat_timeout, writer, receipt, artifacts)
        except Failed as error:
            failure = error
        finally:
            os.close(writer)
            data = reports.read() or b""
            complete = print_pointer_report(data, result is not None)
    if failure:
        # The observer records its reason before killing the private group.
        # Either EOF can win select(), so resolve that race after reaping.
        if failure.reason in ("guard exited without final sample", "launcher lost", "guard pipe closed"):
            for line in data.decode("ascii", errors="replace").splitlines():
                if line.startswith("Abort ") and line[6:] in ABORTS:
                    alarm = Failed(line[6:], failure.phase)
                    alarm.group, alarm.reaped = failure.group, failure.reaped
                    raise alarm from failure
        if (failure.phase == "final" and failure.reason == "guard exited without final sample"
                and b"Pointer changes final " in data):
            lost = Failed("guard lost after pointer report", "final")
            lost.group, lost.reaped = failure.group, failure.reaped
            raise lost from failure
        raise failure
    if not complete:
        reason = ("invalid final pointer report" if b"Pointer changes " in data
                  else "guard exited without a final pointer report")
        error = Failed(reason, "final")
        error.group, error.reaped = receipt["group"], True
        raise error
    return result


def _supervise(command, monitor, environment, startup_timeout, heartbeat_timeout, report_fd, receipt, artifacts):
    reader, writer = os.pipe()
    queue = guard = failure = None
    phase = "startup"
    try:
        queue = subprocess.Popen([sys.executable, "-B", __file__, "--queue", *command],
                                 start_new_session=True, stdin=subprocess.PIPE,
                                 env=dict(environment, INKFLIT_RESULT_FD=str(writer)),
                                 pass_fds=(writer,))
        os.close(writer)
        writer = None
        if monitor is None:
            phase = "interactive"
            queue.stdin.write(b"I")
            queue.stdin.flush()
            status = os.read(reader, 1)
            if len(status) != 1:
                raise Failed("launcher lost", phase)
            return status[0]
        guard = subprocess.Popen([*monitor, str(queue.pid)], stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, bufsize=0, pass_fds=(report_fd,),
                                 env=dict(os.environ, INKFLIT_GUARD_REPORT_FD=str(report_fd)))
        deadline = time.monotonic() + startup_timeout
        ready = False
        result = None
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise Failed("guard stalled", phase)
            waiting = [guard.stdout] + ([reader] if result is None else [])
            readable, _, _ = select.select(waiting, [], [], remaining)
            if time.monotonic() >= deadline:
                raise Failed("guard stalled", phase)
            if guard.stdout in readable:
                data = os.read(guard.stdout.fileno(), 1024)
                if not data:
                    raise Failed("guard exited without final sample", phase)
                for index, byte in enumerate(data):
                    if not ready and byte == ord("R"):
                        if guard.poll() is not None:
                            raise Failed("guard exited at startup", phase)
                        print("Native guard armed before queue launch", file=sys.stderr, flush=True)
                        queue.stdin.write(f"G{guard.pid}\n".encode())
                        queue.stdin.flush()
                        ready = True
                        phase = "running"
                    elif result is not None and byte == ord("D"):
                        if index != len(data) - 1:
                            raise Failed("invalid guard heartbeat", phase)
                        if guard.wait(timeout=heartbeat_timeout):
                            raise Failed("guard failed at exit", phase)
                        print("Native guard completed final sample", file=sys.stderr)
                        return result
                    elif not ready or byte != ord("."):
                        raise Failed("invalid guard heartbeat", phase)
                deadline = time.monotonic() + heartbeat_timeout
            if reader in readable:
                status = os.read(reader, 1)
                if not ready or len(status) != 1:
                    raise Failed("launcher lost", phase)
                result = status[0]
                phase = "final"
                guard.stdin.write(b"F")
    except Failed as error:
        failure = error
        raise
    except (OSError, subprocess.TimeoutExpired) as error:
        reason = ("guard pipe closed" if isinstance(error, BrokenPipeError) else
                  "guard did not exit" if isinstance(error, subprocess.TimeoutExpired) else
                  "guard process unavailable")
        failure = Failed(reason, phase)
        raise failure from error
    finally:
        if failure and queue is not None:
            failure.group = queue.pid
        try:
            if queue is not None:
                stop_group(queue)
                receipt["group"] = queue.pid
                if artifacts is not None:
                    artifacts.reaped = True
                if failure:
                    failure.reaped = True
        except (Failed, OSError, subprocess.TimeoutExpired):
            if not failure:
                raise Failed("could not stop the test process group", "cleanup")
            print("FAIL native guard cleanup: test group not reaped", file=sys.stderr)
        finally:
            if guard is not None:
                if guard.poll() is None:
                    guard.kill()
                guard.wait(timeout=2)
                guard.stdin.close()
                guard.stdout.close()
            if writer is not None:
                os.close(writer)
            os.close(reader)


def stop_group(queue):
    # Keep the leader reserved until the kill. On Darwin only zombies may
    # remain after an observer alarm, in which case killpg may report EPERM.
    try:
        try:
            os.killpg(queue.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        queue.wait(timeout=2)
        deadline = time.monotonic() + 2
        while True:
            try:
                os.killpg(queue.pid, 0)
            except ProcessLookupError:
                return
            if time.monotonic() >= deadline:
                raise Failed("test process group survived", "cleanup")
            time.sleep(.01)
    finally:
        queue.stdin.close()


def interrupted(signum, _frame):
    raise Failed(f"interrupted by signal {signum}", "interrupt")


if __name__ == "__main__":
    if sys.argv[1] == "--queue":
        sys.exit(launch(sys.argv[2:]))
    for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, interrupted)
    try:
        observer, bundle, *command = sys.argv[1:]
        if bundle != os.environ.get("INKFLIT_TEST_BUNDLE"):
            raise Failed("wrong test identity")
        monitor = None if observer == "--interactive" else [observer, bundle]
        sys.exit(supervise_native(command, monitor, os.environ))
    except (Failed, OSError, subprocess.TimeoutExpired) as error:
        sys.exit(f"FAIL native guard: {error}")

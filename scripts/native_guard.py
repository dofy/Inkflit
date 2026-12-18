"""Supervise a single native queue, including gaps between application runs."""
import os
import select
import signal
import subprocess
import sys
import time


class Failed(Exception):
    pass


def launch(command):
    # This process is the leader of a private session. Keep the group ID
    # reserved through the last sample, even if a fixture leaked a child.
    if os.read(0, 1) != b"G":
        return 2
    env = dict(os.environ, INKFLIT_QUEUE_GROUP=str(os.getpgrp()))
    env["INKFLIT_OBSERVER_PID"] = os.read(0, 32).decode().strip()
    result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=1, env=env)
    os.write(int(env["INKFLIT_RESULT_FD"]), bytes([result.returncode & 255]))
    os.read(0, 1)
    return result.returncode


def supervise(command, monitor, environment, startup_timeout=5, heartbeat_timeout=.25):
    reader, writer = os.pipe()
    queue = guard = None
    try:
        queue = subprocess.Popen([sys.executable, __file__, "--queue", *command],
                                 start_new_session=True, stdin=subprocess.PIPE,
                                 env=dict(environment, INKFLIT_RESULT_FD=str(writer)),
                                 pass_fds=(writer,))
        os.close(writer)
        writer = None
        guard = subprocess.Popen([*monitor, str(queue.pid)], stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, bufsize=0)
        deadline = time.monotonic() + startup_timeout
        ready = False
        result = None
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise Failed("guard stalled")
            waiting = [guard.stdout] + ([reader] if result is None else [])
            readable, _, _ = select.select(waiting, [], [], remaining)
            if time.monotonic() >= deadline:
                raise Failed("guard stalled")
            if guard.stdout in readable:
                data = os.read(guard.stdout.fileno(), 1024)
                if not data:
                    raise Failed("guard exited without final sample")
                for byte in data:
                    if not ready and byte == ord("R"):
                        if guard.poll() is not None:
                            raise Failed("guard exited at startup")
                        print("Native guard armed before queue launch", file=sys.stderr, flush=True)
                        queue.stdin.write(f"G{guard.pid}\n".encode())
                        queue.stdin.flush()
                        ready = True
                    elif result is not None and byte == ord("D"):
                        if guard.wait(timeout=heartbeat_timeout):
                            raise Failed("guard failed at exit")
                        print("Native guard completed final sample", file=sys.stderr)
                        return result
                    elif not ready or byte != ord("."):
                        raise Failed("invalid guard heartbeat")
                deadline = time.monotonic() + heartbeat_timeout
            if reader in readable:
                status = os.read(reader, 1)
                if not ready or len(status) != 1:
                    raise Failed("launcher lost")
                result = status[0]
                guard.stdin.write(b"F")
    finally:
        if queue is not None:
            # Do not reap the leader before killing its private process group.
            try:
                os.killpg(queue.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                # Darwin can report EPERM if the monitor already killed the
                # entire group and only zombies remain. Verify after reaping.
                queue.wait(timeout=2)
                try:
                    os.killpg(queue.pid, 0)
                except ProcessLookupError:
                    pass
                else:
                    raise Failed("could not stop the test process group")
            queue.wait(timeout=2)
            queue.stdin.close()
        if guard is not None:
            if guard.poll() is None:
                guard.kill()
            guard.wait(timeout=2)
            guard.stdin.close()
            guard.stdout.close()
        if writer is not None:
            os.close(writer)
        os.close(reader)


def interrupted(signum, _frame):
    raise Failed(f"interrupted by signal {signum}")


if __name__ == "__main__":
    if sys.argv[1] == "--queue":
        sys.exit(launch(sys.argv[2:]))
    for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, interrupted)
    try:
        observer, bundle, *command = sys.argv[1:]
        sys.exit(supervise(command, [observer, bundle], os.environ))
    except (Failed, OSError, subprocess.TimeoutExpired) as error:
        sys.exit(f"FAIL native guard: {error}")

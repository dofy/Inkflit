import Darwin
import Foundation

/// One owner for both pipes, the deadline and waitpid. No delayed signal can
/// target a recycled PID. In particular, never block writing to a stalled runner.
enum ScriptProcess {
    static func exchange(_ executable: URL, input: Data, cancellation: ScriptCancellation,
                         timeout: Duration = .seconds(ScriptLimits.timeoutSeconds)) throws -> Data {
        guard input.count <= ScriptLimits.bytes else { throw ScriptFailure.inputTooLarge }
        let request = Pipe()
        let response = Pipe()
        let writer = request.fileHandleForWriting
        let reader = response.fileHandleForReading
        // poll/read/write borrow descriptors, which don't retain their owners.
        // This defer runs after the child cleanup on every exit, including throws.
        defer { withExtendedLifetime((request, response, reader, writer)) {} }
        let writeFD = writer.fileDescriptor
        let readFD = reader.fileDescriptor
        guard fcntl(writeFD, F_SETNOSIGPIPE, 1) == 0,
              fcntl(writeFD, F_SETFL, O_NONBLOCK) == 0,
              fcntl(readFD, F_SETFL, O_NONBLOCK) == 0 else { throw ScriptFailure.transport }

        let deadline = ContinuousClock.now + timeout
        let pid = try spawn(executable, stdin: request.fileHandleForReading.fileDescriptor,
                            stdout: response.fileHandleForWriting.fileDescriptor)
        var reaped = false
        defer {
            if !reaped {
                kill(pid, SIGKILL)
                while waitpid(pid, nil, 0) == -1 && errno == EINTR {}
            }
        }
        try request.fileHandleForReading.close()
        try response.fileHandleForWriting.close()

        var sent = 0
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var eof = false
        if input.isEmpty { try writer.close() }

        while !reaped || !eof {
            try cancellation.check()
            guard ContinuousClock.now < deadline else { throw ScriptFailure.timeout }
            if !reaped {
                var status: Int32 = 0
                let result = waitpid(pid, &status, WNOHANG)
                if result < 0 {
                    if errno == EINTR { continue }
                    reaped = errno == ECHILD
                    throw ScriptFailure.runnerExited
                }
                if result == pid {
                    reaped = true
                    // Darwin wait status for a normal exit is the code in the high byte.
                    if status == ScriptRunner.memoryExit << 8 { throw ScriptFailure.memoryLimit }
                    if status == ScriptRunner.monitorExit << 8 { throw ScriptFailure.monitorUnavailable }
                    guard status == 0, sent == input.count else { throw ScriptFailure.runnerExited }
                    if eof { break }
                } else {
                    try checkMemory(pid)
                }
            }

            var fds = [
                pollfd(fd: eof ? -1 : readFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: sent == input.count ? -1 : writeFD, events: Int16(POLLOUT), revents: 0)
            ]
            if poll(&fds, 2, 5) < 0 {
                if errno == EINTR { continue }
                throw ScriptFailure.transport
            }
            if fds[0].revents != 0 {
                let count = read(readFD, &buffer, buffer.count)
                if count == 0 {
                    eof = true
                } else if count > 0 {
                    guard output.count + count <= ScriptLimits.bytes else { throw ScriptFailure.outputTooLarge }
                    output.append(contentsOf: buffer.prefix(count))
                } else if errno != EAGAIN && errno != EINTR {
                    throw ScriptFailure.transport
                }
            }
            if fds[1].revents != 0 {
                let count = input.withUnsafeBytes { bytes in
                    write(writeFD, bytes.baseAddress!.advanced(by: sent), min(65536, input.count - sent))
                }
                if count > 0 {
                    sent += count
                    if sent == input.count { try writer.close() }
                } else if errno != EAGAIN && errno != EINTR {
                    throw ScriptFailure.transport
                }
            }
        }
        return output
    }

    private static func spawn(_ executable: URL, stdin: Int32, stdout: Int32) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attrs: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw ScriptFailure.launch }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attrs) == 0 else { throw ScriptFailure.launch }
        defer { posix_spawnattr_destroy(&attrs) }
        guard posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_adddup2(&actions, stdin, STDIN_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, stdout, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0 else {
            throw ScriptFailure.launch
        }
        let args = [strdup(executable.path), strdup("--script-runner"), nil]
        defer { args.forEach { free($0) } }
        var pid: pid_t = 0
        guard args[0] != nil, args[1] != nil,
              posix_spawn(&pid, executable.path, &actions, &attrs, args, [nil]) == 0 else {
            throw ScriptFailure.launch
        }
        return pid
    }

    // On Darwin RLIMIT_AS aliases RLIMIT_RSS. Enforce an independent physical
    // footprint budget, including spikes between polls while the process lives.
    static func checkMemory(_ pid: pid_t) throws {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        if result != 0 {
            // An exit between waitpid and sampling is picked up at the next poll.
            guard pid != getpid(), errno == ESRCH else { throw ScriptFailure.monitorUnavailable }
        } else if max(usage.ri_phys_footprint, usage.ri_lifetime_max_phys_footprint) > ScriptLimits.memory {
            throw ScriptFailure.memoryLimit
        }
    }
}

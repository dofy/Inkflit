import Foundation

// Keep the observation policy independent of the WindowServer so the failure
// paths can be exercised with a command-line fixture.
struct FocusGuard {
    let bundleID: String
    let group: pid_t
    let pointer: CGPoint

    func activation(pid: pid_t?, bundle: String?, processGroup: pid_t?) -> String? {
        guard let pid, pid > 0 else { return "application identity unavailable" }
        // A queued activation may arrive after the app exits. Its unique test
        // bundle ID still identifies it even when getpgid no longer can.
        if bundle == bundleID || processGroup == group || pid == getpid() {
            return "test process activated"
        }
        if bundle == nil && (processGroup ?? -1) <= 0 { return "application identity unavailable" }
        return nil
    }

    func movement(_ point: CGPoint?) -> String? {
        guard let point, point.x.isFinite, point.y.isFinite else { return "pointer unavailable" }
        return point.x == pointer.x && point.y == pointer.y ? nil : "pointer position changed"
    }
}

#if GUARD_POLICY
let policy = FocusGuard(bundleID: "test.unique", group: 42, pointer: CGPoint(x: 1, y: 2))
precondition(policy.activation(pid: 10, bundle: "another", processGroup: 2) == nil)
precondition(policy.activation(pid: 11, bundle: "xyz.phpz.app.inkflit", processGroup: 3) == nil)
precondition(policy.activation(pid: 12, bundle: "test.unique", processGroup: -1) != nil)
precondition(policy.activation(pid: 13, bundle: nil, processGroup: 42) != nil)
precondition(policy.activation(pid: nil, bundle: nil, processGroup: nil) != nil)
precondition(policy.movement(policy.pointer) == nil)
precondition(policy.movement(CGPoint(x: 1, y: 2.01)) == "pointer position changed")
precondition(policy.movement(nil) != nil)
print("PASS synthetic frontmost, transient activation, missing sample and pointer change")
#else
#if !GUARD_FIXTURE
import AppKit
#endif

// This is a CLI observer, never an NSApplication. The launcher owns a new
// process group. No app lookup by name, bundle prefix or user is used to kill.
let args = CommandLine.arguments
let parent = getppid()
var leader = proc_bsdinfo()
let infoSize = Int32(MemoryLayout.size(ofValue: leader))
guard args.count == 3, let group = pid_t(args[2]), group > 1, group != getpgrp(),
      getpgid(group) == group, getsid(group) == group, parent > 1,
      proc_pidinfo(group, PROC_PIDTBSDINFO, 0, &leader, infoSize) == infoSize,
      leader.pbi_ppid == parent else { exit(2) }

@Sendable func abortRun(_ reason: String) -> Never {
    #if GUARD_FIXTURE
    fputs("Synthetic guard stop: \(reason)\n", stderr)
    #else
    fputs("FAIL native guard: \(reason)\n", stderr)
    #endif
    kill(-group, SIGKILL)
    exit(2)
}

#if GUARD_FIXTURE
// Exercise the real session checks, run loop, protocol and group shutdown.
// No AppKit, desktop sampling, or event source is linked in this build.
let policy = FocusGuard(bundleID: "test.unique", group: group, pointer: CGPoint(x: 0, y: 0))
let root = URL(fileURLWithPath: args[1])
try Data().write(to: root.appendingPathComponent("ready"))
func sample() {
    guard getppid() == parent else { abortRun("supervisor lost") }
    if FileManager.default.fileExists(atPath: root.appendingPathComponent("pid").path),
       let reason = policy.movement(CGPoint(x: 1, y: 0)) { abortRun(reason) }
}
#else
func position() -> CGPoint? {
    // Reading a snapshot does not post events or install input monitoring.
    CGEvent(source: nil)?.location
}

guard let origin = position(), origin.x.isFinite, origin.y.isFinite else { abortRun("no pointer baseline") }
let policy = FocusGuard(bundleID: args[1], group: group, pointer: origin)

@Sendable func inspect(_ app: NSRunningApplication?) {
    guard let app else { abortRun("no frontmost application") }
    if let reason = policy.activation(pid: app.processIdentifier, bundle: app.bundleIdentifier,
                                      processGroup: getpgid(app.processIdentifier)) {
        abortRun(reason)
    }
}

let workspace = NSWorkspace.shared
let observer = workspace.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
) { note in
    inspect(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
}
func sample() {
    guard getppid() == parent else { abortRun("supervisor lost") }
    inspect(workspace.frontmostApplication)
    if let reason = policy.movement(position()) { abortRun(reason) }
}
#endif

func heartbeat(_ value: String) {
    guard fputs(value, stdout) >= 0, fflush(stdout) == 0 else { abortRun("heartbeat failed") }
}

signal(SIGPIPE, SIG_IGN)
let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Native test focus guard")
var finishing = false
let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
input.setEventHandler {
    var byte: UInt8 = 0
    guard read(STDIN_FILENO, &byte, 1) == 1, byte == 70, !finishing else { abortRun("supervisor lost") }
    finishing = true
    // Keep receiving notifications briefly after exit and sample once more.
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
        sample()
        heartbeat("D")
        exit(0)
    }
}
input.resume()
let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
var started = false
timer.setEventHandler {
    sample()
    heartbeat(started ? "." : "R")
    started = true
}
timer.resume()
RunLoop.main.run()
abortRun("observer run loop exited")
#endif

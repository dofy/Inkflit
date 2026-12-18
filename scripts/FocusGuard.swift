import Foundation

// Keep the observation policy independent of the WindowServer so the failure
// paths can be exercised with a command-line fixture.
struct FocusGuard {
    let bundleID: String
    let group: pid_t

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
}

struct PointerSamples {
    enum Result { case invalid, unchanged, changed }
    private var previous: CGPoint?
    private(set) var count = 0
    private(set) var first: UInt64?
    private(set) var last: UInt64?

    mutating func observe(_ point: CGPoint?, at milliseconds: UInt64) -> Result {
        guard let point, point.x.isFinite, point.y.isFinite else { return .invalid }
        defer { previous = point }
        guard let previous, point.x != previous.x || point.y != previous.y else { return .unchanged }
        count += 1
        if first == nil { first = milliseconds }
        last = milliseconds
        return .changed
    }

    func summary(at milliseconds: UInt64) -> String {
        guard previous != nil else { return "count=unknown baseline=unavailable elapsed_ms=\(milliseconds)" }
        return "count=\(count) first_ms=\(first.map(String.init) ?? "-") last_ms=\(last.map(String.init) ?? "-") elapsed_ms=\(milliseconds)"
    }
}

#if GUARD_POLICY
let policy = FocusGuard(bundleID: "test.unique", group: 42)
precondition(policy.activation(pid: 10, bundle: "another", processGroup: 2) == nil)
precondition(policy.activation(pid: 11, bundle: "xyz.phpz.app.inkflit", processGroup: 3) == nil)
precondition(policy.activation(pid: 12, bundle: "test.unique", processGroup: -1) == "test process activated")
precondition(policy.activation(pid: 13, bundle: nil, processGroup: 42) == "test process activated")
precondition(policy.activation(pid: nil, bundle: nil, processGroup: nil) == "application identity unavailable")
var samples = PointerSamples()
let origin = CGPoint(x: 1, y: 2)
let moved = CGPoint(x: 1, y: 2.01)
precondition(samples.observe(nil, at: 0) == .invalid)
precondition(samples.summary(at: 0).contains("count=unknown"))
precondition(samples.observe(origin, at: 0) == .unchanged)
precondition(samples.observe(moved, at: 10) == .changed)
precondition(samples.observe(moved, at: 20) == .unchanged)
precondition(samples.observe(origin, at: 30) == .changed)
precondition(samples.observe(CGPoint(x: CGFloat.nan, y: 1), at: 40) == .invalid)
precondition(samples.observe(CGPoint(x: 1, y: CGFloat.infinity), at: 50) == .invalid)
precondition(samples.summary(at: 60) == "count=2 first_ms=10 last_ms=30 elapsed_ms=60")
print("PASS synthetic activation, adjacent pointer samples, return, invalid data and timestamps")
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

// The supervisor owns a separate nonblocking pipe for these diagnostics.
// Four bounded details, a failure and one summary fit in POSIX's minimum 512-byte pipe.
guard let reportFD = Int32(ProcessInfo.processInfo.environment["INKFLIT_GUARD_REPORT_FD"] ?? ""),
      reportFD > STDERR_FILENO else { exit(2) }
signal(SIGPIPE, SIG_IGN)
let startedAt = DispatchTime.now().uptimeNanoseconds
var samples = PointerSamples()
@Sendable func elapsedMS() -> UInt64 { (DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000 }

@discardableResult
@Sendable func report(_ line: String) -> Bool {
    let text = line + "\n"
    return text.withCString { write(reportFD, $0, text.utf8.count) == text.utf8.count }
}

@Sendable func abortRun(_ reason: String) -> Never {
    // Killing the leader also wakes the supervisor, which can reap us.
    // Save the partial count with one nonblocking write before that race.
    report("Abort " + reason)
    report("Pointer changes interrupted " + samples.summary(at: elapsedMS()))
    kill(-group, SIGKILL)
    exit(2)
}

#if GUARD_FIXTURE
// Exercise the real session checks, run loop, protocol and group shutdown.
// No AppKit, desktop sampling, or event source is linked in this build.
let policy = FocusGuard(bundleID: "test.unique", group: group)
let root = URL(fileURLWithPath: args[1])
let scenario = try String(contentsOf: root.appendingPathComponent("scenario"), encoding: .utf8)
try Data().write(to: root.appendingPathComponent("ready"))
var tick = 0
func position(final: Bool) -> CGPoint? {
    let origin = CGPoint(x: 0, y: 0)
    if scenario == "baseline" { return nil }
    if scenario == "final" { return final ? CGPoint(x: 1, y: 0) : origin }
    if scenario == "invalid-final" { return final ? nil : origin }
    guard FileManager.default.fileExists(atPath: root.appendingPathComponent("armed").path) else { return origin }
    tick += 1
    if tick == 1 { return CGPoint(x: 1, y: 0) }
    switch scenario {
    case "alarm":
        if let reason = policy.activation(pid: 42, bundle: "test.unique", processGroup: group) { abortRun(reason) }
    case "identity":
        if let reason = policy.activation(pid: nil, bundle: nil, processGroup: nil) { abortRun(reason) }
    case "invalid": return CGPoint(x: CGFloat.nan, y: 0)
    case "missing": return nil
    case "lost": exit(3)
    case "move":
        // Repeat one position, return to the origin, then exceed the detail limit.
        if tick == 9 { FileManager.default.createFile(atPath: root.appendingPathComponent("sampled").path, contents: nil) }
        return CGPoint(x: [1, 1, 1, 0, 2, 3, 4, 5][min(tick, 8) - 1], y: 0)
    default: break
    }
    return origin
}
func inspectFrontmost() {}
#else
func position(final: Bool) -> CGPoint? {
    // Reading a snapshot does not post events or install input monitoring.
    CGEvent(source: nil)?.location
}

let policy = FocusGuard(bundleID: args[1], group: group)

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
func inspectFrontmost() { inspect(workspace.frontmostApplication) }
#endif

func sample(final: Bool = false) {
    guard getppid() == parent else { abortRun("supervisor lost") }
    inspectFrontmost()
    let point = position(final: final)
    let time = elapsedMS()
    switch samples.observe(point, at: time) {
    case .invalid: abortRun("pointer unavailable")
    case .unchanged: break
    case .changed:
        if samples.count <= 4 && !report("WARN pointer position changed count=\(samples.count) at_ms=\(time)") {
            abortRun("pointer reporting failed")
        }
    }
    if final && !report("Pointer changes final " + samples.summary(at: time)) {
        abortRun("pointer reporting failed")
    }
}

func heartbeat(_ value: String) {
    guard fputs(value, stdout) >= 0, fflush(stdout) == 0 else { abortRun("heartbeat failed") }
}

sample() // Require a valid baseline before the first ready heartbeat.
let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Native test focus guard")
var finishing = false
let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
input.setEventHandler {
    var byte: UInt8 = 0
    guard read(STDIN_FILENO, &byte, 1) == 1, byte == 70, !finishing else { abortRun("supervisor lost") }
    finishing = true
    // Keep receiving notifications briefly after exit and sample once more.
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
        sample(final: true)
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

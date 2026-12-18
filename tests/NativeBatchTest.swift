import Foundation

// The first environment is the one the signed test process inherited.
// Subsequent scenes replace the entire set of fixture flags, keeping only
// the immutable identity of this queue. No setenv while WebKit is running.
struct SceneEnvironment {
    let base: [String: String]

    init(_ env: [String: String]) {
        let fixed = ["INKFLIT_TEST_BUNDLE", "INKFLIT_TEST_ROOT", "INKFLIT_QUEUE_GROUP",
                     "INKFLIT_OBSERVER_PID", "INKFLIT_SCENE_FD"]
        base = env.filter { !$0.key.hasPrefix("INKFLIT_") || fixed.contains($0.key) }
    }

    func next(_ line: String) -> [String: String]? {
        guard let flags = try? JSONDecoder().decode([String: String].self, from: Data(line.utf8)),
              flags["INKFLIT_SCENE"] != nil, flags["INKFLIT_SCENE_FRESH"] == "1",
              flags["INKFLIT_ISOLATED_TEST"] == "1", flags["INKFLIT_DATA_PATH"] != nil,
              flags.keys.allSatisfy({ $0.hasPrefix("INKFLIT_") && base[$0] == nil }) else { return nil }
        return base.merging(flags) { first, _ in first }
    }
}

enum SceneTrace {
    static func log(_ stage: StaticString) {
        #if !INKFLIT_INTERACTIVE
        fputs("Native \(stage)\n", stderr)
        fflush(stderr)
        #endif
    }
}

#if !INKFLIT_INTERACTIVE
// The scheduled callback retains only this probe. Never carry an object
// obtained from a weak load into another turn of the run loop.
private final class SceneDrain {
    private weak var owner: AnyObject?
    private weak var writer: AnyObject?
    private weak var page: AnyObject?
    private let deadline: UInt64

    init(_ owner: AnyObject, _ writer: AnyObject, _ page: AnyObject,
         start: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        self.owner = owner
        self.writer = writer
        self.page = page
        deadline = start + 4_000_000_000
    }

    func released(at now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Bool {
        let o = owner == nil, w = writer == nil, p = page == nil
        let flags = "ownerReleased=\(o) writerReleased=\(w) pageReleased=\(p)"
        fputs("Native drain \(flags)\n", stderr)
        fflush(stderr)
        if now >= deadline {
            fputs("FAIL native isolation: scene page not released \(flags)\n", stderr)
            fflush(stderr)
            exit(2)
        }
        return o && w && p
    }
}

// The driver can issue the next request only after receiving S.
private func signalScene(_ value: String, to descriptor: Int32) {
    guard value.withCString({ write(descriptor, $0, 1) }) == 1 else {
        fputs("FAIL native isolation: lost scene channel\n", stderr)
        fflush(stderr)
        exit(2)
    }
}

private func nextRequest(_ descriptor: Int32) -> String? {
    SceneTrace.log("sending S")
    signalScene("S", to: descriptor)
    SceneTrace.log("sent S, reading next request")
    guard let line = readLine() else { return nil }
    SceneTrace.log("read next request")
    return line
}
#endif

#if SCENE_FIXTURE
@main enum Fixture {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--replay" { replay(); return }
        let state = SceneEnvironment(["INKFLIT_TEST_BUNDLE": "test", "INKFLIT_NATIVE_INDENT": "tabs",
                                      "INKFLIT_FILE_STORAGE_TEST": "1", "INKFLIT_DATA_PATH": "old"])
        let pair = #""INKFLIT_SCENE":"two","INKFLIT_SCENE_FRESH":"1","INKFLIT_ISOLATED_TEST":"1","INKFLIT_DATA_PATH":"new""#
        let next = state.next("{" + pair + "}")
        precondition(next?["INKFLIT_TEST_BUNDLE"] == "test" && next?["INKFLIT_DATA_PATH"] == "new")
        precondition(next?["INKFLIT_NATIVE_INDENT"] == nil && next?["INKFLIT_FILE_STORAGE_TEST"] == nil)
        for extra in [#""INKFLIT_TEST_BUNDLE":"replacement""#, #""HOME":"other""#] {
            precondition(state.next("{" + pair + "," + extra + "}") == nil)
        }
        precondition(state.next("{}") == nil)
        print("PASS synthetic scene replacement and immutable queue identity")
    }

    // Foundation only. Drive the same weak loads, deadline and pipe as L4
    // with a synthetic monotonic clock and three independent lifetimes.
    private static func replay() {
        final class Token {}
        var flags = ProcessInfo.processInfo.environment
        let context = SceneEnvironment(flags)
        guard let fd = Int32(flags["INKFLIT_SCENE_FD"] ?? "") else { exit(3) }
        while true {
            let hold = flags["INKFLIT_HOLD"]
            var owner: Token? = Token(), writer: Token? = Token(), page: Token? = Token()
            let probe = SceneDrain(owner!, writer!, page!, start: 100)
            precondition(!probe.released(at: 100))
            if hold != "owner" { owner = nil }
            if hold != "writer" { writer = nil }
            withExtendedLifetime(page) { precondition(!probe.released(at: 4_000_000_099)) }
            if hold != "page" { page = nil }
            withExtendedLifetime((owner, writer, page)) {
                if !probe.released(at: hold == "late" ? 4_000_000_100 : 4_000_000_099) {
                    _ = probe.released(at: 4_000_000_100)
                    exit(3)
                }
            }
            guard let line = nextRequest(fd) else { exit(3) }
            if line == "end" { return }
            guard let next = context.next(line) else { exit(3) }
            flags = next
        }
    }
}
#else
import AppKit
import WebKit

enum NativeBatch {
    private(set) static var environment = ProcessInfo.processInfo.environment

    #if INKFLIT_INTERACTIVE
    static func finish(_ app: AppDelegate) { exit(0) }
    static func expectQuit(_ app: AppDelegate) {}
    #else
    private static let context = SceneEnvironment(environment)
    private static let descriptor = Int32(environment["INKFLIT_SCENE_FD"] ?? "")
    private static var current: AppDelegate?
    private static var quitting = false
    private static var retiring = false

    @MainActor static func start() {
        SceneTrace.log("batch start")
        if environment["INKFLIT_PROTECTION_TEST"] == "1" && descriptor == nil {
            NativeDesktop.fail("missing protection scene channel")
        }
        if let descriptor {
            guard descriptor > STDERR_FILENO, fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else {
                NativeDesktop.fail("invalid scene channel")
            }
            _ = context
            _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                        object: nil, queue: nil) { _ in
                guard quitting && !retiring else { NativeDesktop.fail("unexpected termination") }
                signalScene("T", to: descriptor)
            }
        }
        install(first: true)
    }

    @MainActor private static func install(first: Bool) {
        SceneTrace.log("install scene")
        let env = environment
        NativeDesktop.validate(env)
        guard current == nil, !NSApp.isActive, NSApp.keyWindow == nil, NSApp.mainWindow == nil,
              !NSApp.windows.contains(where: \.isVisible) else { NativeDesktop.fail("dirty scene boundary") }
        if descriptor != nil {
            let defaults = UserDefaults.standard
            if env["INKFLIT_SCENE_FRESH"] == "1" {
                defaults.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
                PressAndHold.apply(vimEnabled: true)
            }
            if env["INKFLIT_SCENE_SIZE"] == "compact" {
                defaults.set(["width": 300.0, "height": 280.0], forKey: "windowSize")
            }
            if let theme = env["INKFLIT_SCENE_THEME"] {
                defaults.set(theme, forKey: "editorColorTheme")
            }
        }
        let app = AppDelegate()
        current = app
        NSApp.delegate = app
        SceneTrace.log("AppDelegate installed")
        if !first {
            app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApp))
        }
    }

    static func expectQuit(_ app: AppDelegate) {
        guard descriptor != nil else { return }
        guard current === app, !quitting, !retiring else { NativeDesktop.fail("unexpected quit request") }
        quitting = true
    }

    static func finish(_ app: AppDelegate) {
        SceneTrace.log("NativeBatch.finish")
        guard descriptor != nil else { exit(0) }
        guard current === app, !quitting, !retiring else { NativeDesktop.fail("stale or duplicate completion") }
        retiring = true
        // Leave the last test callback before breaking references to its page.
        DispatchQueue.main.async { retire(app) }
    }

    @MainActor private static func retire(_ app: AppDelegate) {
        SceneTrace.log("retire begin")
        NativeCodeEditingTest.reset()
        NSApp.delegate = nil
        NSApp.mainMenu = nil
        NoteFiles.onRecoveryConflict = nil
        NotificationCenter.default.removeObserver(app)
        app.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification, object: NSApp))
        app.scripts.didChange = nil
        app.scripts.paletteVisible = false
        app.scripts.settingsVisible = false
        app.scripts.changeRoot(app.storageURL.deletingLastPathComponent().appendingPathComponent("retired"))
        app.saves.report = nil
        app.saves.didReplace = nil
        SceneTrace.log("retire detach page")
        app.web.stopLoading()
        app.web.navigationDelegate = nil
        app.web.uiDelegate = nil
        let bridge = app.web.configuration.userContentController
        bridge.removeAllScriptMessageHandlers()
        bridge.removeAllUserScripts()
        app.web.removeFromSuperview()
        SceneTrace.log("retire close panels")
        for panel in NSApp.windows.compactMap({ $0 as? BackgroundPanel }) {
            panel.delegate = nil
            panel.orderOut(nil)
            panel.close()
            panel.contentView = nil
        }
        app.settingsController = nil
        app.privatePasteboard.releaseGlobally()
        current = nil
        // Save retries capture their coordinator weakly. Require release of
        // the old owner and writer, including outstanding I/O or callbacks,
        // before touching the next domain. The outer deadline stays armed.
        SceneTrace.log("retire drain")
        drain(SceneDrain(app, app.saves, app.web))
    }

    @MainActor private static func drain(_ probe: SceneDrain) {
        guard probe.released() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) { drain(probe) }
            return
        }
        SceneTrace.log("retire flush defaults")
        NoteFiles.lastBackup.removeAll()
        guard UserDefaults.standard.synchronize() else { NativeDesktop.fail("test defaults flush failed") }
        guard let descriptor, let line = nextRequest(descriptor) else { NativeDesktop.fail("missing scene request") }
        if line == "end" { exit(0) }
        guard let next = context.next(line) else { NativeDesktop.fail("invalid scene request") }
        environment = next
        retiring = false
        install(first: false)
    }
    #endif
}
#endif

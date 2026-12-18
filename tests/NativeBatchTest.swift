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

#if SCENE_FIXTURE
@main enum Fixture {
    static func main() {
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
        if let descriptor {
            guard descriptor > STDERR_FILENO, fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else {
                NativeDesktop.fail("invalid scene channel")
            }
            _ = context
            _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                        object: nil, queue: nil) { _ in
                guard quitting && !retiring else { NativeDesktop.fail("unexpected termination") }
                signal("T")
            }
        }
        install(first: true)
    }

    @MainActor private static func install(first: Bool) {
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
        if !first {
            app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification, object: NSApp))
        }
    }

    private static func signal(_ value: String) {
        guard let descriptor, value.withCString({ write(descriptor, $0, 1) }) == 1 else {
            NativeDesktop.fail("lost scene channel")
        }
    }

    static func expectQuit(_ app: AppDelegate) {
        guard descriptor != nil else { return }
        guard current === app, !quitting, !retiring else { NativeDesktop.fail("unexpected quit request") }
        quitting = true
    }

    static func finish(_ app: AppDelegate) {
        guard descriptor != nil else { exit(0) }
        guard current === app, !quitting, !retiring else { NativeDesktop.fail("stale or duplicate completion") }
        retiring = true
        // Leave the last test callback before breaking references to its page.
        DispatchQueue.main.async { retire(app) }
    }

    @MainActor private static func retire(_ app: AppDelegate) {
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
        app.web.stopLoading()
        app.web.navigationDelegate = nil
        app.web.uiDelegate = nil
        let bridge = app.web.configuration.userContentController
        bridge.removeAllScriptMessageHandlers()
        bridge.removeAllUserScripts()
        app.web.removeFromSuperview()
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
        drain(app, app.saves, app.web)
    }

    @MainActor private static func drain(_ owner: AppDelegate?, _ writer: SaveCoordinator?, _ page: WKWebView?) {
        if owner != nil || writer != nil || page != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) { [weak owner, weak writer, weak page] in
                drain(owner, writer, page)
            }
            return
        }
        NoteFiles.lastBackup.removeAll()
        guard UserDefaults.standard.synchronize() else { NativeDesktop.fail("test defaults flush failed") }
        signal("S")
        guard let line = readLine() else { NativeDesktop.fail("missing scene request") }
        if line == "end" { exit(0) }
        guard let next = context.next(line) else { NativeDesktop.fail("invalid scene request") }
        environment = next
        retiring = false
        install(first: false)
    }
    #endif
}
#endif

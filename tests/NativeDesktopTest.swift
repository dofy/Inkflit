import AppKit
import WebKit

#if !INKFLIT_INTERACTIVE
class BackgroundPanel: NSPanel {
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing: NSWindow.BackingStoreType, defer flag: Bool) {
        // Retain resizability and the standalone browser's close action.
        var mask = style.intersection([.closable, .resizable])
        mask.insert(.nonactivatingPanel)
        super.init(contentRect: contentRect, styleMask: mask, backing: backing, defer: flag)
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
#endif

enum NativeDesktop {
    static func fail(_ reason: String) -> Never {
        fputs("FAIL native isolation: \(reason)\n", stderr)
        exit(2)
    }

    // Called before NSApplication.shared, preferences, storage or MCP access.
    static func preflight() {
        #if !INKFLIT_INTERACTIVE && !INKFLIT_SETTINGS_PROOF
        SceneTrace.log("startup")
        #endif
        validate(ProcessInfo.processInfo.environment)
        #if !INKFLIT_INTERACTIVE
        for event in [NSApplication.willBecomeActiveNotification, NSApplication.didBecomeActiveNotification,
                      NSWindow.didBecomeMainNotification, NSWindow.didBecomeKeyNotification] {
            _ = NotificationCenter.default.addObserver(forName: event, object: nil, queue: nil) { note in
                fail(note.name == NSWindow.didBecomeKeyNotification ? "window became key" :
                     note.name == NSWindow.didBecomeMainNotification ? "window became main" : "test process activated")
            }
        }
        #endif
    }

    static func validate(_ env: [String: String]) {
        guard env["INKFLIT_ISOLATED_TEST"] == "1",
              let bundle = Bundle.main.bundleIdentifier, bundle.hasPrefix("local.inkflit.tests."),
              bundle == env["INKFLIT_TEST_BUNDLE"],
              let root = env["INKFLIT_TEST_ROOT"],
              let path = env["INKFLIT_DATA_PATH"] else { fail("missing isolated fixture") }
        let base = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL
        func contained(_ path: String) -> Bool {
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(base.path + "/")
        }
        guard contained(Bundle.main.bundlePath), contained(path) else { fail("fixture outside test root") }
        for key in ["INKFLIT_EDIT_READY_PATH", "INKFLIT_HIDDEN_READY_PATH", "INKFLIT_SEARCH_CAPTURE"] {
            if let output = env[key], !contained(output) { fail("output outside test root") }
        }
        if CommandLine.arguments.contains("--mcp") || env["INKFLIT_AUTOMATION_TEST"] == "1" {
            guard let socket = env["INKFLIT_SOCKET_PATH"], contained(socket) else { fail("missing fixture socket") }
        }
        #if INKFLIT_INTERACTIVE
        guard env["INKFLIT_INTERACTIVE_CASE"] != nil else { fail("interactive case required") }
        #else
        guard let group = pid_t(env["INKFLIT_QUEUE_GROUP"] ?? ""), group > 1,
              getpgrp() == group, getsid(0) == group,
              let guardPID = pid_t(env["INKFLIT_OBSERVER_PID"] ?? ""), guardPID > 1,
              kill(guardPID, 0) == 0 else { fail("missing live supervisor") }
        var pathBytes = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let capacity = UInt32(pathBytes.count)
        guard proc_pidpath(guardPID, &pathBytes, capacity) > 0,
              URL(fileURLWithPath: String(cString: pathBytes)).resolvingSymlinksInPath().path
                == base.appendingPathComponent("FocusGuard").path else { fail("wrong observer executable") }
        #endif
    }

    #if !INKFLIT_INTERACTIVE
    static func keyInput(_ code: UInt16, _ text: String, _ base: String, _ flags: NSEvent.ModifierFlags) -> [String: Any] {
        ["scan": Int(code), "text": text, "base": base,
         "metaKey": flags.contains(.command), "altKey": flags.contains(.option),
         "ctrlKey": flags.contains(.control), "shiftKey": flags.contains(.shift)]
    }

    // Exercise real order-out, layout, delegate and save callbacks. This window
    // must never be a key window, intercept clicks, or appear on any display.
    static func present(_ window: NSWindow) {
        window.ignoresMouseEvents = true
        window.alphaValue = 0
        window.animationBehavior = .none
        window.collectionBehavior = [.stationary, .ignoresCycle, .transient]
        let left = NSScreen.screens.map(\.frame.minX).min() ?? 0
        window.setFrameOrigin(NSPoint(x: left - window.frame.width - 1024, y: 0))
        checkPanel(window, .positioned)
        if !window.isVisible { window.order(.below, relativeTo: 0) }
        checkPanel(window, .ordered)
        window.contentView?.layoutSubtreeIfNeeded()
        checkPanel(window, .laidOut)
    }

    private enum PanelPhase: String { case positioned, ordered, laidOut }

    private static func checkPanel(_ window: NSWindow, _ phase: PanelPhase) {
        let key = window.isKeyWindow
        let active = NSApp.isActive
        let visible = window.isVisible
        let alphaZero = window.alphaValue == 0
        let screens = NSScreen.screens
        let intersectsScreen = screens.contains { $0.frame.intersects(window.frame) }
        #if INKFLIT_SETTINGS_PROOF
        fputs("Settings panel \(phase.rawValue) key=\(key) active=\(active) visible=\(visible) " +
              "alphaZero=\(alphaZero) intersectsScreen=\(intersectsScreen)\n", stderr)
        #endif
        guard !key else { fail("offscreen presentation failed (key window)") }
        guard !active else { fail("offscreen presentation failed (active app)") }
        if phase == .positioned {
            #if INKFLIT_SETTINGS_PROOF
            guard !visible else { fail("panel visible before ordering") }
            #endif
        } else {
            guard visible else { fail("offscreen presentation failed (window not visible)") }
        }
        guard alphaZero else { fail("offscreen presentation failed (nonzero alpha)") }
        guard !intersectsScreen else { fail("offscreen presentation failed (screen intersection)") }
        guard !screens.isEmpty, window is BackgroundPanel, window.styleMask.contains(.nonactivatingPanel),
              !window.styleMask.contains(.titled), !window.canBecomeKey, !window.canBecomeMain,
              window.ignoresMouseEvents, window.attachedSheet == nil, NSApp.keyWindow == nil, NSApp.mainWindow == nil,
              NSApp.windows.filter(\.isVisible).allSatisfy({ panel in
                  panel is BackgroundPanel && panel.ignoresMouseEvents && panel.alphaValue == 0 &&
                  !screens.contains { $0.frame.intersects(panel.frame) }
              }) else { fail("unsafe background panel") }
        #if INKFLIT_SETTINGS_PROOF
        guard NSApp.windows.filter(\.isVisible) == (visible ? [window] : []) else { fail("unsafe settings panel") }
        #endif
    }

    #if !INKFLIT_SETTINGS_PROOF
    @MainActor
    static func probe(_ app: AppDelegate) {
        NativeBatch.task(.focusTask) {
            do {
                let result = try await app.web.callAsyncJavaScript("""
                    window.setVimEnabled(false);
                    for (let i = 0; i < 3; i++) {
                      const editor = document.querySelector('.cm-content');
                      editor.blur();
                      if (document.activeElement === editor) throw Error('blur failed');
                      window.focusEditor();
                      if (document.activeElement !== editor || !editor.cmTile.root.view.hasFocus)
                        throw Error('no DOM editor focus');
                      window.nativeTestKey({scan:7, text:'x', base:'x'});
                      await new Promise(resolve => setTimeout(resolve, 50));
                      if (editor.cmTile.root.view.state.doc.toString() !== 'x'.repeat(i + 1))
                        throw Error('CodeMirror input did not commit');
                    }
                    return document.hasFocus() ? 'system focus' : 'DOM only';
                    """, contentWorld: .page)
                guard !app.window.isKeyWindow, !NSApp.isActive, result as? String == "DOM only" else {
                    fail("unexpected system focus")
                }
                print("PASS non-key WKWebView DOM focus and CodeMirror input (3 cycles)")
                NativeBatch.finish(app)
            } catch { fail("WKWebView probe: \(error)") }
        }
    }
    #endif
    #endif
}

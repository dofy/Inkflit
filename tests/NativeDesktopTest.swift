import AppKit
import WebKit

#if !INKFLIT_INTERACTIVE
final class BackgroundPanel: NSPanel {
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
        let env = ProcessInfo.processInfo.environment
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
        for event in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification] {
            _ = NotificationCenter.default.addObserver(forName: event, object: nil, queue: nil) { _ in
                fail("application activated or window became key")
            }
        }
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
        #if INKFLIT_SETTINGS_PROOF
        checkPanel(window, .positioned)
        window.order(.below, relativeTo: 0)
        checkPanel(window, .ordered)
        #else
        if !window.isVisible { window.order(.below, relativeTo: 0) }
        #endif
        window.contentView?.layoutSubtreeIfNeeded()
        #if INKFLIT_SETTINGS_PROOF
        checkPanel(window, .laidOut)
        #else
        guard !window.isKeyWindow, !NSApp.isActive, window.isVisible, window.alphaValue == 0,
              !NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) else {
            fail("offscreen presentation failed")
        }
        #endif
    }

    #if INKFLIT_SETTINGS_PROOF
    private enum PanelPhase: String { case positioned, ordered, laidOut }

    private static func checkPanel(_ window: NSWindow, _ phase: PanelPhase) {
        let key = window.isKeyWindow
        let active = NSApp.isActive
        let visible = window.isVisible
        let alphaZero = window.alphaValue == 0
        let screens = NSScreen.screens
        let intersectsScreen = screens.contains { $0.frame.intersects(window.frame) }
        fputs("Settings panel \(phase.rawValue) key=\(key) active=\(active) visible=\(visible) " +
              "alphaZero=\(alphaZero) intersectsScreen=\(intersectsScreen)\n", stderr)
        guard !key else { fail("offscreen presentation failed (key window)") }
        guard !active else { fail("offscreen presentation failed (active app)") }
        if phase == .positioned {
            guard !visible else { fail("panel visible before ordering") }
        } else {
            guard visible else { fail("offscreen presentation failed (window not visible)") }
        }
        guard alphaZero else { fail("offscreen presentation failed (nonzero alpha)") }
        guard !intersectsScreen else { fail("offscreen presentation failed (screen intersection)") }
        guard !screens.isEmpty, window is BackgroundPanel, window.styleMask.contains(.nonactivatingPanel),
              !window.styleMask.contains(.titled), !window.canBecomeKey, !window.canBecomeMain,
              window.ignoresMouseEvents, window.attachedSheet == nil, NSApp.keyWindow == nil, NSApp.mainWindow == nil,
              NSApp.windows.filter(\.isVisible) == (visible ? [window] : []) else { fail("unsafe settings panel") }
    }
    #endif

    #if !INKFLIT_SETTINGS_PROOF
    @MainActor
    static func probe(_ app: AppDelegate) {
        Task {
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
                exit(0)
            } catch { fail("WKWebView probe: \(error)") }
        }
    }
    #endif
    #endif
}

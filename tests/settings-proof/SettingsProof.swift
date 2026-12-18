import AppKit
import Carbon

@main @MainActor enum SettingsProof {
    static func main() {
        NativeDesktop.preflight()
        let env = ProcessInfo.processInfo.environment
        guard CommandLine.arguments.count == 1, let path = env["INKFLIT_TEST_ROOT"],
              Bundle.main.bundleIdentifier?.hasPrefix("local.inkflit.tests.settings.") == true,
              env["INKFLIT_DATA_PATH"] == path + "/store/index.json",
              env["CFFIXED_USER_HOME"] == path + "/home", env["HOME"] == path + "/home" else {
            NativeDesktop.fail("invalid settings fixture")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let notes = root.appendingPathComponent("store", isDirectory: true)
        guard let original = proofStamp(root), let fixture = try? ScriptDirectory.root(root),
              fixture.stamp == original else {
            NativeDesktop.fail("invalid fixture root")
        }
        for name in ["store", "images", "home", "tmp"] {
            // Foundation can populate the private home and caches during startup.
            guard let folder = try? fixture.child(name), let contents = try? folder.names(limit: 1),
                  name == "home" || name == "tmp" || contents.isEmpty else {
                NativeDesktop.fail("fixture directory unavailable")
            }
        }
        _ = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification,
                                                    object: nil, queue: nil) { _ in
            NativeDesktop.fail("window became main")
        }
        // AppKit can attempt activation during finishLaunching. Stop at the
        // earliest notification as well as keeping preflight's didBecome checks.
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willBecomeActiveNotification,
                                                    object: nil, queue: nil) { _ in
            NativeDesktop.fail("application about to activate")
        }
        NSApplication.shared.setActivationPolicy(.accessory)
        requireIdle("before finishLaunching")
        guard UserDefaults.standard.object(forKey: "NSOpen") == nil else {
            NativeDesktop.fail("unexpected launch file request")
        }
        NSApp.finishLaunching()
        requireIdle("after finishLaunching")
        do {
            try seed(notes)
            let output = root.appendingPathComponent("images")
            try scenes(notes, output: output, japanese: false)
            try scenes(notes, output: output, japanese: true)
            requireIdle("at exit")
        } catch { NativeDesktop.fail("settings fixture or output failed") }
    }

    private static func requireIdle(_ phase: String) {
        guard NSApp.activationPolicy() == .accessory, !NSApp.isActive,
              NSApp.keyWindow == nil, NSApp.mainWindow == nil, !NSApp.windows.contains(where: \.isVisible) else {
            NativeDesktop.fail("unexpected app or window state \(phase)")
        }
    }

    private static func seed(_ notes: URL) throws {
        let note = StoredNote(id: "fixture", content: "Sample", updated: "2026-01-01T00:00:00Z")
        try NoteFiles.create(NoteSnapshot(notes: [note], selected: note.id), in: notes)
        try NoteFiles.writeSnippets([UserSnippet(trigger: "review", content: "请核对标题、日期和链接。"),
                                     UserSnippet(trigger: "todo", content: "下一步\n- [ ] 整理草稿"),
                                     UserSnippet(trigger: "done", content: "已完成校对。")], to: notes)
        let scripts = notes.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: false)
        let bad = """
        /**
        {"api":1,"name":"Broken"}
        **/
        function main(state) {
          const }
        """
        try bad.write(to: scripts.appendingPathComponent("Broken.js"), atomically: false, encoding: .utf8)
    }

    // Set only process-local preferences. The controller constructs its labels
    // once, so change locale by rebuilding it serially in this same process.
    private static func appearance(_ language: String, dark: Bool, disabled: ScriptID? = nil) {
        UserDefaults.standard.register(defaults: [
            "language": language, "editorColorTheme": dark ? "github-dark" : "github-light",
            "disabledTextScripts": disabled.map { [$0.preferenceKey] } ?? []
        ])
        guard Localization.current == language, EditorColorTheme.current.appearance == (dark ? "dark" : "light") else {
            NativeDesktop.fail("fixture preferences missing")
        }
        NSApp.appearance = EditorColorTheme.current.nativeAppearance
    }

    // Accept exactly one theme action per Space press, only in this process.
    private final class ThemeAction {
        var expected: String?
        func select(_ id: String) {
            guard expected == id else { NativeDesktop.fail("unexpected theme action") }
            expected = nil
            UserDefaults.standard.register(defaults: ["editorColorTheme": id])
        }
    }

    private static func controller(_ notes: URL, theme: ThemeAction) -> SettingsController {
        func forbidden() -> Never { NativeDesktop.fail("unrelated settings action") }
        let controller = SettingsController(
            getShortcut: { "⌘⇧N" }, saveShortcut: { _, _ in forbidden() }, clearShortcut: { forbidden() },
            resetShortcut: { forbidden() }, getStorage: { NoteFiles.index(notes).path },
            changeStorage: { _, _ in forbidden() }, getVimEnabled: { false }, setVimEnabled: { _ in forbidden() },
            getVimDoubleEscape: { false }, setVimDoubleEscape: { _ in forbidden() },
            getVimClipboardSync: { false }, setVimClipboardSync: { _ in forbidden() },
            getIndentation: { "spaces2" }, setIndentation: { _ in forbidden() },
            getCodeLineNumbers: { .init() }, setCodeLineNumbers: { _ in forbidden() },
            setColorTheme: theme.select, getTypography: { .init() }, setTypography: { _ in forbidden() },
            resetWindowSize: { forbidden() }, loginStatus: { .notRegistered }, setLogin: { _ in forbidden() }, updater: nil)
        controller.loadSnippets = { try NoteFiles.readSnippets(notes) }
        controller.loadPlaceholders = { $0([]) }
        controller.loadSnippetControls = { $0([]) }
        controller.saveSnippets = { _ in forbidden() }
        controller.reloadSnippets()
        return controller
    }

    private static func scenes(_ notes: URL, output: URL, japanese: Bool) throws {
        let language = japanese ? "ja" : "zh-Hans"
        appearance(language, dark: false)
        let desktop = ProofDesktop(notes: notes)
        let title = japanese ? "空白を整理" : "清理首尾空格"
        let description = japanese ? "テキストの前後の空白を取り除きます。" : "移除文本开头和末尾的多余空格，保留段落格式。"
        let sample = """
        /**
        {"api":1,"name":"\(title)","description":"\(description)"}
        **/
        function main(state) { state.text = state.text.trim() }
        """
        try sample.write(to: desktop.scripts.appendingPathComponent("Trim.js"), atomically: true, encoding: .utf8)
        let theme = ThemeAction()
        let settings = controller(notes, theme: theme)
        guard let source = settings.window as? SettingsWindow, let content = source.contentView else {
            NativeDesktop.fail("no settings content")
        }
        let visible = source.isVisible
        let intersects = NSScreen.screens.contains { $0.frame.intersects(source.frame) }
        fputs("Settings centered visible=\(visible) intersectsScreen=\(intersects)\n", stderr)
        guard !visible else { NativeDesktop.fail("centered settings window visible") }
        requireIdle("after settings centering")
        source.isRestorable = false

        let library = TextScriptLibrary(load: { folder in
            guard folder == notes else { NativeDesktop.fail("unexpected inventory root") }
            return ScriptManager(notesDirectory: folder).inventory { request in
                request.syntax == .user("Broken.js") ? ScriptIssue(.token, 5) : nil
            }
        })
        library.changeRoot(notes)
        settings.scriptLibrary = library
        library.didChange = { [weak settings] in settings?.refreshScripts() }
        // Keep the controller and its centered window alive, but order only
        // the borderless host. All navigation constraints belong to this root.
        let size = japanese ? NSSize(width: 736, height: 464) : NSSize(width: 784, height: 576)
        let window = BackgroundPanel(contentRect: NSRect(origin: .zero, size: size),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.hidesOnDeactivate = false
        source.contentView = nil
        window.contentView = content
        window.setContentSize(size)
        guard !source.isVisible, content.window === window, window.contentView === content else {
            NativeDesktop.fail("settings content transfer failed")
        }
        desktop.panel = window
        defer {
            library.settingsVisible = false
            library.didChange = nil
            window.orderOut(nil)
            window.close()
            guard settings.window === source, !source.isVisible else { NativeDesktop.fail("unexpected source window") }
            source.close()
        }
        NativeDesktop.present(window)
        settings.select(.snippets)
        settings.showScripts()
        content.layoutSubtreeIfNeeded()
        let page = content.requireView(TextScriptSettings.self)
        page.proofDesktop = desktop
        waitForInventory { page.proofRows.count >= 4 }
        guard page.proofRows.count == 29, page.proofRows[0].script == .user("Broken.js"),
              page.proofRows[0].issue == ScriptIssue(.token, 5),
              page.proofRows[1].script == .user("Trim.js"), page.proofRows[1].label == title,
              page.proofRows.dropFirst(2).allSatisfy({ !$0.script.user && $0.issue == nil }) else {
            NativeDesktop.fail("unexpected catalog")
        }
        let proof = ContentProof(window: window, root: content, size: size, output: output)
        if japanese {
            try proof.scripts(page, row: 1, name: "05-japanese")
            return
        }

        try proof.scripts(page, row: 1, name: "01-user")
        let disabled = page.proofRows[2].script
        appearance(language, dark: true, disabled: disabled)
        settings.refreshTheme()
        settings.refreshScripts()
        try proof.scripts(page, row: 0, name: "02-failure-dark", disabled: disabled)
        appearance(language, dark: false, disabled: disabled)
        settings.refreshTheme()
        settings.refreshScripts()
        try proof.scripts(page, row: 3, name: "03-built-in")
        settings.showSnippets()
        try proof.snippets(settings.testSnippetsEditor())
        settings.showScripts()
        try exerciseActions(page, desktop: desktop)
        settings.select(.appearance)
        try swatches(settings, proof: proof, action: theme, dark: false)
        try swatches(settings, proof: proof, action: theme, dark: true)
    }

    private static func swatches(_ settings: SettingsController, proof: ContentProof,
                                 action: ThemeAction, dark: Bool) throws {
        appearance("zh-Hans", dark: dark)
        settings.refreshTheme()
        proof.root.layoutSubtreeIfNeeded()
        let grid = proof.root.requireView(ThemeSwatchGrid.self)
        let cards = grid.swatches
        let original = dark ? "github-dark" : "github-light"
        let next = dark ? "gruvbox-dark" : "rose-pine-dawn"
        let catalog = EditorColorTheme.all
        let light = catalog.filter { $0.appearance == "light" }
        let deep = catalog.filter { $0.appearance == "dark" }
        guard light.count == 5, deep.count == 7, Set(catalog.map(\.id)).count == 12,
              cards.map({ $0.theme.id }) == (light + deep).map(\.id),
              let start = cards.first(where: { $0.theme.id == original }),
              let target = cards.first(where: { $0.theme.id == next }),
              grid.selectedThemeID == original else { NativeDesktop.fail("unexpected theme grid") }
        grid.scrollToVisible(grid.bounds.insetBy(dx: 0, dy: -5))

        // Call only the focused swatch. Never post events or activate the panel.
        func key(_ code: Int, _ characters: String, on card: ThemeSwatch) {
            guard proof.window.firstResponder === card, card.window === proof.window,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: proof.window.windowNumber, context: nil,
                                              characters: characters, charactersIgnoringModifiers: characters,
                                              isARepeat: false, keyCode: UInt16(code)) else {
                NativeDesktop.fail("missing theme key target")
            }
            card.keyDown(with: event)
        }

        func capture(_ name: String, selected: String) throws {
            let responder = (proof.window.firstResponder as? ThemeSwatch)?.theme.id ?? "none"
            let value = target.accessibilityValue() as? Int ?? -1
            fputs("Settings \(name) cards=\(cards.count) firstResponder=\(responder) " +
                  "selectedThemeID=\(grid.selectedThemeID) accessibilityValue=\(value)\n", stderr)
            try proof.captureContent(name, dark: dark, language: "zh-Hans") {
                guard proof.window.firstResponder === target, action.expected == nil,
                      EditorColorTheme.current.id == selected, grid.selectedThemeID == selected,
                      cards.allSatisfy({ card in
                          card.isEnabled && card.accessibilityLabel() == card.theme.name &&
                          card.accessibilityValue() as? Int == (card.theme.id == selected ? 1 : 0)
                      }) else { NativeDesktop.fail("theme focus or selection mismatch") }
                return cards
            }
            print("PASS \(name) \(Int(proof.size.width))x\(Int(proof.size.height))")
            fflush(stdout)
        }

        guard proof.window.makeFirstResponder(start) else { NativeDesktop.fail("cannot focus theme") }
        key(kVK_RightArrow, "\u{f703}", on: start)
        try capture(dark ? "08-appearance-focus-dark" : "06-appearance-focus-light", selected: original)
        action.expected = next
        key(kVK_Space, " ", on: target)
        guard action.expected == nil else { NativeDesktop.fail("missing Space action") }
        settings.refreshTheme()
        try capture(dark ? "09-appearance-selected-dark" : "07-appearance-selected-light", selected: next)
    }

    private static func waitForInventory(_ ready: () -> Bool) {
        let limit = ProcessInfo.processInfo.systemUptime + 3
        while !ready() {
            guard ProcessInfo.processInfo.systemUptime < limit else { NativeDesktop.fail("inventory timeout") }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
    }

    private static func exerciseActions(_ page: TextScriptSettings, desktop: ProofDesktop) throws {
        func send(_ key: String) {
            page.layoutSubtreeIfNeeded()
            let button = page.requireView(NSButton.self) { $0.title == L(key) }
            guard button.isEnabled, button.target === page, button.sendAction(button.action, to: page) else {
                NativeDesktop.fail("script button action failed")
            }
        }
        send("scripts.new")
        waitForInventory {
            let row = page.proofTable.selectedRow
            return page.proofRows.indices.contains(row) && page.proofRows[row].script == .user(desktop.newFile)
        }
        let original = try Data(contentsOf: desktop.created)
        guard desktop.calls == ["edit"], !original.isEmpty else { NativeDesktop.fail("new script was not opened") }
        send("scripts.open")
        send("scripts.finder")
        send("scripts.delete")
        guard desktop.calls == ["edit", "edit", "reveal", "cancel"],
              try Data(contentsOf: desktop.created) == original else { NativeDesktop.fail("cancel changed the file") }
        send("scripts.delete")
        waitForInventory { !page.proofRows.contains { $0.script == .user(desktop.newFile) } }
        guard desktop.calls == ["edit", "edit", "reveal", "cancel", "confirm", "trash"],
              try Data(contentsOf: desktop.removed) == original else { NativeDesktop.fail("wrong simulated trash result") }
        print("PASS page actions and simulated cancel/confirm")
        fflush(stdout)
    }
}

import Cocoa
import WebKit

struct EditorTypography {
    static let defaultSize = 14
    static let sizes = 10...32
    static let families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    let family: String
    var size: Int
    var systemBody = false
    var focusWriting = false
    var attachmentNames = false

    init(family: String = "", size: Int = defaultSize) {
        self.family = family.isEmpty || Self.families.contains(family) ? family : ""
        self.size = Self.sizes.contains(size) ? size : Self.defaultSize
    }
}

struct CodeLineNumberPreferences {
    var enabled = false
    var relative = false
}

// Settings and commands use the same preferences and WebKit setters.
extension AppDelegate {
    func syncEditorPreferences() {
        syncEditorTheme()
        syncUserSnippets()
        syncSnippetPreferences()
        syncLanguage()
        syncCodeIndentation()
        syncCodeLineNumbers()
        syncVimEnabled()
        syncVimDoubleEscape()
        syncVimClipboard()
        web.evaluateJavaScript("window.setWindowPinMode?.('\(windowPinMode.rawValue)')", completionHandler: nil)
        if let history = javaScriptJSON(UserDefaults.standard.stringArray(forKey: "commandPaletteHistory") ?? []) {
            web.evaluateJavaScript("window.setCommandHistory?.(\(history))", completionHandler: nil)
        }
        applyEditorTypography(editorTypography())
    }

    func vimEnabled() -> Bool {
        UserDefaults.standard.object(forKey: "vimEnabled") as? Bool ?? true
    }
    func updateVimEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "vimEnabled")
        PressAndHold.apply(vimEnabled: enabled)
        syncVimEnabled()
    }
    func syncVimEnabled() {
        web.evaluateJavaScript("window.setVimEnabled?.(\(vimEnabled() ? "true" : "false"))", completionHandler: nil)
    }
    func vimDoubleEscape() -> Bool {
        UserDefaults.standard.object(forKey: "vimDoubleEscape") as? Bool ?? true
    }
    func updateVimDoubleEscape(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "vimDoubleEscape")
        syncVimDoubleEscape()
    }
    private func syncVimDoubleEscape() {
        web.evaluateJavaScript("window.setVimDoubleEscape?.(\(vimDoubleEscape() ? "true" : "false"))", completionHandler: nil)
    }
    func vimClipboardSync() -> Bool { UserDefaults.standard.bool(forKey: "vimClipboardSync") }
    func updateVimClipboardSync(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "vimClipboardSync")
        syncVimClipboard()
    }
    private func syncVimClipboard() {
        web.evaluateJavaScript("window.setVimClipboardSync?.(\(vimClipboardSync() ? "true" : "false"))", completionHandler: nil)
    }
    var windowPinMode: WindowPinMode { WindowPinMode.current() }
    func codeIndentation() -> String {
        let value = UserDefaults.standard.string(forKey: "codeIndentation") ?? "spaces2"
        return ["spaces2", "spaces4", "tabs"].contains(value) ? value : "spaces2"
    }
    func updateCodeIndentation(_ value: String) {
        guard ["spaces2", "spaces4", "tabs"].contains(value) else { return }
        UserDefaults.standard.set(value, forKey: "codeIndentation")
        syncCodeIndentation()
    }
    func syncCodeIndentation() {
        let value = codeIndentation()
        web.evaluateJavaScript("window.setCodeIndentation?.('\(value)')", completionHandler: nil)
    }
    func codeLineNumbers() -> CodeLineNumberPreferences {
        let defaults = UserDefaults.standard
        return CodeLineNumberPreferences(enabled: defaults.bool(forKey: "showCodeLineNumbers"),
                                         relative: defaults.bool(forKey: "relativeCodeLineNumbers"))
    }
    func updateCodeLineNumbers(_ preferences: CodeLineNumberPreferences) {
        let defaults = UserDefaults.standard
        defaults.set(preferences.enabled, forKey: "showCodeLineNumbers")
        defaults.set(preferences.relative, forKey: "relativeCodeLineNumbers")
        syncCodeLineNumbers()
    }
    private func syncCodeLineNumbers() {
        let preferences = codeLineNumbers()
        web.evaluateJavaScript("window.setCodeLineNumbers?.(\(preferences.enabled), \(preferences.relative))", completionHandler: nil)
    }
    func selectEditorTheme(_ id: String) {
        guard let theme = EditorColorTheme.all.first(where: { $0.id == id }) else { return }
        UserDefaults.standard.set(theme.id, forKey: "editorColorTheme")
        NSApp.appearance = theme.nativeAppearance
        web.underPageBackgroundColor = theme.paper
        window.contentView?.layer?.backgroundColor = theme.paper.cgColor
        imagePreview?.backgroundColor = theme.paper
        syncEditorTheme()
        settingsController?.refreshTheme()
    }

    private func syncEditorTheme() {
        web.callAsyncJavaScript("window.setEditorTheme?.(id)", arguments: ["id": EditorColorTheme.current.id],
                                in: nil, in: .page, completionHandler: nil)
    }

    func editorTypography() -> EditorTypography {
        let defaults = UserDefaults.standard
        var typography = EditorTypography(family: defaults.string(forKey: "editorFontFamily") ?? "",
                                          size: defaults.integer(forKey: "editorFontSize"))
        typography.systemBody = defaults.bool(forKey: "systemBody")
        typography.focusWriting = defaults.bool(forKey: "focusWriting")
        typography.attachmentNames = defaults.bool(forKey: "attachmentNames")
        return typography
    }
    func updateEditorTypography(_ typography: EditorTypography) {
        UserDefaults.standard.set(typography.family, forKey: "editorFontFamily")
        UserDefaults.standard.set(typography.size, forKey: "editorFontSize")
        UserDefaults.standard.set(typography.systemBody, forKey: "systemBody")
        UserDefaults.standard.set(typography.focusWriting, forKey: "focusWriting")
        UserDefaults.standard.set(typography.attachmentNames, forKey: "attachmentNames")
        applyEditorTypography(typography)
    }
    func applyEditorTypography(_ typography: EditorTypography) {
        guard let arguments = javaScriptJSON([typography.family, typography.size,
            ["systemBody": typography.systemBody, "focusWriting": typography.focusWriting, "attachmentNames": typography.attachmentNames]]) else { return }
        web?.evaluateJavaScript("window.setEditorTypography?.(...\(arguments))", completionHandler: nil)
    }
    func syncLanguage() {
        guard let json = javaScriptJSON([Localization.current]) else { return }
        web?.evaluateJavaScript("window.setLanguage?.(\(json)[0])", completionHandler: nil)
        if let menu = NSApp.mainMenu, menu.items.count >= 3 {
            if let app = menu.items[0].submenu, app.items.count >= 3 { app.items[0].title = L("app.settingsMenu"); app.items[2].title = L("app.quit") }
            menu.items[1].title = L("app.edit"); menu.items[1].submenu?.title = L("app.edit")
            if let edit = menu.items[1].submenu { for (i, key) in ["app.cut", "app.copy", "app.paste", "app.selectAll"].enumerated() where i < edit.items.count { edit.items[i].title = L(key) } }
            menu.items[2].title = L("app.window"); menu.items[2].submenu?.title = L("app.window"); menu.items[2].submenu?.items.first?.title = L("app.closeWindow")
        }
        if let menu = status?.menu {
            for (action, key) in [(#selector(showWindow), "app.open"), (#selector(showSearch), "palette.searchNotes"),
                                  (#selector(showSettings), "app.settingsMenu"), (#selector(showHelp), "settings.openHelp"),
                                  (#selector(NSApplication.terminate(_:)), "app.quit")] {
                menu.items.first { $0.action == action }?.title = L(key)
            }
        }
        if !isolatedTest { if hotKey != nil || hotKeyDisabled { updateHotKeyLabel() } else { reportHotKeyFailure() } }
    }
}

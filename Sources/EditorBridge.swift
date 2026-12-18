import Cocoa
import WebKit
import Sparkle
import ServiceManagement

// Dispatch messages from the note editor. Attachment replies use a separate
// WKScriptMessageHandlerWithReply and stay with the attachment lifecycle.
extension AppDelegate {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "commandHistory", let ids = body["ids"] as? [String] {
            UserDefaults.standard.set(ids, forKey: "commandPaletteHistory")
            return
        }
        if type == "toolbarRegions", let width = body["width"] as? NSNumber, let regions = body["rects"] as? [[String: NSNumber]], !regions.isEmpty {
            let rects = regions.compactMap { region -> NSRect? in
                guard let x=region["x"]?.doubleValue, let y=region["y"]?.doubleValue,
                      let w=region["width"]?.doubleValue, let h=region["height"]?.doubleValue,
                      [x,y,w,h].allSatisfy(\.isFinite), w > 0, h > 0 else { return nil }
                return NSRect(x:x,y:y,width:w,height:h)
            }
            if rects.count == regions.count && width.doubleValue.isFinite && width.doubleValue > 0 {
                toolbarDrag.buttonRects = rects; toolbarDrag.measuredWidth = width.doubleValue
            }
            return
        }
        if type == "command", let action = body["action"] as? String {
            let value = body["value"] as? String ?? ""
            switch action {
            case "open-note-url":
                guard message.webView === web, message.frameInfo.isMainFrame,
                      message.frameInfo.request.url?.standardizedFileURL == notePageURL.standardizedFileURL,
                      let url = URL(string: value), let scheme = url.scheme?.lowercased(),
                      !["about", "blob", "data", "file", "javascript", "vbscript", "webkit"].contains(scheme),
                      value.dropFirst(scheme.count).hasPrefix("://") ||
                        ["mailto", "tel", "sms", "facetime", "facetime-audio", "x-apple.systempreferences"].contains(scheme) else { return }
                #if INKFLIT_NATIVE_TEST
                if isolatedTest { testOpenedNoteURLs.append(url); return }
                #endif
                if !NSWorkspace.shared.open(url) { showCommandToast("toast.linkOpenFailed") }
            case "settings": showSettings()
            case "edit-settings": withSettings(.edit) { _ in }
            case "check-for-updates":
                guard let updater = updateController?.updater, updater.canCheckForUpdates else { return }
                updater.checkForUpdates()
            case "mcp-settings": withSettings(.mcp) { _ in }
            case "hide-window":
                if let settings = openSettings { bringSettingsForward(settings) }
                else { hideWindow(automatically: true) }
            case "pin-window":
                guard let mode = WindowPinMode(rawValue: value) else { return }
                UserDefaults.standard.set(mode.rawValue, forKey: "windowPinMode")
                mode.apply(to: window)
            case "quit": NSApp.terminate(nil)
            case "record-shortcut": withSettings(.general) { $0.recordGlobalShortcut() }
            case "clear-shortcut":
                clearShortcut()
                settingsController?.refresh()
                showCommandToast("settings.globalShortcutCleared")
            case "reset-shortcut":
                if let error = restoreDefaultShortcut() { showError(error) }
                else { showCommandToast("toast.globalShortcutRestored", shortcutLabel()) }
                settingsController?.refresh()
            #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
            case "login-settings": NativeDesktop.fail("opening System Settings")
            #else
            case "login-settings": SMAppService.openSystemSettingsLoginItems()
            #endif
            case "choose-notes-folder": withSettings(.data) { $0.chooseStoragePressed() }
            case "restore-version": showRecovery(.backups, currentID: value.isEmpty ? nil : value)
            case "restore-trash": showRecovery(.trash)
            case "rebuild-index": withSettings(.data) { $0.rebuildPressed() }
            case "snippet-add": withSettings(.snippets) { $0.addSnippet() }
            case "snippet-remove": withSettings(.snippets) { $0.removeSnippet() }
            case "snippet-placeholder": withSettings(.snippets) { $0.insertSnippetPlaceholder() }
            case "toggle-vim": updateVimEnabled(!vimEnabled()); settingsController?.refresh()
            case "vim-double-escape":
                guard value == "on" || value == "off" else { return }
                updateVimDoubleEscape(value == "on"); settingsController?.refresh()
            case "reset-window-size": resetWindowSize()
            case "editor-theme": selectEditorTheme(value)
            case "editor-font-size":
                var typography = editorTypography()
                let range = EditorTypography.sizes
                let size: Int
                switch value {
                case "increase": size = min(range.upperBound, typography.size + 1)
                case "decrease": size = max(range.lowerBound, typography.size - 1)
                default: return
                }
                if size != typography.size {
                    UserDefaults.standard.set(size, forKey: "editorFontSize")
                    typography.size = size
                    applyEditorTypography(typography)
                    settingsController?.refresh()
                }
                showCommandToast("toast.editorFontSize", String(size))
            case "indent": updateCodeIndentation(value); settingsController?.refresh()
            case "code-line-numbers", "relative-line-numbers":
                guard value == "on" || value == "off" else { return }
                var numbers = codeLineNumbers()
                if action == "code-line-numbers" {
                    numbers.enabled = value == "on"
                } else {
                    guard numbers.enabled else { return }
                    numbers.relative = value == "on"
                }
                updateCodeLineNumbers(numbers)
                settingsController?.refresh()
            case "language":
                guard value == "system" || Localization.supported.contains(value) else { return }
                UserDefaults.standard.set(value, forKey: "language"); syncLanguage()
                settingsController?.window?.close(); settingsController = nil
            case "backup":
                let defaults = UserDefaults.standard
                if value == "off" { defaults.set(0, forKey: "backupVersionLimit") }
                else if value == "unlimited" { defaults.set(-1, forKey: "backupVersionLimit") }
                else if let count = Int(value), count > 0 {
                    let limit = min(1_000_000, count)
                    defaults.set(limit, forKey: "backupPreviousLimit"); defaults.set(limit, forKey: "backupVersionLimit")
                } else { return }
                settingsController?.refresh()
            case "login":
                guard value == "on" || value == "off" else { return }
                #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
                if let error = setLoginItem(value == "on") { showError(error) }
                #else
                if let error = setLoginItem(value == "on") { showError(error) }
                else if value == "on" && loginItemStatus() == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                #endif
                settingsController?.refresh()
            case "state":
                let defaults = UserDefaults.standard
                let numbers = codeLineNumbers()
                let limit = NoteFiles.backupVersionLimit(defaults)
                let login = loginItemStatus()
                let state: [String: String] = [
                    "editor-theme": EditorColorTheme.current.id,
                    "check-for-updates": updateController?.updater.canCheckForUpdates == true ? "on" : "off",
                    "settings-shortcut": menuShortcut(#selector(showSettings)),
                    "hide-window-shortcut": menuShortcut(#selector(closeActiveWindow)),
                    "quit-shortcut": menuShortcut(#selector(NSApplication.terminate(_:))),
                    "vim-double-escape": vimDoubleEscape() ? "on" : "off",
                    "indent": codeIndentation(), "language": Localization.preference,
                    "code-line-numbers": numbers.enabled ? "on" : "off",
                    "relative-line-numbers": numbers.relative ? "on" : "off",
                    "backup": limit == 0 ? "off" : limit < 0 ? "unlimited" : String(limit),
                    "login": login == .enabled || login == .requiresApproval ? "on" : "off"]
                if let text = javaScriptJSON(state) {
                    web.evaluateJavaScript("window.setCommandState(\(text))", completionHandler: nil)
                }
            case "onboarding": generateOnboarding { [weak self] error in if let error { self?.showError(error) } }
            case "help": showHelp()
            case "manage-scripts": withSettings(.snippets) { $0.showScripts() }
            case "reload-scripts": scripts.reload()
            case "snippets": withSettings(.snippets) { _ in }
            default: break
            }
            return
        }
        // Values the page cannot read itself; answered with window.resolveNativeRequest.
        // Looked up off the main thread: the computer name can wait on name resolution.
        if type == "request", let id = (body["id"] as? NSNumber)?.intValue, let action = body["action"] as? String {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let value = MachineInfo.value(for: action)
                DispatchQueue.main.async {
                    guard let self, let text = self.javaScriptJSON([value ?? "Not available"]) else { return }
                    self.web.evaluateJavaScript("window.resolveNativeRequest(\(id), \(value != nil), \(text)[0])", completionHandler: nil)
                }
            }
            return
        }
        if type == "copyText", let content = body["content"] as? String {
            #if INKFLIT_NATIVE_TEST
            let pasteboard = testCodePasteboard ?? privatePasteboard
            #else
            let pasteboard = NSPasteboard.general
            #endif
            pasteboard.clearContents()
            let copied = pasteboard.setString(content, forType: .string)
            let code = body["kind"] as? String == "code"
            showCommandToast(copied ? (code ? "toast.codeCopied" : "toast.copied") : (code ? "toast.codeCopyFailed" : "toast.copyFailed"))
            return
        }
        if type == "mode", let mode = body["mode"] as? String {
            setEditorMode(mode)
            return
        }
        guard type == "save", let json = body["json"] as? String,
              let revision = (body["revision"] as? NSNumber)?.intValue, revision > 0 else { return }
        saves.submit(.init(revision: revision, json: json))
    }
    private func showCommandToast(_ key: String, _ value: String = "") {
        guard let arguments = javaScriptJSON([key, value]) else { return }
        web.evaluateJavaScript("window.showToast?.(...\(arguments))", completionHandler: nil)
    }
}

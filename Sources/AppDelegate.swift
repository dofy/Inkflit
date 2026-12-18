import Cocoa
import WebKit
import Carbon
import ServiceManagement
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    var window: NotePanel!
    var web: WKWebView!
    var toolbarDrag: ToolbarDragView!
    var status: NSStatusItem!
    var hotKey: EventHotKeyRef?
    var hotKeyID: UInt32 = 0
    var hotKeyItem: NSMenuItem!
    var settingsController: SettingsController?
    private var recoveryBrowser: RecoveryBrowser?
    var updateController: SPUStandardUpdaterController?
    private(set) var imagePreview: ImagePreviewPanel?
    private var attachmentPicker: NSSavePanel?
    var reopenLanguageSettings = false
    var activationObserver: NSObjectProtocol?
    let isolatedTest = ProcessInfo.processInfo.environment["INKFLIT_ISOLATED_TEST"] == "1"
    var usesNoteFiles: Bool {
        #if INKFLIT_NATIVE_TEST
        return !isolatedTest || ProcessInfo.processInfo.environment["INKFLIT_FILE_STORAGE_TEST"] == "1"
        #else
        return true
        #endif
    }
    var insertMode = false
    private var completionNeedsASCII = false
    var savedInputSource: TISInputSource?
    var forcedInputSourceID: String?
    var hotKeyCode: UInt32 = 49
    var hotKeyModifiers: UInt32 = UInt32(controlKey | optionKey)
    var hotKeyDisabled = false
    var testLoginStatus: SMAppService.Status = .notRegistered
    lazy var saves: SaveCoordinator = {
        let coordinator = SaveCoordinator(files: usesNoteFiles, isolated: isolatedTest)
        coordinator.didReplace = { [weak self] before, after in
            self?.scriptJobs.reconcile(before: before, after: after)
        }
        coordinator.report = { [weak self] ok, message, revision in
            self?.reportSaveResult(ok, error: message, revision: revision)
        }
        return coordinator
    }()
    var storageURL: URL! {
        get { saves.url }
        set {
            if saves.url != nil && saves.url != newValue { scriptJobs.cancelAll(changingStore: true) }
            saves.url = newValue
            if let newValue { scripts.changeRoot(newValue.deletingLastPathComponent()) }
        }
    }
    lazy var scripts: TextScriptLibrary = {
        let library = TextScriptLibrary()
        library.didChange = { [weak self, weak library] in
            guard let self, let library else { return }
            self.settingsController?.refreshScripts()
            if library.paletteVisible {
                let rows = library.inventory?.available(disabled: library.preferences.disabled).map(\.row) ?? []
                self.web?.callAsyncJavaScript("window.syncScriptCatalog?.(rows)", arguments: ["rows": rows],
                                              in: nil, in: .page, completionHandler: nil)
            }
        }
        return library
    }()
    lazy var scriptJobs = TextScriptJobs(app: self)
    lazy var scriptNotifications = TextScriptNotifications(app: self)
    func scriptCipher(_ id: String) -> NoteCipher? {
        guard !lockingNotes, hasProtectionFocus else { return nil }
        return noteSession?.id == id ? noteSession?.cipher : inactiveNoteKeys[id]
    }
    private var rebuildRequested = false
    private var refreshRequested = false
    private var noteSession: (id: String, cipher: NoteCipher)?
    private var inactiveNoteKeys: [String: NoteCipher] = [:]
    private var lockingNotes = false
    private var hasProtectionFocus: Bool {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        // Only the encrypted-note fixtures opt into this focus. Hiding or
        // blurring the note must still revoke access during the handoff.
        let env = ProcessInfo.processInfo.environment
        return isolatedTest && (env["INKFLIT_PROTECTION_TEST"] == "1" || env["INKFLIT_TEXT_SCRIPTS_TEST"] == "1")
            && window.isVisible && !hidePending && testProtectionFocus
        #else
        return NSApp.isActive && window.isKeyWindow
        #endif
    }
    #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
    var testProtectionFocus = false
    #endif
    var loadedSnapshot: NoteSnapshot? {
        get { saves.loaded }
        set { saves.loaded = newValue }
    }
    private var hideGeneration = 0
    private(set) var hidePending = false
    private(set) var terminationPending = false
    private var relocatingWindow = false
    private lazy var automation = AutomationCoordinator(app: self)
    let notePageURL = Bundle.main.resourceURL!.appendingPathComponent("web/index.html")
    #if INKFLIT_NATIVE_TEST
    var testSuccessfulSaves: Int { saves.saveTimes.count }
    var testSaveRetryScheduled: Bool { saves.retryScheduled }
    var testSaveTimes: [TimeInterval] { saves.saveTimes }
    var testAutomationCallbacks: [URL] = []
    var testOpenedNoteURLs: [URL] = []
    let privatePasteboard = NSPasteboard.withUniqueName()
    var testPickerCancellations = 0
    var testCodePasteboard: NSPasteboard?
    var testVimPasteboard: NSPasteboard?
    var testRecoveryBrowser: RecoveryBrowser? { recoveryBrowser }
    #endif
    var requireExistingStorage: Bool {
        get { saves.requireExisting }
        set { saves.requireExisting = newValue }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NoteFiles.onRecoveryConflict = { [weak self] backup in
            DispatchQueue.main.async { self?.showError(L("error.saveRecoveryConflict") + "\n" + backup.path) }
        }
        NSApp.setActivationPolicy(.accessory)
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        guard NSApp.activationPolicy() == .accessory, !NSApp.isActive else {
            NativeDesktop.fail("unexpected activation policy")
        }
        #endif
        #if INKFLIT_NATIVE_TEST
        if isolatedTest, let value = ProcessInfo.processInfo.environment["INKFLIT_NATIVE_INDENT"] {
            UserDefaults.standard.set(value, forKey: "codeIndentation")
        }
        if isolatedTest, let value = ProcessInfo.processInfo.environment["INKFLIT_TEST_UI_LANGUAGE"] {
            UserDefaults.standard.set(value, forKey: "language")
        }
        #endif
        NSApp.appearance = EditorColorTheme.current.nativeAppearance
        configureStorage()
        _ = scriptNotifications
        // Accessory apps still need the standard edit responder actions for WKWebView.
        let mainMenu = NSMenu()
        let appRoot = NSMenuItem(title: "Inkflit", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "Inkflit")
        let settingsItem = appMenu.addItem(withTitle: L("app.settingsMenu"), action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("app.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appRoot.submenu = appMenu; mainMenu.addItem(appRoot)
        let editRoot = NSMenuItem(title: L("app.edit"), action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: L("app.edit"))
        editMenu.addItem(withTitle: L("app.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("app.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("app.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("app.selectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editRoot.submenu = editMenu; mainMenu.addItem(editRoot)
        let windowRoot = NSMenuItem(title: L("app.window"), action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: L("app.window"))
        let closeItem = windowMenu.addItem(withTitle: L("app.closeWindow"), action: #selector(closeActiveWindow), keyEquivalent: "w")
        closeItem.target = self
        windowRoot.submenu = windowMenu; mainMenu.addItem(windowRoot); NSApp.mainMenu = mainMenu
        let config = WKWebViewConfiguration()
        #if INKFLIT_NATIVE_TEST
        config.websiteDataStore = .nonPersistent()
        #if !INKFLIT_INTERACTIVE
        if #available(macOS 14, *) { config.preferences.inactiveSchedulingPolicy = .none }
        #endif
        #endif
        if let theme = javaScriptJSON([EditorColorTheme.current.id]) {
            config.userContentController.addUserScript(WKUserScript(source: "document.documentElement.dataset.editorTheme = \(theme)[0]",
                                                                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        config.userContentController.add(self, name: "inkflit")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "inkflitTextScripts")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "inkflitAttachment")
        web = DragWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self; web.uiDelegate = self
        web.underPageBackgroundColor = EditorColorTheme.current.paper
        web.wantsLayer = true
        let visible = NSScreen.main?.visibleFrame.size ?? NSSize(width: 800, height: 832)
        let defaultSize = WindowPlacement.defaultSize(in: visible)
        var style: NSWindow.StyleMask = [.borderless, .resizable]
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        style.insert(.nonactivatingPanel)
        #endif
        window = NotePanel(contentRect: NSRect(origin: .zero, size: defaultSize), styleMask: style, backing: .buffered, defer: false)
        window.title = "Inkflit"; window.minSize = NSSize(width: min(300, defaultSize.width), height: min(280, defaultSize.height))
        // Keep the note below system overlays such as macOS screenshot selection.
        window.isFloatingPanel = false; window.hidesOnDeactivate = false
        // Join the active Space of the display it is shown on instead of pulling
        // the user back to the Space where the note was last open.
        windowPinMode.apply(to: window)
        let container = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        web.frame = container.bounds; web.autoresizingMask = [.width, .height]
        container.addSubview(web)
        toolbarDrag = ToolbarDragView(frame: NSRect(x: 0, y: container.bounds.height - 46, width: container.bounds.width, height: 46))
        toolbarDrag.autoresizingMask = [.width, .minYMargin]; container.addSubview(toolbarDrag)
        window.installContent(container, paper: EditorColorTheme.current.paper)
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(checkAttachmentSheetFocus(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: nil)
        if let size = savedWindowSize() { window.setFrame(NSRect(origin: .zero, size: size), display: false) }
        window.center()
        applyEditorTypography(editorTypography())
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let self, !self.isolatedTest, self.window.isVisible,
                  let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  activated.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            self.hideWindow(automatically: true)
        }
        web.loadFileURL(notePageURL, allowingReadAccessTo: notePageURL.deletingLastPathComponent())
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "hotKeyCode") != nil { hotKeyCode = UInt32(defaults.integer(forKey: "hotKeyCode")); hotKeyModifiers = UInt32(defaults.integer(forKey: "hotKeyModifiers")) }
        hotKeyDisabled = defaults.bool(forKey: "hotKeyDisabled")
        #if !INKFLIT_NATIVE_TEST
        if !isolatedTest {
            status = NSStatusBar.system.statusItem(withLength: 24)
            if let button = status.button {
                button.image = makeStatusIcon()
                button.title = ""
            }
            let menu = NSMenu()
            menu.addItem(withTitle: L("app.open"), action: #selector(showWindow), keyEquivalent: "")
            menu.addItem(withTitle: L("palette.searchNotes"), action: #selector(showSearch), keyEquivalent: "")
            hotKeyItem = menu.addItem(withTitle: L("app.settingsMenu"), action: #selector(showSettings), keyEquivalent: ",")
            menu.addItem(withTitle: L("settings.openHelp"), action: #selector(showHelp), keyEquivalent: "")
            menu.addItem(.separator()); menu.addItem(withTitle: L("app.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            status.menu = menu
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
                guard let data else { return OSStatus(eventNotHandledErr) }
                Unmanaged<AppDelegate>.fromOpaque(data).takeUnretainedValue().toggleWindow()
                return noErr
            }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), nil)
            if hotKeyDisabled { updateHotKeyLabel() }
            else if handlerStatus != noErr || !registerHotKey(code: hotKeyCode, modifiers: hotKeyModifiers) { reportHotKeyFailure() }
        }
        #endif
        showWindow()
        #if !INKFLIT_NATIVE_TEST
        if !isolatedTest {
            updateController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
        #endif
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TEST_SETTINGS"] == "1" { showSettings() }
    }
    func configureStorage() {
        if let override = ProcessInfo.processInfo.environment["INKFLIT_DATA_PATH"] {
            storageURL = URL(fileURLWithPath: override)
            requireExistingStorage = usesNoteFiles && FileManager.default.fileExists(atPath: storageURL.path)
            return
        }
        let defaults = UserDefaults.standard
        let directory = defaults.string(forKey: "notesDirectory").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Inkflit", isDirectory: true)
        storageURL = NoteFiles.index(directory)
        requireExistingStorage = defaults.string(forKey: "notesDirectory") != nil || FileManager.default.fileExists(atPath: storageURL.path)
    }
    /// User snippets live in snippets.json next to the notes. A file that
    /// cannot be read throws, so Settings never saves over it with an empty list.
    func userSnippets() throws -> [UserSnippet] { try NoteFiles.readSnippets(storageURL.deletingLastPathComponent()) }
    func saveUserSnippets(_ snippets: [UserSnippet]) -> String? {
        do { try NoteFiles.writeSnippets(snippets, to: storageURL.deletingLastPathComponent()); syncUserSnippets(snippets); return nil }
        catch { return error.localizedDescription }
    }
    func syncUserSnippets(_ snippets: [UserSnippet]? = nil) {
        guard let list = snippets ?? (try? userSnippets()), let data = try? JSONEncoder().encode(list), let text = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.setUserSnippets?.(\(text))", completionHandler: nil)
    }
    func syncSnippetPreferences() {
        guard let json = javaScriptJSON(SnippetPreferences.disabled.sorted()) else { return }
        web.evaluateJavaScript("window.setSnippetPreferences?.(\(json))", completionHandler: nil)
        settingsController?.refreshSnippetPlaceholders()
    }
    func changeStorageDirectory(_ directory: URL, completion: @escaping (String?) -> Void) {
        let directory = directory.standardizedFileURL
        let destination = NoteFiles.index(directory)
        if destination == storageURL.standardizedFileURL { completion(nil); return }
        let original = storageURL
        requestFlush { [weak self] success, message in
            guard let self, self.storageURL == original else { completion(L("error.settingsUnavailable")); return }
            guard success else { completion(message ?? L("error.saveFailed")); return }
            self.copyStorageDirectory(directory, destination: destination, completion: completion)
        }
    }
    private func copyStorageDirectory(_ directory: URL, destination: URL, completion: @escaping (String?) -> Void) {
        let original = storageURL
        web.evaluateJavaScript("window.exportNotesJSON?.()") { [weak self] value, error in
            guard let self, self.storageURL == original else { completion(L("error.settingsUnavailable")); return }
            guard self.settingsController?.prepareSnippetsForMigration() != false else {
                completion(L("scripts.pendingSnippet")); return
            }
            guard !self.saves.hasPending, error == nil, let json = value as? String, let data = json.data(using: .utf8) else {
                completion(NoteStorageError.invalidSnapshot.localizedDescription); return
            }
            do {
                let snapshot = try NoteFiles.decode(data)
                let source = self.storageURL.deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: NoteFiles.index(source).path) {
                    try NoteFiles.copy(snapshot, from: source, to: directory)
                } else if self.requireExistingStorage {
                    throw NSError(domain: "Inkflit", code: 1, userInfo: [NSLocalizedDescriptionKey: L("error.notesFileUnavailableRetry")])
                } else {
                    try NoteFiles.create(snapshot, in: directory, migratingFrom: source)
                }
                self.lockNotesForFocusLoss()
                self.storageURL = destination; self.requireExistingStorage = true
                self.syncUserSnippets(); self.settingsController?.reloadSnippets()
                self.loadedSnapshot = snapshot
                if !self.isolatedTest { UserDefaults.standard.set(directory.path, forKey: "notesDirectory") }
                completion(nil)
            } catch { completion(error.localizedDescription) }
        }
    }
    func generateOnboarding(completion: @escaping (String?) -> Void) {
        let data: Data
        do { data = try JSONEncoder().encode(Onboarding.contents(language: Localization.current)) }
        catch { completion(error.localizedDescription); return }
        requestFlush { [weak self] success, message in
            guard let self else { completion(L("error.settingsUnavailable")); return }
            guard success else { completion(message ?? L("error.saveFailed")); return }
            do {
                if let expected = self.loadedSnapshot, try NoteFiles.read(self.storageURL.deletingLastPathComponent()) != expected {
                    completion(L("error.notesChangedOutside")); return
                }
            } catch { completion(L("error.readNotes") + error.localizedDescription); return }
            self.web.evaluateJavaScript("window.addOnboardingNotesBase64('\(data.base64EncodedString())')") { [weak self] value, error in
                guard let self else { completion(L("error.settingsUnavailable")); return }
                guard error == nil, (value as? NSNumber)?.intValue ?? 0 > 0 else {
                    completion(error?.localizedDescription ?? OnboardingError.unavailable.localizedDescription); return
                }
                self.requestFlush { success, message in completion(success ? nil : (message ?? L("error.saveFailed"))) }
            }
        }
    }
    func makeStatusIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let outline = NSBezierPath(roundedRect: NSRect(x: 3, y: 2.5, width: 12, height: 13), xRadius: 2, yRadius: 2)
            outline.lineWidth = 1.5; outline.stroke()
            let lines = NSBezierPath(); lines.lineWidth = 1.4; lines.lineCapStyle = .round
            lines.move(to: NSPoint(x: 6, y: 10.5)); lines.line(to: NSPoint(x: 12, y: 10.5))
            lines.move(to: NSPoint(x: 6, y: 7.5)); lines.line(to: NSPoint(x: 11, y: 7.5)); lines.stroke()
            return true
        }
        icon.isTemplate = true
        return icon
    }
    func registerHotKey(code: UInt32, modifiers: UInt32) -> Bool {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        NativeDesktop.fail("global hotkey registration requires L5")
        #else
        var candidate: EventHotKeyRef?
        hotKeyID &+= 1
        let result = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x514e4f54, id: hotKeyID), GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &candidate)
        guard result == noErr else { return false }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = candidate; hotKeyCode = code; hotKeyModifiers = modifiers
        updateHotKeyLabel(); return true
        #endif
    }
    private func shortcutKeys() -> [String] {
        var modifiers: [String] = []
        if hotKeyModifiers & UInt32(controlKey) != 0 { modifiers.append("⌃") }
        if hotKeyModifiers & UInt32(optionKey) != 0 { modifiers.append("⌥") }
        if hotKeyModifiers & UInt32(shiftKey) != 0 { modifiers.append("⇧") }
        if hotKeyModifiers & UInt32(cmdKey) != 0 { modifiers.append("⌘") }
        let keys: [UInt32: String] = [0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"-",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",35:"P",36:"Return",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",45:"N",46:"M",47:".",48:"Tab",49:"Space",50:"`",51:"Delete",53:"Esc",96:"F5",97:"F6",98:"F7",99:"F3",100:"F8",101:"F9",103:"F11",109:"F10",111:"F12",118:"F4",120:"F2",122:"F1",123:"←",124:"→",125:"↓",126:"↑"]
        return modifiers + [keys[hotKeyCode] ?? "Key \(hotKeyCode)"]
    }
    func shortcutLabel() -> String { shortcutKeys().joined() }
    func updateHotKeyLabel() {
        let keys = hotKeyDisabled ? [] : shortcutKeys()
        let label = hotKeyDisabled ? L("app.notSet") : keys.joined()
        status?.button?.toolTip = hotKeyDisabled ? L("app.globalShortcutNotSet") : L("settings.globalShortcut") + " " + label
        hotKeyItem?.title = L("app.settingsMenu")
        web?.callAsyncJavaScript("window.setShortcutLabel?.(label, keys)", arguments: ["label": label, "keys": keys],
                                 in: nil, in: .page, completionHandler: nil)
    }
    func reportHotKeyFailure() {
        status?.button?.toolTip = L("app.shortcutUnavailableInSettings")
        hotKeyItem?.title = L("app.settingsMenuShortcutUnavailable")
        if let json = javaScriptJSON([L("app.shortcutUnavailable")]) { web.evaluateJavaScript("window.setShortcutLabel?.(\(json)[0])", completionHandler: nil) }
    }
    func saveShortcut(code: UInt32, modifiers: UInt32) -> String? {
        if code == hotKeyCode && modifiers == hotKeyModifiers && hotKey != nil { return nil }
        guard registerHotKey(code: code, modifiers: modifiers) else { return L("app.shortcutUnavailableChooseAnother") }
        hotKeyDisabled = false
        let defaults = UserDefaults.standard
        defaults.set(Int(code), forKey: "hotKeyCode"); defaults.set(Int(modifiers), forKey: "hotKeyModifiers"); defaults.set(false, forKey: "hotKeyDisabled")
        updateHotKeyLabel(); return nil
    }
    func clearShortcut() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil; hotKeyDisabled = true
        UserDefaults.standard.set(true, forKey: "hotKeyDisabled")
        updateHotKeyLabel()
    }
    @objc func showHelp() {
        makeSettingsController()
        settingsController?.openHelpWindow()
    }
    @objc func showSettings() {
        makeSettingsController()
        guard let settingsController else { return }
        bringSettingsForward(settingsController)
    }
    var openSettings: SettingsController? {
        guard let settingsController, let settings = settingsController.window,
              settings.isVisible, !settings.isMiniaturized else { return nil }
        return settingsController
    }
    func bringSettingsForward(_ settingsController: SettingsController, followPointer: Bool = false) {
        guard let settingsWindow = settingsController.window else { return }
        if !window.isVisible { refreshNotesOnOpen() }
        prepareNoteWindow(followPointer: followPointer)
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        presentBackgroundNoteWindow()
        #else
        window.orderFrontRegardless()
        #endif
        if let screen = window.screen {
            let visible = screen.visibleFrame
            if !settingsWindow.isVisible || !settingsWindow.isOnActiveSpace
                || settingsWindow.screen?.frame != screen.frame || !visible.contains(settingsWindow.frame) {
                settingsWindow.setFrameOrigin(WindowPlacement.settingsOrigin(settingsWindow.frame, beside: window.frame, in: visible))
            }
        }
        if reopenLanguageSettings { settingsController.select(.general); reopenLanguageSettings = false }
        settingsController.show(previewing: window)
    }
    func withSettings(_ tab: SettingsController.Tab, _ action: (SettingsController) -> Void) {
        showSettings()
        guard let settingsController else { return }
        settingsController.select(tab)
        if tab == .snippets { settingsController.showSnippets() }
        action(settingsController)
    }
    func showRecovery(_ source: RecoverySource, currentID: String? = nil) {
        let root = storageURL.deletingLastPathComponent()
        let browser = RecoveryBrowser(root: root, source: source, noteID: currentID ?? currentRecoveryNoteID,
                                      currentOnly: source == .backups && currentID != nil, standalone: true) { [weak self] archive, data in
            self?.restoreArchivedNote(archive, data: data, fromSettings: false)
        }
        guard let panel = browser.window else { return }
        recoveryBrowser?.close()
        recoveryBrowser = browser
        browser.onClose = { [weak self, weak browser] in
            if self?.recoveryBrowser === browser { self?.recoveryBrowser = nil }
        }
        if let screen = window.screen {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2))
        } else { panel.center() }
        panel.level = window.level
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        NativeDesktop.present(panel)
        #else
        NSApp.activate(ignoringOtherApps: true)
        browser.showWindow(nil)
        panel.makeKeyAndOrderFront(nil)
        #endif
    }

    private var currentRecoveryNoteID: String? {
        saves.current?.selected
    }

    private func restoreArchivedNote(_ archive: URL, data: Data, fromSettings: Bool) {
        let root = storageURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let archive = archive.standardizedFileURL
        let archiveRoot = archive.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard archiveRoot.path == root.path else {
            showError(L("recovery.locationChanged"))
            return
        }
        do {
            let id = UUID().uuidString.lowercased()
            let body = String(decoding: data, as: UTF8.self)
            let content: String
            if body.hasPrefix(NoteCipher.prefix) {
                #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
                NativeDesktop.fail("unexpected unlock prompt")
                #else
                let alert = NSAlert()
                alert.messageText = L("protection.unlock")
                let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 245, height: 24))
                field.placeholderString = L("protection.password"); alert.accessoryView = field
                alert.addButton(withTitle: L("protection.unlock")); alert.addButton(withTitle: L("app.cancel"))
                alert.window.initialFirstResponder = field
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let (cipher, plain) = try NoteCipher.unlock(body, password: field.stringValue)
                field.stringValue = ""
                content = try cipher.sealNote(NoteAttachments.restore(plain, from: archive, noteID: id, in: root, protectedOwner: archive.deletingLastPathComponent().lastPathComponent))
                #endif
            } else {
                content = try NoteAttachments.restore(body, from: archive, noteID: id, in: root)
            }
            let encoded = Data(content.utf8).base64EncodedString()
            web.evaluateJavaScript("window.restoreNoteBase64('\(encoded)', '\(id)')") { [weak self] _, error in
                if let error { self?.showError(L("error.restoreFailed") + error.localizedDescription) }
                else {
                    if fromSettings { self?.settingsController?.window?.orderOut(nil) }
                    self?.showWindow()
                }
            }
        } catch {
            showError(L("error.restoreFailed") + error.localizedDescription)
        }
    }

    @objc func closeActiveWindow() {
        if NSApp.keyWindow === window { hideWindow() }
        else { NSApp.keyWindow?.performClose(nil) }
    }
    func menuShortcut(_ action: Selector) -> String {
        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        guard let item = items.first(where: { $0.action == action }), !item.keyEquivalent.isEmpty else { return "" }
        let flags = item.keyEquivalentModifierMask
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
    }
    func restoreDefaultShortcut() -> String? {
        saveShortcut(code: 49, modifiers: UInt32(controlKey | optionKey))
    }
    func loginItemStatus() -> SMAppService.Status {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        return testLoginStatus
        #else
        isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TEST_LOGIN_REAL"] != "1" ? testLoginStatus : SMAppService.mainApp.status
        #endif
    }
    func setLoginItem(_ enabled: Bool) -> String? {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        testLoginStatus = enabled ? .enabled : .notRegistered; return nil
        #else
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TEST_LOGIN_REAL"] != "1" { testLoginStatus = enabled ? .enabled : .notRegistered; return nil }
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; return nil }
        catch { return L("error.loginItem") + error.localizedDescription }
        #endif
    }
    func makeSettingsController() {
        if settingsController == nil {
            settingsController = SettingsController(
                getShortcut: { [weak self] in guard let self else { return "" }; return self.hotKeyDisabled ? "" : self.shortcutLabel() },
                saveShortcut: { [weak self] code, modifiers in guard let self else { return L("error.settingsUnavailable") }; return self.saveShortcut(code: code, modifiers: modifiers) },
                clearShortcut: { [weak self] in self?.clearShortcut() },
                resetShortcut: { [weak self] in guard let self else { return L("error.settingsUnavailable") }; return self.restoreDefaultShortcut() },
                getStorage: { [weak self] in self?.storageURL.path ?? "" },
                changeStorage: { [weak self] url, completion in guard let self else { completion(L("error.settingsUnavailable")); return }; self.changeStorageDirectory(url, completion: completion) },
                getVimEnabled: { [weak self] in self?.vimEnabled() ?? true },
                setVimEnabled: { [weak self] value in self?.updateVimEnabled(value) },
                getVimDoubleEscape: { [weak self] in self?.vimDoubleEscape() ?? true },
                setVimDoubleEscape: { [weak self] value in self?.updateVimDoubleEscape(value) },
                getVimClipboardSync: { [weak self] in self?.vimClipboardSync() ?? false },
                setVimClipboardSync: { [weak self] value in self?.updateVimClipboardSync(value) },
                getIndentation: { [weak self] in self?.codeIndentation() ?? "spaces2" },
                setIndentation: { [weak self] value in self?.updateCodeIndentation(value) },
                getCodeLineNumbers: { [weak self] in self?.codeLineNumbers() ?? CodeLineNumberPreferences() },
                setCodeLineNumbers: { [weak self] value in self?.updateCodeLineNumbers(value) },
                setColorTheme: { [weak self] id in self?.selectEditorTheme(id) },
                getTypography: { [weak self] in self?.editorTypography() ?? EditorTypography() },
                setTypography: { [weak self] value in self?.updateEditorTypography(value) },
                resetWindowSize: { [weak self] in self?.resetWindowSize() },
                loginStatus: { [weak self] in self?.loginItemStatus() ?? .notFound },
                setLogin: { [weak self] enabled in
                    guard let self else { return L("error.settingsUnavailable") }
                    return self.setLoginItem(enabled)
                }, updater: updateController?.updater)
            settingsController?.scriptLibrary = scripts
            settingsController?.loadSnippets = { [weak self] in
                guard let self else { throw NoteStorageError.invalidSnapshot }
                return try self.userSnippets()
            }
            // nil means saved; only a missing app is reported as an error here.
            settingsController?.saveSnippets = { [weak self] snippets in
                guard let self else { return L("error.settingsUnavailable") }
                return self.saveUserSnippets(snippets)
            }
            settingsController?.loadPlaceholders = { [weak self] completion in
                self?.web.evaluateJavaScript("window.snippetPlaceholders?.()") { value, _ in completion(value as? [[String: Any]] ?? []) }
            }
            settingsController?.loadSnippetControls = { [weak self] completion in
                guard let self else { completion([]); return }
                self.web.evaluateJavaScript("JSON.stringify(window.snippetControls?.())") { value, _ in
                    let controls = (value as? String).flatMap { try? JSONDecoder().decode([SnippetControl].self, from: Data($0.utf8)) }
                    completion(controls ?? [])
                }
            }
            settingsController?.snippetPreferencesChanged = { [weak self] in self?.syncSnippetPreferences() }
            settingsController?.currentNoteID = { [weak self] in self?.currentRecoveryNoteID }
            settingsController?.restoreNote = { [weak self] archive, data in
                self?.restoreArchivedNote(archive, data: data, fromSettings: true)
            }
            settingsController?.generateOnboarding = { [weak self] completion in
                guard let self else { completion(L("error.settingsUnavailable")); return }
                self.generateOnboarding { [weak self] error in
                    if error == nil { self?.settingsController?.window?.orderOut(nil); self?.showWindow() }
                    completion(error)
                }
            }
            settingsController?.rebuildIndex = { [weak self] finish in
                guard let self, !self.rebuildRequested, !self.saves.reloading else {
                    finish(L("error.settingsUnavailable")); return
                }
                self.rebuildRequested = true
                self.web.evaluateJavaScript("window.rebuildNoteIndex()") { result, error in
                    self.rebuildRequested = false
                    finish(error == nil && result as? Bool == true ? nil : L("error.restoreFailed") + (result as? String ?? error?.localizedDescription ?? L("error.storageUnchanged")))
                }
            }
            settingsController?.languageChanged = { [weak self] in
                guard let self else { return }
                self.syncLanguage()
                self.reopenLanguageSettings = true
                self.settingsController?.window?.close(); self.settingsController = nil
                DispatchQueue.main.async { [weak self] in self?.showSettings() }
            }
        }
    }
    @objc func showWindow() {
        showNoteWindow()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }
    private func refreshNotesOnOpen() {
        guard usesNoteFiles, loadedSnapshot != nil, !terminationPending,
              !refreshRequested, !rebuildRequested, !saves.reloading, attachmentPicker == nil else { return }
        refreshRequested = true
        web.evaluateJavaScript("window.refreshNotes?.()") { [weak self] _, _ in self?.refreshRequested = false }
    }
    #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
    private func presentBackgroundNoteWindow() {
        let wasVisible = window.isVisible
        NativeDesktop.present(window)
        // A non-key panel never receives windowDidBecomeKey. Drain pending
        // script notices once on opening, after the visibility check succeeds.
        if !wasVisible, ProcessInfo.processInfo.environment["INKFLIT_TEXT_SCRIPTS_TEST"] == "1" {
            scriptNotifications.opened()
        }
    }
    #endif
    private func showNoteWindow(followPointer: Bool = false) {
        prepareNoteWindow(followPointer: followPointer)
        refreshNotesOnOpen()
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        presentBackgroundNoteWindow()
        #else
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        #endif
        web.evaluateJavaScript("window.focusEditor?.()", completionHandler: nil)
    }
    private func prepareNoteWindow(followPointer: Bool = false) {
        hideGeneration += 1; hidePending = false
        #if !INKFLIT_NATIVE_TEST || INKFLIT_INTERACTIVE
        let pointer = NSEvent.mouseLocation
        if let target = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
           !window.isVisible || !window.isOnActiveSpace || (followPointer && window.screen?.frame != target.frame) {
            let source = window.screen?.visibleFrame ?? target.visibleFrame
            let savedSize = savedWindowSize()
            let anchor = savedWindowAnchor(source: source, size: savedSize ?? window.frame.size) ?? WindowPlacement.anchor(window.frame, in: source)
            let size = savedSize ?? WindowPlacement.defaultSize(in: target.visibleFrame.size)
            let frame = WindowPlacement.frame(size: size, anchor: anchor, in: target.visibleFrame)
            if frame != window.frame { relocatingWindow = true; window.setFrame(frame, display: false); relocatingWindow = false }
        }
        #endif
    }
    @objc func showSearch() { showWindow(); web.evaluateJavaScript("window.openNoteSearch?.()", completionHandler: nil) }
    func toggleWindow() {
        if let imagePreview { imagePreview.dismiss() }
        else if let settings = openSettings { bringSettingsForward(settings, followPointer: true) }
        else if canHideAutomatically && !hidePending && window.isVisible && window.isKeyWindow { hideWindow(automatically: true) }
        else { showNoteWindow(followPointer: true) }
    }
    func inputSourceID(_ source: TISInputSource) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
    func updateInputSource() {
        #if !INKFLIT_NATIVE_TEST
        guard window.isKeyWindow, !insertMode || completionNeedsASCII else { restoreInputSource(); return }
        guard savedInputSource == nil else { return }
        let previous = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let ascii = TISCopyCurrentASCIICapableKeyboardInputSource().takeRetainedValue()
        guard let previousID = inputSourceID(previous), let asciiID = inputSourceID(ascii), previousID != asciiID else { return }
        if TISSelectInputSource(ascii) == noErr { savedInputSource = previous; forcedInputSourceID = asciiID }
        #endif
    }
    func restoreInputSource() {
        #if !INKFLIT_NATIVE_TEST
        guard let previous = savedInputSource else { return }
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        if inputSourceID(current) == forcedInputSourceID { _ = TISSelectInputSource(previous) }
        savedInputSource = nil; forcedInputSourceID = nil
        #endif
    }
    func applicationDidResignActive(_ notification: Notification) {
        imagePreview?.orderOut(nil); imagePreview = nil
        if window?.isVisible == true { lockNotesForFocusLoss() }
        if !isolatedTest && window?.isVisible == true { hideWindow(automatically: true) }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        updateInputSource()
        refreshNotesOnOpen()
        scriptNotifications.opened()
        web.evaluateJavaScript("window.restoreLockedNoteFocus?.()", completionHandler: nil)
    }
    func windowDidResignKey(_ notification: Notification) {
        completionNeedsASCII = false
        restoreInputSource()
        // File import and export sheets belong to the note window. App deactivation
        // still revokes its keys while a sheet is open.
        if attachmentPicker == nil { lockNotesForFocusLoss() }
    }
    @objc private func checkAttachmentSheetFocus(_ notification: Notification) {
        guard let sheet = attachmentPicker, let key = notification.object as? NSWindow,
              key !== window, key !== sheet, key.sheetParent !== sheet else { return }
        lockNotesForFocusLoss()
    }
    private func lockNotesForFocusLoss() {
        scriptJobs.locked()
        inactiveNoteKeys.removeAll()
        guard !lockingNotes else { return }
        lockingNotes = true
        // The active key can seal a final edit until WebKit discards the draft.
        // Reading protected content stays disabled throughout this handoff.
        web.evaluateJavaScript("window.lockNotesForBlur?.()") { [weak self] _, _ in
            self?.noteSession = nil
            self?.lockingNotes = false
        }
    }
    private func savedWindowAnchor(source: NSRect, size: NSSize) -> WindowPlacement.Anchor? {
        guard let value = UserDefaults.standard.dictionary(forKey: "windowAnchor") else { return nil }
        let version = value["version"] as? Int ?? 1
        if version >= 3 {
            guard let left=value["left"] as? Double, let right=value["right"] as? Double,
                  let bottom=value["bottom"] as? Double, let top=value["top"] as? Double,
                  [left,right,bottom,top].allSatisfy({ $0.isFinite && (0...1).contains($0) }),
                  abs(left+right-1)<0.001, abs(bottom+top-1)<0.001 else { return nil }
            return WindowPlacement.Anchor(left:left,right:right,bottom:bottom,top:top)
        }
        guard let fromRight=value["right"] as? Bool, let fromTop=value["top"] as? Bool,
              let horizontal=value["horizontal"] as? Double, let vertical=value["vertical"] as? Double,
              horizontal.isFinite, vertical.isFinite, horizontal >= 0, vertical >= 0 else { return nil }
        let xSpace=max(0,source.width-size.width), ySpace=max(0,source.height-size.height)
        let xDistance=version == 1 ? horizontal : horizontal*source.width
        let yDistance=version == 1 ? vertical : vertical*source.height
        let xRatio=xSpace > 0 ? min(1,xDistance/xSpace) : 0.5
        let yRatio=ySpace > 0 ? min(1,yDistance/ySpace) : 0.5
        let anchor=WindowPlacement.Anchor(left:fromRight ? 1-xRatio : xRatio, right:fromRight ? xRatio : 1-xRatio,
                                          bottom:fromTop ? 1-yRatio : yRatio, top:fromTop ? yRatio : 1-yRatio)
        persistWindowAnchor(anchor)
        return anchor
    }
    private func persistWindowAnchor(_ anchor: WindowPlacement.Anchor) {
        UserDefaults.standard.set(["version": 3, "left": anchor.left, "right": anchor.right, "bottom": anchor.bottom, "top": anchor.top], forKey: "windowAnchor")
    }
    private func rememberWindowAnchor() {
        guard !relocatingWindow, window.isVisible, let screen = window.screen else { return }
        let anchor = WindowPlacement.anchor(window.frame, in: screen.visibleFrame)
        persistWindowAnchor(anchor)
    }
    /// The size the user last gave the window, kept across launches. Each
    /// screen gets this size, or as much of it as fits.
    private func savedWindowSize() -> NSSize? {
        guard let value = UserDefaults.standard.dictionary(forKey: "windowSize"),
              let width = value["width"] as? Double, let height = value["height"] as? Double,
              width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return NSSize(width: max(window.minSize.width, width), height: max(window.minSize.height, height))
    }
    private func rememberWindowSize() {
        guard !relocatingWindow, window.isVisible else { return }
        UserDefaults.standard.set(["width": Double(window.frame.width), "height": Double(window.frame.height)], forKey: "windowSize")
    }
    func resetWindowSize() {
        UserDefaults.standard.removeObject(forKey: "windowSize")
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let anchor = savedWindowAnchor(source: visible, size: window.frame.size) ?? WindowPlacement.anchor(window.frame, in: visible)
        let size = WindowPlacement.defaultSize(in: visible.size)
        relocatingWindow = true
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false)
        NativeDesktop.present(window)
        #else
        window.setFrame(WindowPlacement.frame(size: size, anchor: anchor, in: visible), display: true)
        #endif
        relocatingWindow = false
    }
    func windowDidMove(_ notification: Notification) { rememberWindowAnchor() }
    func windowDidResize(_ notification: Notification) { rememberWindowAnchor(); rememberWindowSize() }
    func applicationWillTerminate(_ notification: Notification) {
        scriptJobs.cancelAll()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        automation.stop()
        restoreInputSource()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationPending { return .terminateLater }
        terminationPending = true
        scriptJobs.cancelAll()
        func finish(_ success: Bool) {
            if !success { showWindow() }
            terminationPending = false
            sender.reply(toApplicationShouldTerminate: success)
        }
        requestFlush { [self] success, _ in
            guard !success, saves.hasConflict else { finish(success); return }
            web.evaluateJavaScript("window.refreshNotes(true)") { value, error in
                finish(error == nil && value as? Bool == true)
            }
        }
        return .terminateLater
    }
    private var canHideAutomatically: Bool {
        windowPinMode == .off && openSettings == nil
    }
    func hideWindow(automatically: Bool = false) {
        guard attachmentPicker == nil else { return }
        guard !automatically || canHideAutomatically else { return }
        hideGeneration += 1; hidePending = true; let request = hideGeneration
        requestFlush { [weak self] success, _ in
            guard let self, self.hideGeneration == request else { return }
            // Hiding keeps the WebView, pending save and backoff alive.
            self.web.evaluateJavaScript("window.prepareToHide?.()") { [weak self] _, error in
                guard let self, self.hideGeneration == request else { return }
                if let error, success { self.showError(L("error.saveFailedDetail") + error.localizedDescription) }
                self.hidePending = false
                guard !automatically || self.canHideAutomatically else { return }
                self.restoreInputSource(); self.window.orderOut(nil)
            }
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { hideWindow(); return false }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        scriptJobs.locked()
        noteSession = nil
        inactiveNoteKeys.removeAll()
        syncEditorPreferences()
        do {
            let directory = storageURL.deletingLastPathComponent()
            if usesNoteFiles && FileManager.default.fileExists(atPath: NoteFiles.index(directory).path) {
                let snapshot = try NoteFiles.read(directory); loadedSnapshot = snapshot
                let data = try JSONEncoder().encode(snapshot); let base64 = data.base64EncodedString()
                web.evaluateJavaScript("window.loadNotesBase64('\(base64)')", completionHandler: nil)
            } else if !usesNoteFiles && FileManager.default.fileExists(atPath: storageURL.path) {
                let data = try Data(contentsOf: storageURL); let base64 = data.base64EncodedString()
                web.evaluateJavaScript("window.loadNotesBase64('\(base64)')", completionHandler: nil)
            } else if requireExistingStorage {
                showError(L("error.notesFileUnavailableRestart"))
            } else if usesNoteFiles && (!isolatedTest || ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_TEST"] == "1") {
                var languages = Locale.preferredLanguages
                #if INKFLIT_NATIVE_TEST
                if let testLanguage = ProcessInfo.processInfo.environment["INKFLIT_TEST_SYSTEM_LANGUAGE"] { languages = [testLanguage] }
                #endif
                let snapshot = try Onboarding.snapshot(language: Localization.resolve(languages))
                try NoteFiles.create(snapshot, in: directory)
                loadedSnapshot = snapshot; requireExistingStorage = true
                if !isolatedTest { UserDefaults.standard.set(directory.path, forKey: "notesDirectory") }
                let data = try JSONEncoder().encode(snapshot)
                web.evaluateJavaScript("window.loadNotesBase64('\(data.base64EncodedString())')", completionHandler: nil)
            } else { web.evaluateJavaScript("window.loadNotesBase64(null)", completionHandler: nil) }
            if !isolatedTest { if hotKey != nil || hotKeyDisabled { updateHotKeyLabel() } else { reportHotKeyFailure() } }
        } catch { showError(L("error.readNotes") + error.localizedDescription) }
        web.evaluateJavaScript("window.exportNotesJSON?.()") { [weak self] value, error in
            guard let self else { return }
            guard error == nil, value is String else { return }
            if let recovery = UserDefaults.standard.url(forKey: SaveCoordinator.quitRecoveryKey) {
                self.showError(L("error.quitConflictBackup") + "\n" + recovery.path)
                UserDefaults.standard.removeObject(forKey: SaveCoordinator.quitRecoveryKey)
            }
            self.automation.start()
            self.scriptNotifications.editorReady()
        }
        #if INKFLIT_NATIVE_TEST
        startNativeTest()
        #endif
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        if action.navigationType == .linkActivated { NativeDesktop.fail("external navigation") }
        decisionHandler(.allow)
        #else
        if action.navigationType == .linkActivated { if let url = action.request.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }; decisionHandler(.cancel); return }; decisionHandler(.allow)
        #endif
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "inkflit" {
            automation.open(url)
        }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        NativeDesktop.fail("unexpected confirmation")
        #else
        let alert = NSAlert(); alert.messageText = message; alert.addButton(withTitle: L("app.delete")); alert.addButton(withTitle: L("app.cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
        #endif
    }
    func setEditorMode(_ mode: String) {
        insertMode = mode == "insert" || mode == "replace"
        updateInputSource()
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        if prompt == "inkflit-script-result" {
            guard webView === web, frame.isMainFrame, frame.request.url?.standardizedFileURL == notePageURL.standardizedFileURL,
                  let data = defaultText?.data(using: .utf8) else { completionHandler(nil); return }
            scriptJobs.finish(data, reply: completionHandler)
            return
        }
        // Keep WebKit paused across the snapshot swap. A new keystroke or
        // automation request must not slip between exporting and reloading.
        if prompt == "inkflit-refresh-notes" || prompt == "inkflit-quit-conflict" {
            let quitting = prompt == "inkflit-quit-conflict"
            guard webView === web, frame.isMainFrame, frame.request.url?.standardizedFileURL == notePageURL.standardizedFileURL,
                  let revision = Int(defaultText ?? ""), quitting ? terminationPending : refreshRequested && !terminationPending else {
                completionHandler(nil); return
            }
            saves.refresh(revision: revision, quitting: quitting) { result in
                do {
                    guard let snapshot = try result.get(), !quitting else { completionHandler(""); return }
                    completionHandler(try JSONEncoder().encode(snapshot).base64EncodedString())
                } catch NoteStorageError.outsideChange { completionHandler("error:" + L("error.notesChangedOutside")) }
                catch { completionHandler("error:" + L(quitting ? "error.saveFailedDetail" : "error.readNotes") + error.localizedDescription) }
            }
            return
        }
        if prompt == "inkflit-rebuild-index" {
            guard rebuildRequested, webView === web, frame.isMainFrame,
                  frame.request.url?.standardizedFileURL == notePageURL.standardizedFileURL,
                  let data = defaultText?.data(using: .utf8),
                  let payload = try? JSONDecoder().decode(SaveCoordinator.Save.self, from: data) else {
                completionHandler(nil); return
            }
            rebuildRequested = false
            saves.rebuild(payload) { result in
                do {
                    let data = try JSONEncoder().encode(result.get())
                    completionHandler(data.base64EncodedString())
                } catch { completionHandler("error:" + error.localizedDescription) }
            }
            return
        }
        if prompt == "inkflit-note-protection" {
            guard webView === web, frame.isMainFrame, frame.request.url?.standardizedFileURL == notePageURL.standardizedFileURL,
                  let data = defaultText?.data(using: .utf8),
                  let request = try? JSONDecoder().decode([String:String].self, from: data) else { completionHandler(nil); return }
            // Tag successful replies because decrypted text can contain any string.
            do { completionHandler("ok:" + (try protectedNoteRequest(request))) }
            catch is NotePasswordRejected { completionHandler("password-rejected") }
            catch { completionHandler(nil) }
            return
        }
        if prompt == "inkflit-vim-clipboard-read" || prompt == "inkflit-vim-clipboard-write" {
            guard webView === web, frame.isMainFrame, frame.request.url?.standardizedFileURL == notePageURL.standardizedFileURL else {
                completionHandler(nil); return
            }
            #if INKFLIT_NATIVE_TEST
            let pasteboard = testVimPasteboard ?? privatePasteboard
            #else
            let pasteboard = NSPasteboard.general
            #endif
            if prompt == "inkflit-vim-clipboard-read" {
                completionHandler(VimClipboard.read(from: pasteboard))
            } else if let defaultText, VimClipboard.write(defaultText, to: pasteboard) {
                completionHandler("")
            } else {
                completionHandler(nil)
            }
            return
        }
        if prompt == "inkflit-input-mode", let mode = defaultText { setEditorMode(mode); completionHandler(""); return }
        if prompt == "inkflit-completion-input", let state = defaultText, state == "open" || state == "closed" {
            completionNeedsASCII = state == "open" && window.isKeyWindow
            updateInputSource()
            completionHandler("")
            return
        }
        completionHandler(nil)
    }
    private func protectedNoteRequest(_ request: [String:String]) throws -> String {
        guard let action = request["action"] else { throw NoteStorageError.invalidSnapshot }
        if action == "lock-all" {
            scriptJobs.locked()
            inactiveNoteKeys.removeAll()
            noteSession = nil
            return ""
        }
        guard let id = request["id"] else { throw NoteStorageError.invalidSnapshot }
        if action == "lock" || action == "leave" {
            inactiveNoteKeys.removeValue(forKey: id)
            if let session = noteSession, session.id == id {
                if action == "leave" && !lockingNotes && hasProtectionFocus {
                    inactiveNoteKeys[id] = session.cipher
                }
                noteSession = nil
                if !lockingNotes { imagePreview?.orderOut(nil); imagePreview = nil }
            }
            if inactiveNoteKeys[id] == nil { scriptJobs.locked(id) }
            return ""
        }
        if action == "seal" {
            guard let session = noteSession, session.id == id, let text = request["content"] else { throw NoteStorageError.invalidSnapshot }
            return try session.cipher.sealNote(text)
        }
        guard !lockingNotes, hasProtectionFocus else { throw NoteStorageError.invalidSnapshot }
        if action == "resume" {
            guard let cipher = inactiveNoteKeys.removeValue(forKey: id), let content = request["content"] else {
                throw NoteStorageError.invalidSnapshot
            }
            let text = try cipher.openNote(content)
            noteSession = (id, cipher)
            return text
        }
        guard let password = request["password"], let content = request["content"] else { throw NoteStorageError.invalidSnapshot }
        if action == "unlock" {
            let (cipher, text) = try NoteCipher.unlock(content, password: password)
            noteSession = (id, cipher)
            return text
        }
        guard usesNoteFiles, action == "encrypt" || action == "decrypt", !saves.hasPending else { throw NoteStorageError.invalidSnapshot }
        let root = storageURL.deletingLastPathComponent()
        var snapshot = try NoteFiles.read(root)
        guard snapshot == loadedSnapshot, snapshot.selected == id,
              let i = snapshot.notes.firstIndex(where: { $0.id == id }), snapshot.notes[i].content == content else { throw NoteStorageError.invalidSnapshot }
        let encrypting = action == "encrypt"
        let cipher = try encrypting ? NoteCipher(password: password) : NoteCipher.unlock(content, password: password).0
        let converted = try NoteProtection.convert(snapshot.notes[i], in: root, cipher: cipher, encrypting: encrypting)
        scriptJobs.locked(id)
        snapshot.notes[i].content = converted
        loadedSnapshot = snapshot
        noteSession = nil
        inactiveNoteKeys.removeValue(forKey: id)
        imagePreview?.orderOut(nil); imagePreview = nil
        NotificationCenter.default.post(name: RecoveryBrowser.protectionChanged, object: root)
        return converted
    }

    private func reportSaveResult(_ ok: Bool, error: String?, revision: Int) {
        guard let json = javaScriptJSON([ok, error as Any? ?? NSNull(), revision]) else { return }
        web.evaluateJavaScript("window.saveResult(...\(json))", completionHandler: nil)
    }
    func requestFlush(_ completion: @escaping (Bool, String?) -> Void) {
        web.evaluateJavaScript("window.snapshotForFlush?.()") { [weak self] value, error in
            guard let self else { completion(false, L("error.settingsUnavailable")); return }
            if let error {
                let message = L("error.saveFailedDetail") + error.localizedDescription
                self.showError(message); completion(false, message); return
            }
            guard let snapshot = value as? [String: Any] else {
                if value == nil || value is NSNull { self.saves.submit(nil, completion: completion) }
                else { completion(false, L("error.storageUnchanged")) }
                return
            }
            guard let json = snapshot["json"] as? String, let revision = (snapshot["revision"] as? NSNumber)?.intValue,
                  revision >= 0 else { completion(false, L("error.storageUnchanged")); return }
            self.saves.submit(.init(revision: revision, json: json), completion: completion)
        }
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.webView === web, message.frameInfo.isMainFrame, message.frameInfo.request.url?.standardizedFileURL == notePageURL.standardizedFileURL,
              let body = message.body as? [String: Any], let action = body["action"] as? String else {
            replyHandler(nil, L("attachment.importFailed")); return
        }
        if message.name == "inkflitTextScripts" {
            scriptJobs.receive(body, reply: replyHandler)
            return
        }
        let root = storageURL.deletingLastPathComponent()
        switch action {
        case "import-image":
            guard let noteID = body["noteID"] as? String, attachmentStorageIsAvailable(for: noteID),
                  let data = body["data"] as? String, let name = body["name"] as? String,
                  let attachment = try? NoteAttachments.importImage(data, named: name, noteID: noteID, in: root, cipher: attachmentCipher(noteID)) else {
                replyHandler(nil, L("attachment.importFailed")); return
            }
            replyHandler(attachment.message, nil)
        case "choose":
            guard let noteID = body["noteID"] as? String, attachmentStorageIsAvailable(for: noteID) else {
                replyHandler(nil, L("attachment.importFailed")); return
            }
            chooseAttachments(noteID: noteID, in: root, replyHandler)
        case "thumbnail":
            guard let path = body["path"] as? String else {
                replyHandler(nil, L("attachment.openFailed")); return
            }
            do {
                let url = try NoteAttachments.file(path, in: root)
                let data = try decryptedAttachment(url, path: path), owner = noteSession?.id
                DispatchQueue.global(qos: .userInitiated).async {
                    let preview = NoteAttachments.hoverThumbnail(url, decrypted: data)
                    DispatchQueue.main.async {
                        guard data == nil || (!self.lockingNotes && self.noteSession?.id == owner) else { replyHandler(nil, L("attachment.openFailed")); return }
                        replyHandler(preview, preview == nil ? L("attachment.openFailed") : nil)
                    }
                }
            } catch { replyHandler(nil, L("attachment.openFailed")) }
        case "open":
            guard let path = body["path"] as? String, let image = body["image"] as? Bool,
                  let url = try? NoteAttachments.file(path, in: root) else {
                replyHandler(nil, L("attachment.openFailed")); return
            }
            let decrypted: Data?
            do { decrypted = try decryptedAttachment(url, path: path) }
            catch { replyHandler(nil, L("attachment.openFailed")); return }
            if image {
                guard let screen = window.screen ?? NSScreen.main,
                      let preview = NoteAttachments.preview(url, decrypted: decrypted) else {
                    replyHandler(nil, L("attachment.openFailed")); return
                }
                showImagePreview(preview, name: body["name"] as? String ?? url.lastPathComponent, screen: screen)
            } else {
                #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
                NativeDesktop.fail("external file viewer or export")
                #else
                if decrypted != nil {
                    guard attachmentPicker == nil else { replyHandler(nil, L("attachment.openFailed")); return }
                    let panel = NSSavePanel()
                    attachmentPicker = panel
                    panel.title = L("protection.exportAttachment")
                    panel.nameFieldStringValue = (body["name"] as? String).map { ($0 as NSString).lastPathComponent } ?? url.lastPathComponent
                    panel.beginSheetModal(for: window) { result in
                        self.attachmentPicker = nil
                        guard result == .OK, let target = panel.url else { replyHandler(true, nil); return }
                        do {
                            guard let data = try self.decryptedAttachment(url, path: path) else { throw NoteStorageError.invalidSnapshot }
                            try data.write(to: target, options: .atomic)
                            replyHandler(true, nil)
                        } catch { replyHandler(nil, L("attachment.openFailed")) }
                    }
                    return
                }
                NSWorkspace.shared.activateFileViewerSelecting([url])
                #endif
            }
            replyHandler(true, nil)
        default:
            replyHandler(nil, L("attachment.importFailed"))
        }
    }
    private func attachmentCipher(_ id: String) throws -> NoteCipher? {
        let snapshot = saves.current
        if let session = noteSession, session.id == id {
            guard !lockingNotes else { throw NoteStorageError.invalidSnapshot }
            return session.cipher
        }
        if snapshot?.notes.first(where: { $0.id == id })?.content.hasPrefix(NoteCipher.prefix) == true { throw NoteStorageError.invalidSnapshot }
        return nil
    }

    private func decryptedAttachment(_ url: URL, path: String) throws -> Data? {
        guard try NoteAttachments.isEncrypted(url) else { return nil }
        guard !lockingNotes, let session = noteSession, path.hasPrefix(NoteFiles.noteKey(session.id) + "/") else { throw NoteStorageError.invalidSnapshot }
        return try session.cipher.openAttachment(Data(contentsOf: url, options: .mappedIfSafe))
    }

    private func attachmentStorageIsAvailable(for noteID: String) -> Bool {
        guard !noteID.isEmpty, !requireExistingStorage || FileManager.default.fileExists(atPath: storageURL.path) else { return false }
        return saves.current?.notes.contains { $0.id == noteID } ?? true
    }
    private func chooseAttachments(noteID: String, in root: URL, _ reply: @escaping (Any?, String?) -> Void) {
        guard attachmentPicker == nil else { reply(["items": [], "failed": false], nil); return }
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        guard ProcessInfo.processInfo.environment["INKFLIT_ATTACHMENT_TEST"] == "1" else {
            NativeDesktop.fail("unexpected picker")
        }
        testPickerCancellations += 1
        reply(["items": [], "failed": false], nil)
        #else
        let panel = NSOpenPanel()
        panel.title = L("attachment.choose")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = true
        attachmentPicker = panel
        panel.beginSheetModal(for: window) { [self] result in
            attachmentPicker = nil
            var items: [[String: Any]] = []
            var failed = false
            if result == .OK {
                guard storageURL.deletingLastPathComponent() == root, attachmentStorageIsAvailable(for: noteID) else {
                    reply(nil, L("attachment.importFailed")); return
                }
                for url in panel.urls {
                    if let attachment = try? NoteAttachments.importFile(url, noteID: noteID, in: root, cipher: attachmentCipher(noteID)) { items.append(attachment.message) }
                    else { failed = true }
                }
            }
            reply(["items": items, "failed": failed], nil)
        }
        #endif
    }
    private func showImagePreview(_ image: NSImage, name: String, screen: NSScreen) {
        imagePreview?.orderOut(nil)
        let panel = ImagePreviewPanel(image: image, name: name, screen: screen)
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        imagePreview = panel
        panel.didDismiss = { [weak self] in self?.imagePreview = nil }
        NativeDesktop.present(panel)
        #else
        panel.didDismiss = { [weak self] in
            guard let self else { return }
            self.imagePreview = nil
            if NSApp.isActive && self.window.isVisible {
                self.window.makeKeyAndOrderFront(nil)
                self.web.evaluateJavaScript("window.focusEditor?.()", completionHandler: nil)
            }
        }
        imagePreview = panel
        panel.makeKeyAndOrderFront(nil)
        #endif
    }
    func javaScriptJSON(_ value: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func showError(_ message: String) {
        if let text = javaScriptJSON([message]) { web.evaluateJavaScript("window.saveResult(false, \(text)[0])", completionHandler: nil) }
    }
}

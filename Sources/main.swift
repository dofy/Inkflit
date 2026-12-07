import Cocoa
import WebKit
import Carbon
import ServiceManagement
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate {
    var window: NotePanel!
    var web: WKWebView!
    var backdrop: NSVisualEffectView!
    var toolbarDrag: ToolbarDragView!
    var status: NSStatusItem!
    var hotKey: EventHotKeyRef?
    var hotKeyID: UInt32 = 0
    var hotKeyItem: NSMenuItem!
    var settingsController: SettingsController?
    private var recoveryBrowser: RecoveryBrowser?
    private var updateController: SPUStandardUpdaterController?
    private var imagePreview: ImagePreviewPanel?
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
    var storageURL: URL!
    private var noteSession: (id: String, cipher: NoteCipher)?
    private var inactiveNoteKeys: [String: NoteCipher] = [:]
    private var lockingNotes = false
    var loadedSnapshot: NoteSnapshot?
    private struct PendingSave { let data: Data; let revision: Int }
    private var pendingSave: PendingSave?
    private var saveWork: DispatchWorkItem?
    /// A failed save is tried again after this delay, doubling up to a minute.
    private var saveRetryDelay: TimeInterval = 5
    private var firstPendingAt: TimeInterval?
    private var lastSavedRevision = 0
    private var hideGeneration = 0
    private var hidePending = false
    private var terminationPending = false
    private var relocatingWindow = false
    private var automationServer: AutomationServer?
    private var automationReady = false
    private var automationBusy = false
    private var automationQueue: [([String: Any], ([String: Any]) -> Void)] = []
    private var pendingURLs: [URL] = []
    private let saveDelay: TimeInterval = 0.5
    private let maximumSaveDelay: TimeInterval = 2
    private let notePageURL = Bundle.main.resourceURL!.appendingPathComponent("web/index.html")
    #if INKFLIT_NATIVE_TEST
    var testSuccessfulSaves = 0
    var testSaveRetryScheduled: Bool { saveWork != nil && pendingSave != nil }
    var testSaveTimes: [TimeInterval] = []
    var testAutomationCallbacks: [URL] = []
    var testOpenedNoteURLs: [URL] = []
    var testCodePasteboard: NSPasteboard?
    var testVimPasteboard: NSPasteboard?
    var testRecoveryBrowser: RecoveryBrowser? { recoveryBrowser }
    #endif
    var requireExistingStorage = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NoteFiles.onRecoveryConflict = { [weak self] backup in
            DispatchQueue.main.async { self?.showError(L("error.saveRecoveryConflict") + "\n" + backup.path) }
        }
        NSApp.setActivationPolicy(.accessory)
        #if INKFLIT_NATIVE_TEST
        if isolatedTest, let value = ProcessInfo.processInfo.environment["INKFLIT_NATIVE_INDENT"] {
            UserDefaults.standard.set(value, forKey: "codeIndentation")
        }
        if isolatedTest, let value = ProcessInfo.processInfo.environment["INKFLIT_TEST_UI_LANGUAGE"] {
            UserDefaults.standard.set(value, forKey: "language")
        }
        #endif
        applyAppColorScheme(windowAppearance().colorScheme)
        configureStorage()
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
        config.userContentController.add(self, name: "inkflit")
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "inkflitAttachment")
        web = DragWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self; web.uiDelegate = self
        web.underPageBackgroundColor = .clear
        // WebKit's transparent drawing switch is not public on macOS; probe it
        // first so a future WebKit without it does not fail at startup.
        if web.responds(to: NSSelectorFromString("_setDrawsBackground:")) { web.setValue(false, forKey: "drawsBackground") }
        web.wantsLayer = true; web.layer?.cornerRadius = 12; web.layer?.masksToBounds = true
        let visible = NSScreen.main?.visibleFrame.size ?? NSSize(width: 800, height: 832)
        let defaultSize = WindowPlacement.defaultSize(in: visible)
        window = NotePanel(contentRect: NSRect(origin: .zero, size: defaultSize), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.title = "Inkflit"; window.minSize = NSSize(width: min(300, defaultSize.width), height: min(280, defaultSize.height))
        // Keep the note below system overlays such as macOS screenshot selection.
        window.isFloatingPanel = false; window.hidesOnDeactivate = false
        // Join the active Space of the display it is shown on instead of pulling
        // the user back to the Space where the note was last open.
        windowPinMode.apply(to: window)
        window.isOpaque = false; window.backgroundColor = .clear
        // The system shadow adds a rectangular rim around this rounded, transparent panel.
        window.hasShadow = false
        let container = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        container.wantsLayer = true; container.layer?.cornerRadius = 12; container.layer?.masksToBounds = true
        backdrop = NSVisualEffectView(frame: container.bounds); backdrop.blendingMode = .behindWindow; backdrop.material = .underWindowBackground; backdrop.state = .active
        backdrop.autoresizingMask = [.width, .height]; web.frame = container.bounds; web.autoresizingMask = [.width, .height]
        container.addSubview(backdrop); container.addSubview(web)
        toolbarDrag = ToolbarDragView(frame: NSRect(x: 0, y: container.bounds.height - 46, width: container.bounds.width, height: 46))
        toolbarDrag.autoresizingMask = [.width, .minYMargin]; container.addSubview(toolbarDrag)
        window.contentView = container; window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(checkAttachmentSheetFocus(_:)),
                                               name: NSWindow.didBecomeKeyNotification, object: nil)
        if let size = savedWindowSize() { window.setFrame(NSRect(origin: .zero, size: size), display: false) }
        window.center()
        applyWindowAppearance()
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
        showWindow()
        if !isolatedTest {
            updateController = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        }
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
    private func syncSnippetPreferences() {
        guard let json = javaScriptJSON(SnippetPreferences.disabled.sorted()) else { return }
        web.evaluateJavaScript("window.setSnippetPreferences?.(\(json))", completionHandler: nil)
        settingsController?.refreshSnippetPlaceholders()
    }
    func changeStorageDirectory(_ directory: URL, completion: @escaping (String?) -> Void) {
        let directory = directory.standardizedFileURL
        let destination = NoteFiles.index(directory)
        if destination == storageURL.standardizedFileURL { completion(nil); return }
        requestFlush { [weak self] success, message in
            guard let self else { completion(L("error.settingsUnavailable")); return }
            guard success else { completion(message ?? L("error.saveFailed")); return }
            self.copyStorageDirectory(directory, destination: destination, completion: completion)
        }
    }
    private func copyStorageDirectory(_ directory: URL, destination: URL, completion: @escaping (String?) -> Void) {
        web.evaluateJavaScript("window.exportNotesJSON?.()") { [weak self] value, error in
            guard let self else { completion(L("error.settingsUnavailable")); return }
            guard error == nil, let json = value as? String, let data = json.data(using: .utf8) else { completion(NoteStorageError.invalidSnapshot.localizedDescription); return }
            do {
                let snapshot = try NoteFiles.decode(data)
                let source = self.storageURL.deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: NoteFiles.index(source).path) {
                    try NoteFiles.copy(snapshot, from: source, to: directory)
                } else if self.requireExistingStorage {
                    throw NSError(domain: "Inkflit", code: 1, userInfo: [NSLocalizedDescriptionKey: L("error.notesFileUnavailableRetry")])
                } else {
                    try NoteFiles.create(snapshot, in: directory)
                    if FileManager.default.fileExists(atPath: NoteFiles.snippetsURL(source).path) { try FileManager.default.copyItem(at: NoteFiles.snippetsURL(source), to: NoteFiles.snippetsURL(directory)) }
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
        var candidate: EventHotKeyRef?
        hotKeyID &+= 1
        let result = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x514e4f54, id: hotKeyID), GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &candidate)
        guard result == noErr else { return false }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = candidate; hotKeyCode = code; hotKeyModifiers = modifiers
        updateHotKeyLabel(); return true
    }
    func shortcutLabel() -> String {
        var text = ""
        if hotKeyModifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if hotKeyModifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if hotKeyModifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if hotKeyModifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        let keys: [UInt32: String] = [0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"-",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",35:"P",36:"Return",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",45:"N",46:"M",47:".",48:"Tab",49:"Space",50:"`",51:"Delete",53:"Esc",96:"F5",97:"F6",98:"F7",99:"F3",100:"F8",101:"F9",103:"F11",109:"F10",111:"F12",118:"F4",120:"F2",122:"F1",123:"←",124:"→",125:"↓",126:"↑"]
        return text + (keys[hotKeyCode] ?? "Key \(hotKeyCode)")
    }
    func updateHotKeyLabel() {
        let label = hotKeyDisabled ? L("app.notSet") : shortcutLabel()
        status?.button?.toolTip = hotKeyDisabled ? L("app.globalShortcutNotSet") : L("settings.globalShortcut") + " " + label
        hotKeyItem?.title = L("app.settingsMenu")
        if let json = javaScriptJSON([label]) { web.evaluateJavaScript("window.setShortcutLabel?.(\(json)[0])", completionHandler: nil) }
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
    private var windowPinMode: WindowPinMode { WindowPinMode.current() }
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
    private func codeLineNumbers() -> CodeLineNumberPreferences {
        let defaults = UserDefaults.standard
        return CodeLineNumberPreferences(enabled: defaults.bool(forKey: "showCodeLineNumbers"),
                                         relative: defaults.bool(forKey: "relativeCodeLineNumbers"))
    }
    private func updateCodeLineNumbers(_ preferences: CodeLineNumberPreferences) {
        let defaults = UserDefaults.standard
        defaults.set(preferences.enabled, forKey: "showCodeLineNumbers")
        defaults.set(preferences.relative, forKey: "relativeCodeLineNumbers")
        syncCodeLineNumbers()
    }
    private func syncCodeLineNumbers() {
        let preferences = codeLineNumbers()
        web.evaluateJavaScript("window.setCodeLineNumbers?.(\(preferences.enabled), \(preferences.relative))", completionHandler: nil)
    }
    func codeTheme() -> String { CodeThemes.validID(UserDefaults.standard.string(forKey: "codeTheme")) }
    func updateCodeTheme(_ value: String) {
        guard CodeThemes.all.contains(where: { $0.id == value }) else { return }
        UserDefaults.standard.set(value, forKey: "codeTheme"); syncCodeTheme()
    }
    func syncCodeTheme() {
        guard let json = javaScriptJSON([codeTheme()]) else { return }
        web.evaluateJavaScript("window.setCodeTheme?.(\(json)[0])", completionHandler: nil)
    }
    func windowAppearance() -> WindowAppearance {
        let defaults = UserDefaults.standard
        let opacity = defaults.object(forKey: "windowOpacity") == nil ? 100 : defaults.integer(forKey: "windowOpacity")
        let blur = defaults.object(forKey: "windowBlur") == nil ? 0 : defaults.integer(forKey: "windowBlur")
        let scheme = defaults.string(forKey: "windowColorScheme").flatMap(WindowColorScheme.init(rawValue:)) ?? .system
        let paper = defaults.string(forKey: "notePaper").flatMap(NotePaper.init(rawValue:)) ?? .plain
        let strength = defaults.object(forKey: "noteTextureStrength") as? Int ?? WindowAppearance.defaultTextureStrength
        let typography = EditorTypography(family: defaults.string(forKey: "editorFontFamily") ?? "",
                                          size: defaults.integer(forKey: "editorFontSize"))
        return WindowAppearance(theme: UIThemes.validID(defaults.string(forKey: "uiTheme")), opacity: max(50, min(100, opacity)),
                                blur: max(0, min(100, blur)), colorScheme: scheme, typography: typography, paper: paper,
                                textureStrength: max(0, min(100, strength)))
    }
    func updateWindowAppearance(_ appearance: WindowAppearance) {
        let defaults = UserDefaults.standard
        defaults.set(UIThemes.validID(appearance.theme), forKey: "uiTheme")
        defaults.set(max(50, min(100, appearance.opacity)), forKey: "windowOpacity")
        defaults.set(max(0, min(100, appearance.blur)), forKey: "windowBlur")
        defaults.set(appearance.colorScheme.rawValue, forKey: "windowColorScheme")
        defaults.set(appearance.typography.family, forKey: "editorFontFamily")
        defaults.set(appearance.typography.size, forKey: "editorFontSize")
        defaults.set(appearance.paper.rawValue, forKey: "notePaper")
        defaults.set(appearance.textureStrength, forKey: "noteTextureStrength")
        applyAppColorScheme(appearance.colorScheme)
        applyWindowAppearance()
        settingsController?.syncHelpAppearance()
    }
    private func applyAppColorScheme(_ scheme: WindowColorScheme) {
        var name = scheme.appearanceName
        #if INKFLIT_NATIVE_TEST
        if isolatedTest && scheme == .system,
           let value = ProcessInfo.processInfo.environment["INKFLIT_TEST_APPEARANCE"],
           let system = WindowColorScheme(rawValue: value) {
            name = system.appearanceName
        }
        #endif
        if NSApp.appearance?.name != name {
            NSApp.appearance = name.flatMap { NSAppearance(named: $0) }
        }
    }
    func applyWindowAppearance() {
        let appearance = windowAppearance()
        if let window, WindowBlur.isAvailable {
            backdrop?.isHidden = true
            WindowBlur.set(window, radius: WindowBlur.radius(forPercent: appearance.blur))
        } else {
            // Fallback: a faded effect view only mixes blurred and sharp content.
            backdrop?.isHidden = appearance.blur == 0; backdrop?.alphaValue = CGFloat(appearance.blur) / 100
        }
        let textureScale = Double(appearance.textureStrength) / Double(WindowAppearance.defaultTextureStrength)
        if let colors = javaScriptJSON([appearance.theme, appearance.opacity, appearance.colorScheme.rawValue, appearance.paper.rawValue, textureScale]) {
            web?.evaluateJavaScript("window.setUIAppearance?.(...\(colors))", completionHandler: nil)
        }
        applyEditorTypography(appearance.typography)
    }
    private func applyEditorTypography(_ typography: EditorTypography) {
        guard let arguments = javaScriptJSON([typography.family, typography.size]) else { return }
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
        if let menu = status?.menu, menu.items.count >= 5 { menu.items[0].title = L("app.open"); menu.items[1].title = L("palette.searchNotes"); menu.items[2].title = L("app.settingsMenu"); menu.items[4].title = L("app.quit") }
        if !isolatedTest { if hotKey != nil || hotKeyDisabled { updateHotKeyLabel() } else { reportHotKeyFailure() } }
    }
    @objc func showSettings() {
        makeSettingsController()
        guard let settingsController else { return }
        bringSettingsForward(settingsController)
    }
    private var openSettings: SettingsController? {
        guard let settingsController, let settings = settingsController.window,
              settings.isVisible, !settings.isMiniaturized else { return nil }
        return settingsController
    }
    private func bringSettingsForward(_ settingsController: SettingsController, followPointer: Bool = false) {
        guard let settingsWindow = settingsController.window else { return }
        prepareNoteWindow(followPointer: followPointer)
        window.orderFrontRegardless()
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
    private func withSettings(_ tab: SettingsController.Tab, _ action: (SettingsController) -> Void) {
        showSettings()
        guard let settingsController else { return }
        settingsController.select(tab)
        action(settingsController)
    }
    private func showRecovery(_ source: RecoverySource, currentID: String? = nil) {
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
        NSApp.activate(ignoringOtherApps: true)
        browser.showWindow(nil)
        panel.makeKeyAndOrderFront(nil)
    }

    private var currentRecoveryNoteID: String? {
        pendingSave.flatMap { try? NoteFiles.decode($0.data).selected } ?? loadedSnapshot?.selected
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

    @objc private func closeActiveWindow() {
        if NSApp.keyWindow === window { hideWindow() }
        else { NSApp.keyWindow?.performClose(nil) }
    }
    private func menuShortcut(_ action: Selector) -> String {
        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        guard let item = items.first(where: { $0.action == action }), !item.keyEquivalent.isEmpty else { return "" }
        let flags = item.keyEquivalentModifierMask
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
    }
    private func restoreDefaultShortcut() -> String? {
        saveShortcut(code: 49, modifiers: UInt32(controlKey | optionKey))
    }
    func loginItemStatus() -> SMAppService.Status {
        isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TEST_LOGIN_REAL"] != "1" ? testLoginStatus : SMAppService.mainApp.status
    }
    func setLoginItem(_ enabled: Bool) -> String? {
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TEST_LOGIN_REAL"] != "1" { testLoginStatus = enabled ? .enabled : .notRegistered; return nil }
        do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; return nil }
        catch { return L("error.loginItem") + error.localizedDescription }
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
                getTheme: { [weak self] in self?.codeTheme() ?? CodeThemes.defaultID },
                setTheme: { [weak self] value in self?.updateCodeTheme(value) },
                getAppearance: { [weak self] in self?.windowAppearance() ?? WindowAppearance(theme: "orange", opacity: 100, blur: 0) },
                setAppearance: { [weak self] value in self?.updateWindowAppearance(value) },
                resetWindowSize: { [weak self] in self?.resetWindowSize() },
                loginStatus: { [weak self] in self?.loginItemStatus() ?? .notFound },
                setLogin: { [weak self] enabled in
                    guard let self else { return L("error.settingsUnavailable") }
                    return self.setLoginItem(enabled)
                }, updater: updateController?.updater)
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
            settingsController?.rebuildIndex = { [weak self] in
                guard let self else { return L("error.settingsUnavailable") }
                do {
                    let snapshot = try NoteFiles.rebuildIndex(self.storageURL.deletingLastPathComponent())
                    let data = try JSONEncoder().encode(snapshot)
                    self.loadedSnapshot = snapshot; self.requireExistingStorage = true
                    self.web.evaluateJavaScript("window.loadNotesBase64('\(data.base64EncodedString())')", completionHandler: nil)
                    if !self.isolatedTest { UserDefaults.standard.set(self.storageURL.deletingLastPathComponent().path, forKey: "notesDirectory") }
                    return nil
                } catch { return L("error.restoreFailed") + error.localizedDescription }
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
    private func showNoteWindow(followPointer: Bool = false) {
        prepareNoteWindow(followPointer: followPointer)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); web.evaluateJavaScript("window.focusEditor?.()", completionHandler: nil)
    }
    private func prepareNoteWindow(followPointer: Bool = false) {
        hideGeneration += 1; hidePending = false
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
        guard window.isKeyWindow, !insertMode || completionNeedsASCII else { restoreInputSource(); return }
        guard savedInputSource == nil else { return }
        let previous = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let ascii = TISCopyCurrentASCIICapableKeyboardInputSource().takeRetainedValue()
        guard let previousID = inputSourceID(previous), let asciiID = inputSourceID(ascii), previousID != asciiID else { return }
        if TISSelectInputSource(ascii) == noErr { savedInputSource = previous; forcedInputSourceID = asciiID }
    }
    func restoreInputSource() {
        guard let previous = savedInputSource else { return }
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        if inputSourceID(current) == forcedInputSourceID { _ = TISSelectInputSource(previous) }
        savedInputSource = nil; forcedInputSourceID = nil
    }
    func applicationDidResignActive(_ notification: Notification) {
        imagePreview?.orderOut(nil); imagePreview = nil
        if window?.isVisible == true { lockNotesForFocusLoss() }
        if !isolatedTest && window?.isVisible == true { hideWindow(automatically: true) }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        updateInputSource()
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
    private func resetWindowSize() {
        UserDefaults.standard.removeObject(forKey: "windowSize")
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let anchor = savedWindowAnchor(source: visible, size: window.frame.size) ?? WindowPlacement.anchor(window.frame, in: visible)
        let size = WindowPlacement.defaultSize(in: visible.size)
        relocatingWindow = true
        window.setFrame(WindowPlacement.frame(size: size, anchor: anchor, in: visible), display: true)
        relocatingWindow = false
    }
    func windowDidMove(_ notification: Notification) { rememberWindowAnchor() }
    func windowDidResize(_ notification: Notification) { rememberWindowAnchor(); rememberWindowSize() }
    func applicationWillTerminate(_ notification: Notification) {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        automationServer?.stop()
        restoreInputSource()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationPending { return .terminateLater }
        terminationPending = true
        requestFlush { [weak self] success, _ in
            self?.terminationPending = false
            if !success { self?.showWindow() }
            sender.reply(toApplicationShouldTerminate: success)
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
        noteSession = nil
        inactiveNoteKeys.removeAll()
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
        syncCodeTheme()
        applyWindowAppearance()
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
            self.automationReady = true
            if !self.isolatedTest || ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_TEST"] == "1" {
                let server = AutomationServer { [weak self] request, completion in
                    guard let self else { completion(["error":"Inkflit is unavailable"]); return }
                    self.enqueueAutomation(request, completion: completion)
                }
                do { try server.start(); self.automationServer = server }
                catch { NSLog("Inkflit automation unavailable: %@", error.localizedDescription) }
            }
            let urls=self.pendingURLs; self.pendingURLs.removeAll(); urls.forEach { self.handleAutomationURL($0) }
            self.runNextAutomation()
        }
        #if INKFLIT_NATIVE_TEST
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_PROTECTION_TEST"] == "1" {
            NativeCodeEditingTest.startCommandPalette(self)
            return
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_EDIT_TEST"] == "1" {
            NativeCodeEditingTest.startAutomationEdit(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_UI_TEST"] == "1" {
            NativeCodeEditingTest.startAutomationUI(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TEST_BACKDROP"] == "1" {
            NativeCodeEditingTest.installBackdrop(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_NATIVE_TEST"] == "1" {
            NativeCodeEditingTest.start(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_CURSOR_TEST"] == "1" {
            NativeCodeEditingTest.testCursorColors(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_CHECKLIST_TEST"] == "1" {
            NativeCodeEditingTest.startChecklist(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TYPOGRAPHY_TEST"] == "1" {
            NativeCodeEditingTest.testTypography(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TYPOGRAPHY_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startTypographyVim(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_COMMENT_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startCommentVim(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_COMMENT_LAYOUT_TEST"] == "1" {
            NativeCodeEditingTest.testCommentLayout(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_COMMENT_GROUP_VIM_TEST"] == "1" {
            NativeCodeEditingTest.startCommentGroupVim(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_BLOCK_BOUNDARY_TEST"] == "1" {
            NativeCodeEditingTest.startBlockBoundary(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_PLAIN_TEXT_TEST"] == "1" {
            NativeCodeEditingTest.startPlainText(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_ATTACHMENT_TEST"] == "1" {
            NativeAttachmentTest.start(self)
        } else if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_FILE_STORAGE_TEST"] == "1" && ProcessInfo.processInfo.environment["INKFLIT_DELETE_NOTICES_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_STREAM_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_TEST"] != "1" && ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_TEST"] != "1" {
            NativeCodeEditingTest.startFileStorage(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_TEST"] == "1" {
            NativeCodeEditingTest.startAutosave(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_AUTOSAVE_STREAM_TEST"] == "1" {
            NativeCodeEditingTest.startAutosaveStream(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_TEST"] == "1" && ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_COLLISION_TEST"] != "1" {
            NativeCodeEditingTest.startOnboarding(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_ONBOARDING_COLLISION_TEST"] == "1" {
            NativeCodeEditingTest.testOnboardingCollision(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_PLACEMENT_TEST"] == "1" {
            NativeCodeEditingTest.startPlacement(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_TOOLBAR_CURSOR_TEST"] == "1" {
            NativeCodeEditingTest.startToolbarCursor(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_REAL_DRAG_TEST"] == "1" {
            NativeCodeEditingTest.startRealToolbarDrag(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_HEADER_DRAG_TEST"] == "1" {
            NativeCodeEditingTest.startHeaderDrag(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_SETTINGS_ACCENT_TEST"] == "1" {
            NativeCodeEditingTest.startSettingsAccent(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_NOTE_PAPER_TEST"] == "1" {
            NativeCodeEditingTest.startNotePaper(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_CODE_LINE_NUMBERS_TEST"] == "1" {
            NativeCodeEditingTest.startCodeLineNumbers(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_BLOCK_CALC_TEST"] == "1" {
            NativeCodeEditingTest.startBlockCalculation(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_SNIPPETS_TEST"] == "1" {
            NativeCodeEditingTest.startSnippets(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_COMMAND_TEST"] == "1" {
            NativeCodeEditingTest.startCommandPalette(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_DELETE_NOTICES_TEST"] == "1" {
            NativeCodeEditingTest.startDeleteNotices(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_VIM_BOUNDARIES_TEST"] == "1" {
            NativeCodeEditingTest.startVimBoundaries(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_CHECKLIST_PREFIX_TEST"] == "1" {
            NativeCodeEditingTest.startChecklistPrefix(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_VIM_TOGGLE_TEST"] == "1" {
            NativeCodeEditingTest.startVimToggle(self)
        }
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_READING_NAV_TEST"] == "1" {
            NativeCodeEditingTest.startReadingNavigation(self)
        }
        #endif
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated { if let url = action.request.url, ["https", "http"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }; decisionHandler(.cancel); return }; decisionHandler(.allow)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "inkflit" {
            if automationReady { handleAutomationURL(url) } else { pendingURLs.append(url) }
        }
    }
    private func enqueueAutomation(_ request: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        guard automationQueue.count < 100 else { completion(["error":"Too many pending requests"]); return }
        automationQueue.append((request,completion)); runNextAutomation()
    }
    private func runNextAutomation() {
        guard automationReady, !automationBusy, !automationQueue.isEmpty else { return }
        automationBusy=true
        let (request,completion)=automationQueue.removeFirst()
        func finish(_ reply: [String:Any]) { completion(reply); self.automationBusy=false; self.runNextAutomation() }
        func execute() {
            self.web.callAsyncJavaScript("try { return {value: await window.inkflitNotesOperation(request)}; } catch (error) { return {error: String(error.message || error)}; }", arguments:["request":request], in:nil, in:.page) { result in
                switch result {
                case .success(let value):
                    if let object=value as? [String:Any], let message=object["error"] as? String { finish(["error":message]) }
                    else if let object=value as? [String:Any], let result=object["value"] as? [String:Any] { finish(["result":result]) }
                    else { finish(["error":"Invalid response from editor"]) }
                case .failure(let error): finish(["error":error.localizedDescription])
                }
            }
        }
        if ["create","append","replace","delete","format-apply"].contains(request["action"] as? String ?? "") {
            requestFlush { ok,message in
                guard ok else { finish(["error":message ?? "Save failed"]); return }
                if self.usesNoteFiles && self.requireExistingStorage {
                    do {
                        guard let expected=self.loadedSnapshot, try NoteFiles.read(self.storageURL.deletingLastPathComponent()) == expected else {
                            finish(["error":L("error.notesChangedOutside")]); return
                        }
                    } catch { finish(["error":L("error.notesFileUnavailableRetry")]); return }
                }
                execute()
            }
        } else { execute() }
    }
    private func handleAutomationURL(_ url: URL) {
        guard let components=URLComponents(url:url,resolvingAgainstBaseURL:false), components.scheme?.lowercased()=="inkflit" else { return }
        if let link = AutomationUILink.parse(components) {
            switch link {
            case .noteID(let id): openNoteLink(target: ["id": id])
            case .noteIndex(let index): openNoteLink(target: ["index": index])
            case .appearance: withSettings(.appearance) { _ in }
            case .snippets: withSettings(.snippets) { _ in }
            case .invalid: showWindow(); showError(L("error.invalidNoteLink"))
            }
            return
        }
        guard let link = AutomationNoteLink.parse(components) else {
            showWindow()
            showError(L("error.invalidNoteLink"))
            return
        }
        let action = link.action, request = link.request, callbacks = link.callbacks
        enqueueAutomation(request) { [weak self] reply in
            guard let self else { return }
            if let error=reply["error"] as? String {
                if let callback=callbacks["x-error"], self.openAutomationCallback(callback,payload:["error":error]) { return }
                self.showWindow();self.showError(error);return
            }
            if let callback=callbacks["x-success"], let result=reply["result"] as? [String:Any] {
                if !self.openAutomationCallback(callback,payload:result) { self.showWindow(); self.showError(L("error.resultUnavailable")) }
                return
            }
            self.showWindow()
            if action == "list" || action == "search" {
                let query=action == "search" ? (request["query"] as? String ?? "") : ""
                self.web.callAsyncJavaScript("window.openNoteSearch(query)",arguments:["query":query],in:nil,in:.page,completionHandler:nil)
            } else if let result=reply["result"] as? [String:Any], let note=result["note"] as? [String:Any], let id=note["id"] as? String {
                self.web.callAsyncJavaScript("window.inkflitSelectNote(id)",arguments:["id":id],in:nil,in:.page,completionHandler:nil)
            }
        }
    }
    private func openNoteLink(target: [String: Any]) {
        var request = target
        request["action"] = "get"
        enqueueAutomation(request) { [weak self] reply in
            guard let self else { return }
            self.showWindow()
            guard let result = reply["result"] as? [String: Any], let note = result["note"] as? [String: Any],
                  let id = note["id"] as? String else {
                self.showError(reply["error"] as? String ?? L("error.invalidNoteLink"))
                return
            }
            self.web.callAsyncJavaScript("return window.inkflitSelectNote(id, true)", arguments: ["id": id], in: nil, in: .page) { [weak self] response in
                if case .success(let selected) = response, selected as? Bool == true { return }
                self?.showError(L("error.invalidNoteLink"))
            }
        }
    }
    private func openAutomationCallback(_ url: URL, payload: [String:Any]) -> Bool {
        guard let data=try? JSONSerialization.data(withJSONObject:payload), data.count <= 48_000,
              let text=String(data:data,encoding:.utf8), var components=URLComponents(url:url,resolvingAgainstBaseURL:false) else { return false }
        var items=components.queryItems ?? []; items.append(URLQueryItem(name:"result",value:text));components.queryItems=items
        guard let result=components.url else { return false }
        #if INKFLIT_NATIVE_TEST
        if isolatedTest && ProcessInfo.processInfo.environment["INKFLIT_AUTOMATION_UI_TEST"] == "1" { testAutomationCallbacks.append(result); return true }
        #endif
        return NSWorkspace.shared.open(result)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert(); alert.messageText = message; alert.addButton(withTitle: L("app.delete")); alert.addButton(withTitle: L("app.cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
    func setEditorMode(_ mode: String) {
        insertMode = mode == "insert" || mode == "replace"
        updateInputSource()
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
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
            let pasteboard = testVimPasteboard ?? .general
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
            inactiveNoteKeys.removeAll()
            noteSession = nil
            return ""
        }
        guard let id = request["id"] else { throw NoteStorageError.invalidSnapshot }
        if action == "lock" || action == "leave" {
            inactiveNoteKeys.removeValue(forKey: id)
            if let session = noteSession, session.id == id {
                if action == "leave" && !lockingNotes && NSApp.isActive && window.isKeyWindow {
                    inactiveNoteKeys[id] = session.cipher
                }
                noteSession = nil
                if !lockingNotes { imagePreview?.orderOut(nil); imagePreview = nil }
            }
            return ""
        }
        if action == "seal" {
            guard let session = noteSession, session.id == id, let text = request["content"] else { throw NoteStorageError.invalidSnapshot }
            return try session.cipher.sealNote(text)
        }
        guard !lockingNotes, NSApp.isActive, window.isKeyWindow else { throw NoteStorageError.invalidSnapshot }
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
        guard usesNoteFiles, action == "encrypt" || action == "decrypt", pendingSave == nil else { throw NoteStorageError.invalidSnapshot }
        let root = storageURL.deletingLastPathComponent()
        var snapshot = try NoteFiles.read(root)
        guard snapshot == loadedSnapshot, snapshot.selected == id,
              let i = snapshot.notes.firstIndex(where: { $0.id == id }), snapshot.notes[i].content == content else { throw NoteStorageError.invalidSnapshot }
        let encrypting = action == "encrypt"
        let cipher = try encrypting ? NoteCipher(password: password) : NoteCipher.unlock(content, password: password).0
        let converted = try NoteProtection.convert(snapshot.notes[i], in: root, cipher: cipher, encrypting: encrypting)
        snapshot.notes[i].content = converted
        loadedSnapshot = snapshot
        noteSession = nil
        inactiveNoteKeys.removeValue(forKey: id)
        imagePreview?.orderOut(nil); imagePreview = nil
        NotificationCenter.default.post(name: RecoveryBrowser.protectionChanged, object: root)
        return converted
    }

    private func queueSave(_ data: Data, revision: Int, force: Bool) {
        guard revision > lastSavedRevision else {
            if force { reportSaveResult(true, error: nil, revision: revision) }
            return
        }
        if let pendingSave, revision < pendingSave.revision {
            if force { let (ok, message) = flushPending(); reportSaveResult(ok, error: message, revision: revision) }
            return
        }
        pendingSave = PendingSave(data: data, revision: revision)
        let now = ProcessInfo.processInfo.systemUptime
        if firstPendingAt == nil { firstPendingAt = now }
        saveWork?.cancel(); saveWork = nil
        if force { _ = flushPending(); return }
        let remaining = max(0, maximumSaveDelay - (now - (firstPendingAt ?? now)))
        let work = DispatchWorkItem { [weak self] in _ = self?.flushPending() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + min(saveDelay, remaining), execute: work)
    }
    @discardableResult private func flushPending() -> (Bool, String?) {
        saveWork?.cancel(); saveWork = nil
        guard let pending = pendingSave else { firstPendingAt = nil; return (true, nil) }
        do {
            try writeSnapshot(pending.data)
            #if INKFLIT_NATIVE_TEST
            testSuccessfulSaves += 1
            testSaveTimes.append(ProcessInfo.processInfo.systemUptime)
            #endif
            lastSavedRevision = pending.revision; pendingSave = nil; firstPendingAt = nil; saveRetryDelay = 5
            reportSaveResult(true, error: nil, revision: pending.revision)
            return (true, nil)
        } catch {
            let message = L("error.saveFailedDetail") + error.localizedDescription
            reportSaveResult(false, error: message, revision: pending.revision)
            scheduleSaveRetry()
            return (false, message)
        }
    }
    /// Without this, a failed save (a full disk, a lost permission) waits for the next edit.
    private func scheduleSaveRetry() {
        guard saveWork == nil, pendingSave != nil else { return }
        let work = DispatchWorkItem { [weak self] in _ = self?.flushPending() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveRetryDelay, execute: work)
        saveRetryDelay = min(saveRetryDelay * 2, 60)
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
            if let snapshot = value as? [String: Any] {
                guard let json = snapshot["json"] as? String, let revision = (snapshot["revision"] as? NSNumber)?.intValue,
                      revision >= 0, let data = json.data(using: .utf8) else {
                    let message = L("error.storageUnchanged")
                    self.showError(message); completion(false, message); return
                }
                if revision > self.lastSavedRevision && (self.pendingSave == nil || revision >= self.pendingSave!.revision) {
                    self.pendingSave = PendingSave(data: data, revision: revision)
                    if self.firstPendingAt == nil { self.firstPendingAt = ProcessInfo.processInfo.systemUptime }
                }
            } else if value != nil && !(value is NSNull) {
                let message = L("error.storageUnchanged")
                self.showError(message); completion(false, message); return
            }
            let (success, message) = self.flushPending(); completion(success, message)
        }
    }
    private func writeSnapshot(_ data: Data) throws {
        if usesNoteFiles {
            let directory = storageURL.deletingLastPathComponent(), snapshot = try NoteFiles.decode(data)
            if FileManager.default.fileExists(atPath: NoteFiles.index(directory).path) {
                let current = try NoteFiles.read(directory)
                guard let expected = loadedSnapshot, current == expected else {
                    throw NSError(domain: "Inkflit", code: 3, userInfo: [NSLocalizedDescriptionKey: L("error.notesChangedOutside")])
                }
                let defaults = UserDefaults.standard
                let limit = NoteFiles.backupVersionLimit(defaults)
                try NoteFiles.save(snapshot, directory: directory, backupLimit: max(-1, limit), current: current)
            } else if requireExistingStorage {
                throw NSError(domain: "Inkflit", code: 1, userInfo: [NSLocalizedDescriptionKey: L("error.notesFileUnavailableRetry")])
            } else { try NoteFiles.create(snapshot, in: directory) }
            loadedSnapshot = snapshot
            if !isolatedTest { UserDefaults.standard.set(directory.path, forKey: "notesDirectory") }
            requireExistingStorage = true; return
        }
        if requireExistingStorage && !FileManager.default.fileExists(atPath: storageURL.path) {
            throw NSError(domain: "Inkflit", code: 1, userInfo: [NSLocalizedDescriptionKey: L("error.notesFileUnavailableRetry")])
        }
        try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: storageURL, options: .atomic)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.standardizedFileURL == notePageURL.standardizedFileURL,
              let body = message.body as? [String: Any], let action = body["action"] as? String else {
            replyHandler(nil, L("attachment.importFailed")); return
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
            }
            replyHandler(true, nil)
        default:
            replyHandler(nil, L("attachment.importFailed"))
        }
    }
    private func attachmentCipher(_ id: String) throws -> NoteCipher? {
        let snapshot = pendingSave.flatMap { try? NoteFiles.decode($0.data) } ?? loadedSnapshot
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
        let pending = pendingSave.flatMap { try? NoteFiles.decode($0.data) }
        return (pending ?? loadedSnapshot)?.notes.contains { $0.id == noteID } ?? true
    }
    private func chooseAttachments(noteID: String, in root: URL, _ reply: @escaping (Any?, String?) -> Void) {
        guard attachmentPicker == nil else { reply(["items": [], "failed": false], nil); return }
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
    }
    private func showImagePreview(_ image: NSImage, name: String, screen: NSScreen) {
        imagePreview?.orderOut(nil)
        let panel = ImagePreviewPanel(image: image, name: name, screen: screen)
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
    }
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
            case "login-settings": SMAppService.openSystemSettingsLoginItems()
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
            case "ui-theme":
                guard UIThemes.all.contains(where: { $0.id == value }) else { return }
                var appearance = windowAppearance(); appearance.theme = value; updateWindowAppearance(appearance); settingsController?.refresh()
            case "color-scheme":
                guard let scheme = WindowColorScheme(rawValue: value) else { return }
                var appearance = windowAppearance(); appearance.colorScheme = scheme; updateWindowAppearance(appearance); settingsController?.refresh()
            case "editor-font-size":
                let typography = windowAppearance().typography
                let range = EditorTypography.sizes
                let size: Int
                switch value {
                case "increase": size = min(range.upperBound, typography.size + 1)
                case "decrease": size = max(range.lowerBound, typography.size - 1)
                default: return
                }
                if size != typography.size {
                    UserDefaults.standard.set(size, forKey: "editorFontSize")
                    applyEditorTypography(EditorTypography(family: typography.family, size: size))
                    settingsController?.refresh()
                }
                showCommandToast("toast.editorFontSize", String(size))
            case "note-paper":
                guard let paper = NotePaper(rawValue: value) else { return }
                var appearance = windowAppearance(); appearance.paper = paper
                updateWindowAppearance(appearance); settingsController?.refresh()
            case "texture-strength":
                var appearance = windowAppearance()
                guard appearance.paper != .plain, let strength = Int(value), (0...100).contains(strength) else { return }
                appearance.textureStrength = strength
                updateWindowAppearance(appearance); settingsController?.refresh()
            case "code-theme": updateCodeTheme(value); settingsController?.refresh()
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
            case "opacity", "blur":
                guard let number = Int(value) else { return }
                var appearance = windowAppearance()
                if action == "opacity" { appearance.opacity = number } else { appearance.blur = number }
                updateWindowAppearance(appearance); settingsController?.refresh()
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
                if let error = setLoginItem(value == "on") { showError(error) }
                else if value == "on" && loginItemStatus() == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                settingsController?.refresh()
            case "state":
                let appearance = windowAppearance(), defaults = UserDefaults.standard
                let numbers = codeLineNumbers()
                let limit = NoteFiles.backupVersionLimit(defaults)
                let login = loginItemStatus()
                let state: [String: String] = [
                    "check-for-updates": updateController?.updater.canCheckForUpdates == true ? "on" : "off",
                    "settings-shortcut": menuShortcut(#selector(showSettings)),
                    "hide-window-shortcut": menuShortcut(#selector(closeActiveWindow)),
                    "quit-shortcut": menuShortcut(#selector(NSApplication.terminate(_:))),
                    "ui-theme": appearance.theme, "color-scheme": appearance.colorScheme.rawValue,
                    "note-paper": appearance.paper.rawValue, "texture-strength": String(appearance.textureStrength),
                    "vim-double-escape": vimDoubleEscape() ? "on" : "off",
                    "code-theme": codeTheme(), "indent": codeIndentation(), "language": Localization.preference,
                    "code-line-numbers": numbers.enabled ? "on" : "off",
                    "relative-line-numbers": numbers.relative ? "on" : "off",
                    "opacity": String(appearance.opacity), "blur": String(appearance.blur),
                    "backup": limit == 0 ? "off" : limit < 0 ? "unlimited" : String(limit),
                    "login": login == .enabled || login == .requiresApproval ? "on" : "off"]
                if let text = javaScriptJSON(state) {
                    web.evaluateJavaScript("window.setCommandState(\(text))", completionHandler: nil)
                }
            case "onboarding": generateOnboarding { [weak self] error in if let error { self?.showError(error) } }
            case "help": makeSettingsController(); settingsController?.openHelpWindow()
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
            let pasteboard = testCodePasteboard ?? .general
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
        guard type == "save", let json = body["json"] as? String, let data = json.data(using: .utf8),
              let revision = (body["revision"] as? NSNumber)?.intValue, revision > 0 else { return }
        queueSave(data, revision: revision, force: body["force"] as? Bool == true)
    }
    private func javaScriptJSON(_ value: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    private func showCommandToast(_ key: String, _ value: String = "") {
        guard let arguments = javaScriptJSON([key, value]) else { return }
        web.evaluateJavaScript("window.showToast?.(...\(arguments))", completionHandler: nil)
    }
    func showError(_ message: String) {
        if let text = javaScriptJSON([message]) { web.evaluateJavaScript("window.saveResult(false, \(text)[0])", completionHandler: nil) }
    }
}
/// Values for snippets that the web page cannot read itself.
enum MachineInfo {
    static func value(for action: String) -> String? {
        switch action {
        case "local-ip": return primaryInterface()?.ipv4
        case "mac": return primaryInterface().flatMap { macAddress(of: $0.name) }
        case "hostname":
            var name = [CChar](repeating: 0, count: 256)
            return gethostname(&name, name.count) == 0 ? String(cString: name) : nil
        case "computer-name": return Host.current().localizedName
        case "whoami": return NSUserName()
        default: return nil
        }
    }

    /// The interface used on the local network: Wi-Fi or Ethernet (en0 first)
    /// with an IPv4 address, skipping loopback, link-local and interfaces that are down.
    static func primaryInterface() -> (name: String, ipv4: String)? {
        var found: [(name: String, ipv4: String)] = []
        forEachAddress { entry in
            let flags = Int32(entry.ifa_flags)
            guard let socket = entry.ifa_addr, socket.pointee.sa_family == UInt8(AF_INET), flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { return }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(socket, socklen_t(socket.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return }
            let address = String(cString: host)
            if !address.hasPrefix("169.254.") { found.append((String(cString: entry.ifa_name), address)) }
        }
        return found.first { $0.name == "en0" } ?? found.first { $0.name.hasPrefix("en") } ?? found.first
    }

    /// The hardware address of an interface, as aa:bb:cc:dd:ee:ff.
    static func macAddress(of interface: String) -> String? {
        var result: String?
        forEachAddress { entry in
            guard result == nil, String(cString: entry.ifa_name) == interface, let socket = entry.ifa_addr, socket.pointee.sa_family == UInt8(AF_LINK) else { return }
            socket.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { link in
                let length = Int(link.pointee.sdl_alen), offset = Int(link.pointee.sdl_nlen)
                guard length == 6 else { return }
                let bytes = withUnsafeBytes(of: link.pointee.sdl_data) { Array($0) }
                guard offset + length <= bytes.count else { return }
                result = bytes[offset..<(offset + length)].map { String(format: "%02x", $0) }.joined(separator: ":")
            }
        }
        return result
    }

    private static func forEachAddress(_ body: (ifaddrs) -> Void) {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) { body(pointer.pointee) }
    }
}
if CommandLine.arguments.dropFirst().contains("--mcp") { InkflitMCP.run(); exit(0) }
/// macOS shows the accent menu (k → ķ) when a letter is held. In Vim mode a
/// held key must repeat instead (hold j or k to move), so turn the menu off
/// for Inkflit while Vim is on; with Vim off the system setting applies again.
/// AppKit reads this early, so it is set before the app starts and kept in
/// step with the Vim setting.
enum PressAndHold {
    static func apply(vimEnabled: Bool) {
        if vimEnabled { UserDefaults.standard.set(false, forKey: "ApplePressAndHoldEnabled") }
        else { UserDefaults.standard.removeObject(forKey: "ApplePressAndHoldEnabled") }
    }
}
PressAndHold.apply(vimEnabled: UserDefaults.standard.object(forKey: "vimEnabled") as? Bool ?? true)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

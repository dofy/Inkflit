import Cocoa
import Carbon
import ServiceManagement
import Sparkle
import WebKit

struct EditorTypography {
    static let defaultSize = 14
    static let sizes = 10...32
    static let families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    let family: String
    let size: Int

    init(family: String = "", size: Int = defaultSize) {
        self.family = family.isEmpty || Self.families.contains(family) ? family : ""
        self.size = Self.sizes.contains(size) ? size : Self.defaultSize
    }
}

struct CodeLineNumberPreferences {
    var enabled = false
    var relative = false
}

/// A compact switch with an app-colored on state and standard button behavior.
final class OrangeSwitch: NSButton {
    var accentColor: NSColor = .systemOrange { didSet { needsDisplay = true } }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setButtonType(.toggle); isBordered = false; title = ""
        setAccessibilityRole(NSAccessibility.Role(rawValue: "AXSwitch"))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var intrinsicContentSize: NSSize { NSSize(width: 50, height: 26) }
    override func draw(_ dirtyRect: NSRect) {
        let track = bounds.insetBy(dx: 1, dy: 2)
        (state == .on && isEnabled ? accentColor : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        let size = track.height - 4
        let x = state == .on ? track.maxX - size - 2 : track.minX + 2
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: track.minY + 2, width: size, height: size)).fill()
        if isEnabled && window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let focus = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
            focus.lineWidth = 1; focus.stroke()
        }
    }
}

/// A native keyboard shortcut field. Recording stays focused until a valid
/// shortcut is accepted or the user presses Escape.
final class ShortcutField: NSButton {
    var onCapture: ((UInt32, UInt32) -> String?)?
    var onCancel: (() -> Void)?
    var recording = false { didSet { refresh() } }
    var displayValue = "" { didSet { if !recording { refresh() } } }
    var onMessage: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded; font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        target = self; action = #selector(startRecording)
        setAccessibilityLabel(L("settings.globalShortcut"))
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var acceptsFirstResponder: Bool { true }
    @objc private func startRecording() {
        recording = true; onMessage?(L("settings.pressShortcutOrEsc"))
        window?.makeFirstResponder(self)
    }
    private func refresh() {
        title = recording ? L("settings.pressShortcut") : (displayValue.isEmpty ? L("settings.addShortcut") : displayValue)
        setAccessibilityValue(title)
    }
    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        if event.keyCode == 53 { recording = false; onCancel?(); return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        guard mods & UInt32(controlKey | optionKey | cmdKey) != 0 else {
            onMessage?(L("settings.shortcutNeedsModifier"))
            NSSound.beep(); return
        }
        if let message = onCapture?(UInt32(event.keyCode), mods) {
            onMessage?(message); NSSound.beep(); return
        }
        recording = false
        onMessage?(L("settings.shortcutUpdated"))
    }
}
final class SettingsWindow: NSWindow {
    weak var shortcutField: ShortcutField?
    weak var previewWindow: NSWindow?

    override func becomeKey() {
        super.becomeKey()
        level = previewWindow?.level ?? .normal
    }

    override func resignKey() {
        super.resignKey()
        level = .normal
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let field = shortcutField, field.recording, firstResponder === field {
            field.keyDown(with: event); return true
        }
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil); return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
private final class SettingsPage: NSView {
    override var isFlipped: Bool { true }
}
final class SettingsController: NSWindowController, NSTextFieldDelegate {
    private let shortcut = ShortcutField(frame: .zero)
    private let shortcutMessage = NSTextField(wrappingLabelWithString: L("settings.globalShortcutHint"))
    private let loginSwitch = OrangeSwitch(frame: .zero)
    private let updateSwitch = OrangeSwitch(frame: .zero)
    private let checkForUpdatesButton = NSButton(title: L("settings.checkForUpdates"), target: nil, action: nil)
    private let updater: SPUUpdater?
    private var updateAvailability: NSKeyValueObservation?
    private let loginMessage = NSTextField(wrappingLabelWithString: L("settings.launchManually"))
    private let loginSettings = NSButton(title: L("settings.openSystemSettings"), target: nil, action: nil)
    private let storageMessage = NSTextField(wrappingLabelWithString: "")
    private let mcpClient = NSPopUpButton(frame: .zero, pullsDown: false)
    private var mcpClients: [InkflitMCP.Client] = []
    private let mcpConfiguration = NSTextField(wrappingLabelWithString: "")
    private let mcpCopy = NSButton()
    private var mcpPasteboard = NSPasteboard.general
    private let backupMode = NSPopUpButton(frame: .zero, pullsDown: false)
    private let backupCount = NSTextField(string: String(NoteFiles.defaultBackupLimit))
    private let backupMessage = NSTextField(wrappingLabelWithString: L("settings.automaticBackupsHint"))
    var restoreNote: ((URL, Data) -> Void)?
    var currentNoteID: (() -> String?)?
    private var recoveryBrowser: RecoveryBrowser?
#if INKFLIT_NATIVE_TEST
    var testRecoveryBrowser: RecoveryBrowser? { recoveryBrowser }
#endif
    var loadSnippets: (() throws -> [UserSnippet])?
    var saveSnippets: (([UserSnippet]) -> String?)?
    var loadPlaceholders: ((@escaping ([[String: Any]]) -> Void) -> Void)? {
        didSet { snippetsEditor.loadPlaceholders = loadPlaceholders }
    }
    var loadSnippetControls: ((@escaping ([SnippetControl]) -> Void) -> Void)? {
        didSet { snippetsEditor.loadControls = loadSnippetControls }
    }
    var snippetPreferencesChanged: (() -> Void)? {
        didSet { snippetsEditor.preferencesChanged = snippetPreferencesChanged }
    }
    func refreshSnippetPlaceholders() { snippetsEditor.refreshPlaceholders() }
    private let snippetsEditor = SnippetsEditor()
    private var snippetsLoaded = false
    enum Tab: Int, CaseIterable {
        case general, appearance, edit, snippets, data, mcp, about

        var item: SettingsSidebar.Item {
            switch self {
            case .general: return .init(title: L("settings.general"), symbol: "gearshape")
            case .appearance: return .init(title: L("settings.appearance"), symbol: "circle.lefthalf.filled")
            case .edit: return .init(title: L("app.edit"), symbol: "square.and.pencil")
            case .snippets: return .init(title: L("settings.snippets"), symbol: "text.badge.plus")
            case .data: return .init(title: L("settings.data"), symbol: "externaldrive")
            case .mcp: return .init(title: "MCP", symbol: "terminal")
            case .about: return .init(title: L("settings.about"), symbol: "info.circle")
            }
        }
    }
    var rebuildIndex: (() -> String?)?
    var generateOnboarding: ((@escaping (String?) -> Void) -> Void)?
    private let onboardingButton = NSButton(title: L("settings.restoreGuideNotes"), target: nil, action: nil)
    private let helpButton = NSButton(title: L("settings.openHelp"), target: nil, action: nil)
    private let aboutVersion = NSTextField(labelWithString: "")
    private let vimSwitch = OrangeSwitch(frame: .zero)
    private let vimDoubleEscapeSwitch = OrangeSwitch(frame: .zero)
    private let vimClipboardSwitch = OrangeSwitch(frame: .zero)
    private let indentation = NSPopUpButton(frame: .zero, pullsDown: false)
    private let codeLineNumbersSwitch = OrangeSwitch(frame: .zero)
    private let relativeCodeLineNumbersSwitch = OrangeSwitch(frame: .zero)
    private var relativeCodeLineNumbersSection: NSView?
    private let resetWindowSizeButton = NSButton(title: L("settings.reset"), target: nil, action: nil)
    private let editorFontPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let editorSizePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let languagePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    var languageChanged: (() -> Void)?
    private let tabs = NSTabView()
    private let sidebar = SettingsSidebar(items: Tab.allCases.map(\.item))
    private let pageTitle = NSTextField(labelWithString: "")
    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private var tabHistory: [Tab] = [.general]
    private var tabHistoryIndex = 0
    private let themePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let setColorTheme: (String) -> Void
    private var sectionSymbols: [NSImageView] = []
    private let getTypography: () -> EditorTypography
    private let setTypography: (EditorTypography) -> Void
    private let resetWindowSize: () -> Void
    private let getVimEnabled: () -> Bool
    private let setVimEnabled: (Bool) -> Void
    private let getVimDoubleEscape: () -> Bool
    private let setVimDoubleEscape: (Bool) -> Void
    private let getVimClipboardSync: () -> Bool
    private let setVimClipboardSync: (Bool) -> Void
    private let getIndentation: () -> String
    private let setIndentation: (String) -> Void
    private let getCodeLineNumbers: () -> CodeLineNumberPreferences
    private let setCodeLineNumbers: (CodeLineNumberPreferences) -> Void
    private let getStorage: () -> String
    private let changeStorage: (URL, @escaping (String?) -> Void) -> Void
    private var helpWindow: NSWindowController?
    private let helpLinks = HelpLinks()
    private let getShortcut: () -> String
    private let saveShortcut: (UInt32, UInt32) -> String?
    private let clearShortcut: () -> Void
    private let resetShortcut: () -> String?
    private let loginStatus: () -> SMAppService.Status
    private let setLogin: (Bool) -> String?

    init(
        getShortcut: @escaping () -> String, saveShortcut: @escaping (UInt32, UInt32) -> String?,
        clearShortcut: @escaping () -> Void, resetShortcut: @escaping () -> String?,
        getStorage: @escaping () -> String, changeStorage: @escaping (URL, @escaping (String?) -> Void) -> Void,
        getVimEnabled: @escaping () -> Bool, setVimEnabled: @escaping (Bool) -> Void,
        getVimDoubleEscape: @escaping () -> Bool, setVimDoubleEscape: @escaping (Bool) -> Void,
        getVimClipboardSync: @escaping () -> Bool, setVimClipboardSync: @escaping (Bool) -> Void,
        getIndentation: @escaping () -> String, setIndentation: @escaping (String) -> Void,
        getCodeLineNumbers: @escaping () -> CodeLineNumberPreferences, setCodeLineNumbers: @escaping (CodeLineNumberPreferences) -> Void,
        setColorTheme: @escaping (String) -> Void,
        getTypography: @escaping () -> EditorTypography, setTypography: @escaping (EditorTypography) -> Void,
        resetWindowSize: @escaping () -> Void,
        loginStatus: @escaping () -> SMAppService.Status, setLogin: @escaping (Bool) -> String?,
        updater: SPUUpdater?
    ) {
        self.getShortcut = getShortcut; self.saveShortcut = saveShortcut; self.clearShortcut = clearShortcut
        self.resetShortcut = resetShortcut; self.loginStatus = loginStatus; self.setLogin = setLogin
        self.getStorage = getStorage; self.changeStorage = changeStorage
        self.getVimEnabled = getVimEnabled; self.setVimEnabled = setVimEnabled
        self.getVimDoubleEscape = getVimDoubleEscape; self.setVimDoubleEscape = setVimDoubleEscape
        self.getVimClipboardSync = getVimClipboardSync; self.setVimClipboardSync = setVimClipboardSync
        self.getIndentation = getIndentation; self.setIndentation = setIndentation
        self.getCodeLineNumbers = getCodeLineNumbers; self.setCodeLineNumbers = setCodeLineNumbers
        self.setColorTheme = setColorTheme
        self.getTypography = getTypography; self.setTypography = setTypography; self.resetWindowSize = resetWindowSize
        self.updater = updater
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 784, height: 576),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        window.contentMinSize = NSSize(width: 736, height: 464)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.title = L("settings.windowTitle"); window.isReleasedWhenClosed = false; window.center()
        super.init(window: window)
        window.shortcutField = shortcut
        buildUI(window)
        updateAvailability = updater?.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            self?.checkForUpdatesButton.isEnabled = updater.canCheckForUpdates
        }
        shortcut.onCapture = { [weak self] code, mods in
            guard let self else { return L("error.settingsUnavailable") }
            let error = self.saveShortcut(code, mods)
            if error == nil { self.shortcut.displayValue = self.getShortcut() }
            return error
        }
        shortcut.onCancel = { [weak self] in self?.shortcutMessage.stringValue = L("settings.shortcutCancelled") }
        shortcut.onMessage = { [weak self] in self?.shortcutMessage.stringValue = $0 }
        NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: window)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    deinit { NotificationCenter.default.removeObserver(self) }
    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text); field.font = .systemFont(ofSize: size, weight: weight); field.textColor = color; return field
    }
    private func section(_ title: String, icon: String, detail: String, controls: NSView? = nil, message: NSTextField? = nil) -> NSView {
        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.maximumNumberOfLines = 2
        let subtitle = NSTextField(wrappingLabelWithString: detail); subtitle.font = .systemFont(ofSize: 12); subtitle.textColor = .secondaryLabelColor
        subtitle.maximumNumberOfLines = 2
        let textStack = NSStackView(views: [heading, subtitle]); textStack.orientation = .vertical; textStack.alignment = .leading; textStack.spacing = 2
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        for field in [heading, subtitle] { field.widthAnchor.constraint(equalTo: textStack.widthAnchor).isActive = true }
        let symbol = NSImageView(); symbol.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        symbol.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        symbol.contentTintColor = EditorColorTheme.current.accent
        sectionSymbols.append(symbol)
        symbol.imageScaling = .scaleProportionallyDown; symbol.setAccessibilityElement(false)
        symbol.widthAnchor.constraint(equalToConstant: 24).isActive = true; symbol.heightAnchor.constraint(equalToConstant: 24).isActive = true
        let summary = NSStackView(views: [symbol, textStack])
        summary.alignment = .centerY
        summary.spacing = 12
        let row = NSStackView()
        row.alignment = .centerY
        row.spacing = 12
        if let controls {
            row.distribution = .gravityAreas
            row.addView(summary, in: .leading)
            row.addView(controls, in: .trailing)
            controls.setContentHuggingPriority(.required, for: .horizontal)
        } else {
            row.addArrangedSubview(summary)
        }
        let container = NSView(); row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16)
        ])
        if let message {
            message.font = .systemFont(ofSize: 12); message.textColor = .secondaryLabelColor
            message.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(message)
            NSLayoutConstraint.activate([
                message.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 4), message.leadingAnchor.constraint(equalTo: textStack.leadingAnchor),
                message.trailingAnchor.constraint(equalTo: row.trailingAnchor), message.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12)
            ])
        } else {
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12).isActive = true
        }
        return container
    }
    private func group(_ title: String?, _ sections: [NSView]) -> NSView {
        let card = NSBox()
        card.boxType = .custom
        card.borderWidth = 0
        card.cornerRadius = 12
        card.contentViewMargins = .zero
        card.fillColor = NSColor.labelColor.withAlphaComponent(0.045)
        let content = NSView()
        card.contentView = content
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .centerX
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: content.leadingAnchor), rows.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rows.topAnchor.constraint(equalTo: content.topAnchor), rows.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        for (index, section) in sections.enumerated() {
            if index > 0 {
                let divider = NSBox()
                divider.boxType = .separator
                rows.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -32).isActive = true
            }
            rows.addArrangedSubview(section)
            section.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }
        guard let title else { return card }
        let heading = label(title, size: 14, weight: .semibold)
        let group = NSStackView(views: [heading, card])
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 8
        card.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
        return group
    }

    private func page(_ sections: [NSView]) -> NSView {
        let page = SettingsPage()
        let stack = NSStackView(views: sections)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 24; stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: page.topAnchor, constant: 20), stack.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 24), stack.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -24)])
        for section in sections { section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        let scroll = NSScrollView()
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.documentView = page
        page.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            page.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            page.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -24)
        ])
        return scroll
    }
    private func buildUI(_ window: SettingsWindow) {
        let clear = NSButton(title: L("settings.clear"), target: self, action: #selector(clearPressed)); clear.bezelStyle = .rounded; clear.setAccessibilityLabel(L("settings.clearGlobalShortcut"))
        let reset = NSButton(title: L("settings.reset"), target: self, action: #selector(resetPressed)); reset.bezelStyle = .rounded
        shortcut.widthAnchor.constraint(greaterThanOrEqualToConstant: 112).isActive = true
        let shortcutControls = NSStackView(views: [shortcut, clear, reset]); shortcutControls.orientation = .horizontal; shortcutControls.alignment = .centerY; shortcutControls.spacing = 4
        let shortcutSection = section(L("settings.globalShortcut"), icon: "keyboard", detail: L("settings.globalShortcutDetail"), controls: shortcutControls, message: shortcutMessage)
        loginSwitch.target = self; loginSwitch.action = #selector(loginChanged); loginSwitch.setAccessibilityLabel(L("settings.launchAtLogin"))
        loginSettings.target = self; loginSettings.action = #selector(openLoginSettings); loginSettings.bezelStyle = .rounded; loginSettings.isHidden = true
        let loginControls = NSStackView(views: [loginSettings, loginSwitch]); loginControls.orientation = .horizontal; loginControls.alignment = .centerY; loginControls.spacing = 8
        let loginSection = section(L("settings.launchAtLogin"), icon: "power", detail: L("settings.launchAtLoginDetail"), controls: loginControls, message: loginMessage)
        updateSwitch.target = self
        updateSwitch.action = #selector(automaticUpdatesChanged)
        updateSwitch.setAccessibilityLabel(L("settings.automaticUpdateChecks"))
        checkForUpdatesButton.target = self
        checkForUpdatesButton.action = #selector(checkForUpdates)
        checkForUpdatesButton.bezelStyle = .rounded
        checkForUpdatesButton.isEnabled = false
        let updateControls = NSStackView(views: [checkForUpdatesButton, updateSwitch])
        updateControls.orientation = .horizontal; updateControls.alignment = .centerY; updateControls.spacing = 8
        let updateSection = section(L("settings.automaticUpdateChecks"), icon: "arrow.clockwise", detail: L("settings.automaticUpdateChecksDetail"), controls: updateControls)
        let chooseStorage = NSButton(title: L("settings.chooseFolder"), target: self, action: #selector(chooseStoragePressed)); chooseStorage.bezelStyle = .rounded
        storageMessage.lineBreakMode = .byTruncatingMiddle; storageMessage.maximumNumberOfLines = 1
        let storageSection = section(L("settings.notesLocation"), icon: "folder", detail: L("settings.notesLocationDetail"), controls: chooseStorage, message: storageMessage)
        for (title, value) in [(L("settings.off"), "off"), (L("settings.backupLimited"), "limited"), (L("settings.backupUnlimited"), "unlimited")] { backupMode.addItem(withTitle: title); backupMode.lastItem?.representedObject = value }
        backupMode.target = self; backupMode.action = #selector(backupChanged)
        backupCount.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let countFormatter = NumberFormatter(); countFormatter.numberStyle = .decimal; countFormatter.minimum = 1; countFormatter.maximum = 1000000; countFormatter.allowsFloats = false
        backupCount.formatter = countFormatter; backupCount.target = self; backupCount.action = #selector(backupChanged)
        backupCount.delegate = self
        backupCount.setAccessibilityLabel(L("settings.backupVersionCount"))
        let backupControls = NSStackView(views: [backupMode, backupCount]); backupControls.orientation = .horizontal; backupControls.spacing = 6
        let backupSection = section(L("settings.automaticBackups"), icon: "clock.arrow.circlepath", detail: L("settings.automaticBackupsDetail"), controls: backupControls, message: backupMessage)
        let restoreBackup = NSButton(title: L("settings.restorePreviousVersion"), target: self, action: #selector(restoreBackupPressed)); restoreBackup.bezelStyle = .rounded
        let historySection = section(L("settings.previousVersions"), icon: "clock", detail: L("settings.previousVersionsDetail"), controls: restoreBackup, message: NSTextField(wrappingLabelWithString: L("settings.previousVersionsHint")))
        let restore = NSButton(title: L("settings.restoreDeletedNote"), target: self, action: #selector(restorePressed)); restore.bezelStyle = .rounded
        let trashSection = section(L("settings.trash"), icon: "trash", detail: L("settings.trashDetail"), controls: restore, message: NSTextField(wrappingLabelWithString: L("settings.trashHint")))
        let rebuild = NSButton(title: L("settings.rebuildIndex"), target: self, action: #selector(rebuildPressed)); rebuild.bezelStyle = .rounded
        let rebuildSection = section(L("settings.indexRecovery"), icon: "wrench.and.screwdriver", detail: L("settings.indexRecoveryDetail"), controls: rebuild, message: NSTextField(wrappingLabelWithString: L("settings.indexRecoveryHint")))
        vimSwitch.target = self; vimSwitch.action = #selector(vimChanged); vimSwitch.setAccessibilityLabel(L("settings.vimMode"))
        let vimSection = section(L("settings.vimMode"), icon: "keyboard", detail: L("settings.vimModeDetail"), controls: vimSwitch, message: NSTextField(wrappingLabelWithString: L("settings.vimModeHint")))
        vimDoubleEscapeSwitch.target = self; vimDoubleEscapeSwitch.action = #selector(vimDoubleEscapeChanged)
        vimDoubleEscapeSwitch.setAccessibilityLabel(L("settings.vimDoubleEscape"))
        let vimEscapeSection = section(L("settings.vimDoubleEscape"), icon: "escape", detail: L("settings.vimDoubleEscapeDetail"), controls: vimDoubleEscapeSwitch)
        vimClipboardSwitch.target = self; vimClipboardSwitch.action = #selector(vimClipboardChanged)
        vimClipboardSwitch.setAccessibilityLabel(L("settings.vimClipboardSync"))
        let vimClipboardSection = section(L("settings.vimClipboardSync"), icon: "clipboard", detail: L("settings.vimClipboardSyncDetail"), controls: vimClipboardSwitch)
        for (title, value) in [(L("settings.indentTwoSpaces"), "spaces2"), (L("settings.indentFourSpaces"), "spaces4"), ("Tab", "tabs")] {
            indentation.addItem(withTitle: title); indentation.lastItem?.representedObject = value
        }
        indentation.target = self; indentation.action = #selector(indentationChanged); indentation.setAccessibilityLabel(L("settings.codeIndentation"))
        let indentMessage = NSTextField(wrappingLabelWithString: L("settings.codeIndentationHint"))
        let indentSection = section(L("settings.codeIndentation"), icon: "increase.indent", detail: L("settings.codeIndentationDetail"), controls: indentation, message: indentMessage)
        let codeLineNumbersTitle = L("settings.codeLineNumbers")
        codeLineNumbersSwitch.target = self; codeLineNumbersSwitch.action = #selector(codeLineNumbersChanged)
        codeLineNumbersSwitch.setAccessibilityLabel(codeLineNumbersTitle)
        let codeLineNumbers = section(codeLineNumbersTitle, icon: "list.number",
                                      detail: L("settings.codeLineNumbersDetail"), controls: codeLineNumbersSwitch)
        let relativeLineNumbersTitle = L("settings.relativeCodeLineNumbers")
        relativeCodeLineNumbersSwitch.target = self; relativeCodeLineNumbersSwitch.action = #selector(codeLineNumbersChanged)
        relativeCodeLineNumbersSwitch.setAccessibilityLabel(relativeLineNumbersTitle)
        let relativeLineNumbers = section(relativeLineNumbersTitle, icon: "arrow.up.arrow.down",
                                          detail: L("settings.relativeCodeLineNumbersDetail"), controls: relativeCodeLineNumbersSwitch)
        relativeCodeLineNumbersSection = relativeLineNumbers
        themePicker.menu?.autoenablesItems = false
        for (mode, title) in [("light", L("settings.lightThemes")), ("dark", L("settings.darkThemes"))] {
            themePicker.addItem(withTitle: title)
            themePicker.lastItem?.isEnabled = false
            for theme in EditorColorTheme.all where theme.appearance == mode {
                themePicker.addItem(withTitle: theme.name)
                themePicker.lastItem?.representedObject = theme.id
            }
        }
        themePicker.target = self; themePicker.action = #selector(themeChanged)
        themePicker.setAccessibilityLabel(L("settings.editorTheme"))
        let themeSection = section(L("settings.editorTheme"), icon: "paintpalette", detail: L("settings.editorThemeDetail"), controls: themePicker)
        let typographySection = section(L("settings.editorTypography"), icon: "textformat.size", detail: L("settings.editorTypographyDetail"), controls: typographyControls())
        resetWindowSizeButton.bezelStyle = .rounded
        resetWindowSizeButton.target = self; resetWindowSizeButton.action = #selector(resetWindowSizePressed)
        resetWindowSizeButton.setAccessibilityLabel(L("settings.resetWindowSize"))
        let sizeSection = section(L("settings.windowSize"), icon: "arrow.up.left.and.arrow.down.right", detail: L("settings.windowSizeDetail"), controls: resetWindowSizeButton)
        tabs.tabViewType = .noTabsNoBorder
        for (title, value) in [(L("settings.languageSystem"), "system"), ("English", "en"), ("简体中文", "zh-Hans"), ("繁體中文", "zh-Hant"), ("日本語", "ja")] {
            languagePicker.addItem(withTitle: title); languagePicker.lastItem?.representedObject = value
        }
        languagePicker.target = self; languagePicker.action = #selector(changeLanguage)
        languagePicker.setAccessibilityLabel(L("settings.language"))
        let languageSection = section(L("settings.language"), icon: "globe", detail: L("settings.languageDetail"), controls: languagePicker, message: NSTextField(wrappingLabelWithString: L("settings.languageHint")))
        snippetsEditor.save = { [weak self] snippets in self?.saveSnippets?(snippets) }
        let snippetsSection = section(L("settings.snippets"), icon: "text.badge.plus", detail: L("settings.snippetsDetail"),
                                      message: NSTextField(wrappingLabelWithString: L("settings.snippetsHint")))
        let pages: [(Tab, NSView)] = [
            (.general, page([group(L("settings.groupApp"), [loginSection, updateSection]),
                             group(L("settings.groupPreferences"), [languageSection, shortcutSection])])),
            (.appearance, page([group(nil, [themeSection, typographySection, sizeSection])])),
            (.edit, page([group("Vim", [vimSection, vimEscapeSection, vimClipboardSection]),
                          group(L("settings.groupCodeEditing"), [indentSection, codeLineNumbers, relativeLineNumbers])])),
            (.snippets, page([group(nil, [snippetsSection]), snippetsEditor])),
            (.data, page([group(nil, [storageSection]), group(L("settings.groupRecovery"), [backupSection, historySection, trashSection, rebuildSection])])),
            (.mcp, mcpPage()),
            (.about, aboutPage()),
        ]
        for (tab, content) in pages {
            precondition(tab.rawValue == tabs.numberOfTabViewItems, "tabs must be added in Tab order")
            let item = NSTabViewItem(identifier: tab.rawValue)
            item.label = tab.item.title
            item.view = content
            tabs.addTabViewItem(item)
        }
        buildNavigation(in: window)
    }

    private func mcpPage() -> NSView {
        mcpClient.setAccessibilityLabel(L("mcp.client"))
        mcpClient.target = self
        mcpClient.action = #selector(updateMCPConfiguration)
        NotificationCenter.default.addObserver(self, selector: #selector(detectMCPClients),
                                               name: NSPopUpButton.willPopUpNotification, object: mcpClient)
        mcpCopy.bezelStyle = .rounded
        mcpCopy.imagePosition = .imageOnly
        mcpCopy.target = self
        mcpCopy.action = #selector(copyMCPConfigurationPressed)
        mcpCopy.setAccessibilityLabel(L("mcp.copy"))
        let controls = NSStackView(views: [mcpClient, mcpCopy])
        let connection = section(L("mcp.connection"), icon: "terminal", detail: L("mcp.connectionDetail"),
                                 controls: controls, message: mcpConfiguration)
        let names = InkflitMCP.toolNames
        let toolList = NSTextField(wrappingLabelWithString: names.joined(separator: ", "))
        let tools = section(String(format: L("mcp.tools"), names.count), icon: "wrench.and.screwdriver",
                            detail: L("mcp.toolsDetail"), message: toolList)
        for field in [mcpConfiguration, toolList] {
            field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            field.textColor = .labelColor
            field.isSelectable = true
        }
        mcpConfiguration.lineBreakMode = .byCharWrapping
        return page([group(nil, [connection]), group(nil, [tools])])
    }

    @objc private func detectMCPClients() {
        let codexApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
        setMCPClients(InkflitMCP.Client.installed(in: InkflitMCP.Client.searchDirectories(), codexApp: codexApp))
    }

    private func setMCPClients(_ clients: [InkflitMCP.Client]) {
        guard clients != mcpClients else { return }
        let previous = mcpClient.titleOfSelectedItem
        mcpClients = clients
        mcpClient.removeAllItems()
        mcpClient.addItems(withTitles: clients.map(\.title))
        if let previous {
            mcpClient.selectItem(withTitle: mcpClient.item(withTitle: previous) == nil ? InkflitMCP.Client.json.title : previous)
        }
        updateMCPConfiguration()
    }

    @objc private func updateMCPConfiguration() {
        let index = mcpClient.indexOfSelectedItem
        guard mcpClients.indices.contains(index) else { return }
        let client = mcpClients[index]
        let path = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
        mcpConfiguration.stringValue = client.configuration(executable: path)
        mcpCopy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        mcpCopy.toolTip = L("mcp.copy")
    }

    @objc private func copyMCPConfigurationPressed() {
        mcpPasteboard.clearContents()
        if mcpPasteboard.setString(mcpConfiguration.stringValue, forType: .string) {
            mcpCopy.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
            mcpCopy.toolTip = L("toast.copied")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.mcpCopy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                self?.mcpCopy.toolTip = L("mcp.copy")
            }
        }
    }

    private func buildNavigation(in window: SettingsWindow) {
        guard let root = window.contentView else { return }
        sidebar.onSelect = { [weak self] index in
            if let tab = Tab(rawValue: index) { self?.select(tab) }
        }
        configureNavigationButton(backButton, icon: "chevron.left", title: L("settings.navigationBack"),
                                  action: #selector(goBack), shortcut: "[")
        configureNavigationButton(forwardButton, icon: "chevron.right", title: L("settings.navigationForward"),
                                  action: #selector(goForward), shortcut: "]")
        pageTitle.font = .systemFont(ofSize: 24, weight: .semibold)
        let titleRow = NSStackView(views: [backButton, forwardButton, pageTitle])
        titleRow.alignment = .centerY
        titleRow.spacing = 4
        titleRow.setCustomSpacing(12, after: forwardButton)

        let divider = NSBox()
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.contentViewMargins = .zero
        divider.fillColor = .separatorColor
        let headerLine = NSBox()
        headerLine.boxType = .separator
        for view in [sidebar, divider, titleRow, headerLine, tabs] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor), sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 168),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor), divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: root.topAnchor), divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            titleRow.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 24),
            titleRow.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            titleRow.heightAnchor.constraint(equalToConstant: 36),
            titleRow.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
            headerLine.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 8),
            headerLine.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            headerLine.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            tabs.topAnchor.constraint(equalTo: headerLine.bottomAnchor),
            tabs.leadingAnchor.constraint(equalTo: divider.trailingAnchor), tabs.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabs.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        window.initialFirstResponder = nil
        displaySelectedTab()
    }

    private func configureNavigationButton(_ button: NSButton, icon: String, title: String, action: Selector, shortcut: String) {
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.keyEquivalent = shortcut
        button.keyEquivalentModifierMask = .command
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
    }
    private func aboutPage() -> NSView {
        let page = NSView()
        let icon = NSImageView()
        icon.image = Bundle.main.url(forResource: "Inkflit", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: 104).isActive = true
        icon.heightAnchor.constraint(equalTo: icon.widthAnchor).isActive = true

        let title = label("Inkflit", size: 26, weight: .semibold)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        aboutVersion.stringValue = String(format: L("settings.aboutVersion"), version)
        aboutVersion.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        aboutVersion.textColor = .secondaryLabelColor
        aboutVersion.isSelectable = true
        let tagline = label(L("settings.aboutTagline"), size: 13)

        onboardingButton.target = self
        onboardingButton.action = #selector(onboardingPressed)
        onboardingButton.bezelStyle = .rounded
        onboardingButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        onboardingButton.imagePosition = .imageLeading
        helpButton.target = self
        helpButton.action = #selector(openHelp)
        helpButton.bezelStyle = .rounded
        helpButton.image = NSImage(systemSymbolName: "book", accessibilityDescription: nil)
        helpButton.imagePosition = .imageLeading
        let actions = NSStackView(views: [onboardingButton, helpButton])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 8

        let divider = NSBox()
        divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 248).isActive = true
        let copyright = label("© 2026 phpz.org", size: 11, color: .secondaryLabelColor)
        let content = NSStackView(views: [icon, title, aboutVersion, tagline, actions, divider, copyright])
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 6
        content.setCustomSpacing(12, after: aboutVersion)
        content.setCustomSpacing(24, after: tagline)
        content.setCustomSpacing(20, after: actions)
        content.setCustomSpacing(12, after: divider)
        content.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(content)
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: page.centerYAnchor)
        ])
        return page
    }
    private func typographyControls() -> NSView {
        editorFontPicker.addItem(withTitle: L("settings.editorFontDefault"))
        editorFontPicker.lastItem?.representedObject = ""
        for family in EditorTypography.families {
            editorFontPicker.addItem(withTitle: family)
            editorFontPicker.lastItem?.representedObject = family
        }
        for size in EditorTypography.sizes {
            editorSizePicker.addItem(withTitle: "\(size) pt")
            editorSizePicker.lastItem?.representedObject = size
        }
        editorFontPicker.setAccessibilityLabel(L("settings.editorFont"))
        editorSizePicker.setAccessibilityLabel(L("settings.editorFontSize"))
        for picker in [editorFontPicker, editorSizePicker] {
            picker.target = self; picker.action = #selector(typographyChanged)
        }
        editorFontPicker.widthAnchor.constraint(equalToConstant: 174).isActive = true
        editorSizePicker.widthAnchor.constraint(equalToConstant: 74).isActive = true
        let controls = NSStackView(views: [editorFontPicker, editorSizePicker]); controls.orientation = .horizontal; controls.spacing = 8; controls.alignment = .centerY
        return controls
    }
    @objc private func windowBecameKey() {
        if tabHistory[tabHistoryIndex] == .mcp { detectMCPClients() }
        refresh()
    }
    func refresh() {
        if let index = languagePicker.itemArray.firstIndex(where: { ($0.representedObject as? String) == Localization.preference }) { languagePicker.selectItem(at: index) }
        shortcut.displayValue = getShortcut()
        vimSwitch.state = getVimEnabled() ? .on : .off
        vimDoubleEscapeSwitch.state = getVimDoubleEscape() ? .on : .off
        vimClipboardSwitch.state = getVimClipboardSync() ? .on : .off
        if let index = indentation.itemArray.firstIndex(where: { ($0.representedObject as? String) == getIndentation() }) { indentation.selectItem(at: index) }
        applyCodeLineNumberControls(getCodeLineNumbers())
        refreshTheme()
        let typography = getTypography()
        editorFontPicker.selectItem(at: editorFontPicker.indexOfItem(withRepresentedObject: typography.family))
        editorSizePicker.selectItem(at: typography.size - EditorTypography.sizes.lowerBound)
        let storagePath = URL(fileURLWithPath: getStorage()).deletingLastPathComponent().path
        storageMessage.stringValue = storagePath; storageMessage.toolTip = storagePath
        let defaults = UserDefaults.standard, limit = NoteFiles.backupVersionLimit(defaults)
        let mode = limit == 0 ? "off" : limit < 0 ? "unlimited" : "limited"
        if let index = backupMode.itemArray.firstIndex(where: { ($0.representedObject as? String) == mode }) { backupMode.selectItem(at: index) }
        backupCount.integerValue = limit > 0 ? limit : max(1, defaults.integer(forKey: "backupPreviousLimit"))
        backupCount.isEnabled = mode == "limited"
        let status = loginStatus()
        loginSwitch.state = status == .enabled || status == .requiresApproval ? .on : .off
        loginSwitch.setAccessibilityValue(loginSwitch.state == .on ? 1 : 0); loginSwitch.needsDisplay = true
        updateSwitch.isEnabled = updater != nil
        refreshUpdateSwitch()
        loginSettings.isHidden = status != .requiresApproval
        switch status {
        case .enabled: loginMessage.stringValue = L("settings.launchAtLoginOn")
        case .requiresApproval: loginMessage.stringValue = L("settings.launchAtLoginNeedsApproval")
        case .notFound: loginMessage.stringValue = L("settings.launchManually")
        default: loginMessage.stringValue = L("settings.launchManually")
        }
    }
    @objc private func clearPressed() { shortcut.recording = false; clearShortcut(); refresh(); shortcutMessage.stringValue = L("settings.globalShortcutCleared") }
    func recordGlobalShortcut() { shortcut.performClick(nil) }
    func addSnippet() { snippetsEditor.addSnippet() }
    func removeSnippet() { snippetsEditor.removeSnippetFromCommand() }
    func insertSnippetPlaceholder() { snippetsEditor.insertPlaceholderFromCommand() }
    @objc private func changeLanguage() {
        guard let value = languagePicker.selectedItem?.representedObject as? String, value == "system" || Localization.supported.contains(value) else { return }
        UserDefaults.standard.set(value, forKey: "language"); languageChanged?()
    }
    func select(_ tab: Tab) {
        guard tabHistory[tabHistoryIndex] != tab else { return }
        tabHistory.removeSubrange((tabHistoryIndex + 1)..<tabHistory.count)
        tabHistory.append(tab)
        tabHistoryIndex = tabHistory.count - 1
        displaySelectedTab()
    }
    @objc private func goBack() {
        guard tabHistoryIndex > 0 else { return }
        tabHistoryIndex -= 1
        displaySelectedTab()
    }
    @objc private func goForward() {
        guard tabHistoryIndex + 1 < tabHistory.count else { return }
        tabHistoryIndex += 1
        displaySelectedTab()
    }
    private func displaySelectedTab() {
        let tab = tabHistory[tabHistoryIndex]
        if tab == .mcp { detectMCPClients() }
        tabs.selectTabViewItem(at: tab.rawValue)
        sidebar.select(tab.rawValue)
        pageTitle.stringValue = tab.item.title
        backButton.isEnabled = tabHistoryIndex > 0
        forwardButton.isEnabled = tabHistoryIndex + 1 < tabHistory.count
    }
    /// Loads snippets.json into the editor; on the first show and after the
    /// notes folder changes, not on every refresh, so edits in progress stay.
    func reloadSnippets() {
        guard let loadSnippets else { return }
        snippetsLoaded = true
        do { snippetsEditor.load(try loadSnippets()) } catch { snippetsEditor.loadFailed(error.localizedDescription) }
    }
    @objc private func resetPressed() { shortcut.recording = false; let error = resetShortcut(); refresh(); shortcutMessage.stringValue = error ?? L("settings.defaultShortcutRestored") }
    @objc private func resetWindowSizePressed() { resetWindowSize() }
    @objc private func loginChanged() {
        let requested = loginSwitch.state == .on
        let error = setLogin(requested)
        refresh()
        if let error { loginMessage.stringValue = error }
    }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
    @objc private func checkForUpdates() { updater?.checkForUpdates() }
    @objc private func automaticUpdatesChanged() {
        updater?.automaticallyChecksForUpdates = updateSwitch.state == .on
        refreshUpdateSwitch()
    }
    private func refreshUpdateSwitch() {
        let enabled = updater?.automaticallyChecksForUpdates ?? false
        updateSwitch.state = enabled ? .on : .off
        updateSwitch.setAccessibilityValue(enabled ? 1 : 0)
        updateSwitch.needsDisplay = true
    }
    @objc private func vimChanged() { setVimEnabled(vimSwitch.state == .on) }
    @objc private func vimDoubleEscapeChanged() { setVimDoubleEscape(vimDoubleEscapeSwitch.state == .on) }
    @objc private func vimClipboardChanged() { setVimClipboardSync(vimClipboardSwitch.state == .on) }
    @objc private func indentationChanged() {
        guard let value = indentation.selectedItem?.representedObject as? String else { return }
        setIndentation(value)
    }
    @objc private func codeLineNumbersChanged() {
        let preferences = CodeLineNumberPreferences(enabled: codeLineNumbersSwitch.state == .on,
                                                     relative: relativeCodeLineNumbersSwitch.state == .on)
        setCodeLineNumbers(preferences)
        applyCodeLineNumberControls(preferences)
    }
    private func applyCodeLineNumberControls(_ preferences: CodeLineNumberPreferences) {
        codeLineNumbersSwitch.state = preferences.enabled ? .on : .off
        relativeCodeLineNumbersSwitch.state = preferences.relative ? .on : .off
        relativeCodeLineNumbersSwitch.isEnabled = preferences.enabled
        relativeCodeLineNumbersSection?.alphaValue = preferences.enabled ? 1 : 0.55
        for toggle in [codeLineNumbersSwitch, relativeCodeLineNumbersSwitch] {
            toggle.setAccessibilityValue(toggle.state == .on ? 1 : 0)
            toggle.needsDisplay = true
        }
    }
    func refreshTheme() {
        let theme = EditorColorTheme.current
        themePicker.selectItem(at: themePicker.indexOfItem(withRepresentedObject: theme.id))
        sidebar.layer?.backgroundColor = theme.paper.cgColor
        sidebar.accent = theme.accent
        sectionSymbols.forEach { $0.contentTintColor = theme.accent }
        for toggle in [loginSwitch, updateSwitch, vimSwitch, vimDoubleEscapeSwitch, vimClipboardSwitch, codeLineNumbersSwitch, relativeCodeLineNumbersSwitch] {
            toggle.accentColor = theme.accent
        }
        if let help = helpWindow?.window?.contentView as? WKWebView {
            help.callAsyncJavaScript("document.documentElement.dataset.editorTheme = id", arguments: ["id": theme.id],
                                     in: nil, in: .page, completionHandler: nil)
        }
    }

    @objc private func themeChanged() {
        guard let id = themePicker.selectedItem?.representedObject as? String else { return }
        setColorTheme(id)
    }

    @objc private func typographyChanged() {
        let typography = EditorTypography(family: editorFontPicker.selectedItem?.representedObject as? String ?? "",
                                          size: editorSizePicker.selectedItem?.representedObject as? Int ?? EditorTypography.defaultSize)
        setTypography(typography)
    }
    #if INKFLIT_NATIVE_TEST
    func testToggleCodeLineNumbers(relative: Bool = false) {
        (relative ? relativeCodeLineNumbersSwitch : codeLineNumbersSwitch).performClick(nil)
    }
    func testCodeLineNumberControls(enabled: Bool, relative: Bool) -> Bool {
        guard let section = relativeCodeLineNumbersSection else { return false }
        return (codeLineNumbersSwitch.state == .on) == enabled
            && (relativeCodeLineNumbersSwitch.state == .on) == relative
            && relativeCodeLineNumbersSwitch.isEnabled == enabled
            && (enabled ? section.alphaValue == 1 : section.alphaValue < 1)
    }
    func testSelectColorTheme(_ id: String) -> Bool {
        let index = themePicker.indexOfItem(withRepresentedObject: id)
        guard index >= 0 else { return false }
        themePicker.selectItem(at: index)
        return NSApp.sendAction(#selector(themeChanged), to: self, from: themePicker)
    }

    func testEditingControlsVisible() -> Bool {
        // A tab is laid out only while selected, so check each page on its own tab.
        let selected = tabHistory[tabHistoryIndex]
        defer { select(selected) }
        func fits(_ views: [NSView], on tab: Tab) -> Bool {
            select(tab); window?.contentView?.layoutSubtreeIfNeeded()
            guard let view = tabs.tabViewItem(at: tab.rawValue).view else { return false }
            let page = (view as? NSScrollView)?.documentView ?? view
            return views.allSatisfy { page.bounds.insetBy(dx: -1, dy: -1).contains($0.convert($0.bounds, to: page)) }
        }
        return fits([themePicker, editorFontPicker, editorSizePicker, resetWindowSizeButton], on: .appearance)
            && fits([vimSwitch, vimDoubleEscapeSwitch, vimClipboardSwitch, indentation, codeLineNumbersSwitch, relativeCodeLineNumbersSwitch], on: .edit)
    }
    func testResetWindowSize() { resetWindowSizeButton.performClick(nil) }
    func testToggleVim() { vimSwitch.performClick(nil) }
    func testToggleVimDoubleEscape() { vimDoubleEscapeSwitch.performClick(nil) }
    func testToggleVimClipboard() { vimClipboardSwitch.performClick(nil) }
    func testSnippetsEditor() -> SnippetsEditor { snippetsEditor }
    func testTabCount() -> Int { tabs.numberOfTabViewItems }
    func testMCPSettings(in directory: URL, expected: [InkflitMCP.Client], selected: String? = nil) -> Bool {
        guard tabs.selectedTabViewItem?.label == "MCP", let page = tabs.selectedTabViewItem?.view,
              let path = Bundle.main.executableURL?.path, mcpClient.itemTitles.last == "JSON" else { return false }
        setMCPClients(InkflitMCP.Client.installed(in: [directory]))
        guard mcpClients == expected, mcpClient.itemTitles == expected.map(\.title),
              selected == nil || mcpClient.titleOfSelectedItem == selected else { return false }
        let pasteboard = NSPasteboard.withUniqueName()
        mcpPasteboard = pasteboard
        defer { mcpPasteboard = .general; pasteboard.releaseGlobally() }
        for client in expected.reversed() {
            mcpClient.selectItem(withTitle: client.title)
            guard mcpClient.sendAction(mcpClient.action, to: mcpClient.target) else { return false }
            window?.contentView?.layoutSubtreeIfNeeded()
            let preview = mcpConfiguration.stringValue
            mcpCopy.performClick(nil)
            guard !preview.isEmpty, pasteboard.string(forType: .string) == preview,
                  [mcpClient, mcpCopy, mcpConfiguration].allSatisfy({ $0.isDescendant(of: page) && !$0.bounds.isEmpty })
            else { return false }
            if client == .json {
                guard let object = try? JSONSerialization.jsonObject(with: Data(preview.utf8)) as? [String: Any],
                      let servers = object["mcpServers"] as? [String: [String: Any]],
                      servers["inkflit"]?["command"] as? String == path,
                      servers["inkflit"]?["args"] as? [String] == ["--mcp"] else { return false }
            } else {
                let isCodex = client.title == "Codex"
                let cli = directory.appendingPathComponent(isCodex ? "codex" : "claude").path
                let quotedCLI = "'" + cli.replacingOccurrences(of: "'", with: "'\\''") + "'"
                let registration = isCodex ? "mcp add inkflit" : "mcp add --transport stdio --scope user inkflit"
                let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                guard preview == "\(quotedCLI) \(registration) -- \(quoted) --mcp" else { return false }
            }
        }
        return true
    }
    func testSettingsNavigation() -> Bool {
        func shows(_ tab: Tab) -> Bool {
            sidebar.selectedIndex == tab.rawValue
                && tabs.selectedTabViewItem === tabs.tabViewItem(at: tab.rawValue)
                && pageTitle.stringValue == tab.item.title
        }
        guard shows(.general), !backButton.isEnabled, !forwardButton.isEnabled else { return false }
        sidebar.select(Tab.appearance.rawValue)
        guard shows(.appearance), backButton.isEnabled, !forwardButton.isEnabled else { return false }
        select(.data)
        backButton.performClick(nil)
        guard shows(.appearance), forwardButton.isEnabled else { return false }
        forwardButton.performClick(nil)
        guard shows(.data), !forwardButton.isEnabled else { return false }
        backButton.performClick(nil)
        sidebar.select(Tab.edit.rawValue)
        return shows(.edit) && !forwardButton.isEnabled
    }
    func testVimSwitchState() -> Bool { vimSwitch.state == .on }
    func testSelectSettingsTab(_ index: Int) { if let tab = Tab(rawValue: index) { select(tab) } }
    func testAboutControls() -> Bool {
        select(.about)
        window?.contentView?.layoutSubtreeIfNeeded()
        let tab = tabs.tabViewItem(at: Tab.about.rawValue)
        guard tab.label == L("settings.about"), let page = tab.view,
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              aboutVersion.stringValue == String(format: L("settings.aboutVersion"), version),
              [aboutVersion, onboardingButton, helpButton].allSatisfy({ view in
                  view.isDescendant(of: page) && !view.bounds.isEmpty && page.bounds.contains(view.convert(view.bounds, to: page))
              }) else { return false }
        helpButton.performClick(nil)
        let opened = helpWindow?.window?.isVisible == true
        helpWindow?.close()
        window?.makeKeyAndOrderFront(nil)
        return opened
    }
    func testGenerateOnboarding() -> Bool {
        select(.about)
        guard let root = window?.contentView else { return false }
        root.layoutSubtreeIfNeeded()
        let rect = onboardingButton.convert(onboardingButton.bounds, to: root)
        guard onboardingButton.isEnabled, root.bounds.contains(rect) else { return false }
        onboardingButton.performClick(nil); return true
    }
    func testBackupControls() -> Bool {
        select(.data); window?.contentView?.layoutSubtreeIfNeeded()
        guard let view = tabs.tabViewItem(at: Tab.data.rawValue).view else { return false }
        let page = (view as? NSScrollView)?.documentView ?? view
        for (mode, expected) in [("off", 0), ("unlimited", -1), ("limited", 7)] {
            guard let index = backupMode.itemArray.firstIndex(where: { ($0.representedObject as? String) == mode }) else { return false }
            backupMode.selectItem(at: index); backupCount.integerValue = 7; backupChanged()
            guard UserDefaults.standard.integer(forKey: "backupVersionLimit") == expected else { return false }
        }
        func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? [] + view.subviews.flatMap(buttons) }
        let controls = buttons(page).filter { [L("settings.restorePreviousVersion"), L("settings.restoreDeletedNote"), L("settings.rebuildIndex")].contains($0.title) }
        return controls.count == 3 && controls.allSatisfy { page.bounds.contains($0.convert($0.bounds, to: page)) }
    }
    func testSelectLanguage(_ id: String) -> Bool {
        guard let index = languagePicker.itemArray.firstIndex(where: { ($0.representedObject as? String) == id }) else { return false }
        languagePicker.selectItem(at: index)
        return NSApp.sendAction(#selector(changeLanguage), to: self, from: languagePicker)
    }
    #endif
    @objc func chooseStoragePressed() {
        guard let window else { return }
        let panel = NSOpenPanel(); panel.title = L("settings.chooseNotesFolder"); panel.message = L("settings.notesLocationHint")
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false; panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: getStorage()).deletingLastPathComponent()
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self, let directory = panel.url else { return }
            self.changeStorage(directory) { [weak self] error in
                guard let self else { return }
                self.refresh()
                if let error { self.storageMessage.stringValue = error; self.storageMessage.toolTip = error }
            }
        }
    }
    @objc private func backupChanged() {
        let defaults = UserDefaults.standard, mode = backupMode.selectedItem?.representedObject as? String ?? "limited"
        let count = max(1, min(1_000_000, backupCount.integerValue))
        if mode == "limited" { defaults.set(count, forKey: "backupPreviousLimit") }
        defaults.set(mode == "off" ? 0 : mode == "unlimited" ? -1 : count, forKey: "backupVersionLimit")
        refresh()
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        if let field = notification.object as? NSTextField, field === backupCount { backupChanged() }
    }
    @objc func restorePressed() {
        browseRecovery(.trash)
    }
    @objc private func onboardingPressed() {
        guard let generateOnboarding else { return }
        onboardingButton.isEnabled = false
        generateOnboarding { [weak self] error in
            guard let self else { return }
            self.onboardingButton.isEnabled = true
            if let error, let window = self.window {
                let alert = NSAlert(); alert.messageText = L("error.createGuideNotes"); alert.informativeText = error
                alert.beginSheetModal(for: window)
            }
        }
    }
    @objc func restoreBackupPressed() {
        browseRecovery(.backups)
    }
    @objc func rebuildPressed() {
        guard let window else { return }
        let alert = NSAlert(); alert.messageText = L("settings.rebuildIndexTitle")
        alert.informativeText = L("settings.rebuildIndexMessage")
        alert.addButton(withTitle: L("settings.rebuildIndexConfirm")); alert.addButton(withTitle: L("app.cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            if let error = self.rebuildIndex?() { self.backupMessage.stringValue = error }
            else { self.backupMessage.stringValue = L("settings.indexRebuilt") }
        }
    }
    private func browseRecovery(_ source: RecoverySource) {
        guard let window, window.attachedSheet == nil, let restoreNote else { return }
        let root = URL(fileURLWithPath: getStorage()).deletingLastPathComponent()
        let browser = RecoveryBrowser(root: root, source: source, noteID: currentNoteID?(),
                                      currentOnly: false, restore: restoreNote)
        guard let sheet = browser.window else { return }
        recoveryBrowser = browser
        window.beginSheet(sheet) { [weak self] _ in self?.recoveryBrowser = nil }
    }
    // Entry points for the command palette.
    func openHelpWindow() { openHelp() }
    @objc private func openHelp() {
        // Set the initial language before WebKit paints the page.
        guard let page = Bundle.main.url(forResource: "Help", withExtension: "html"),
              var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else { NSSound.beep(); return }
        components.queryItems = [URLQueryItem(name: "lang", value: Localization.current),
                                 URLQueryItem(name: "theme", value: EditorColorTheme.current.id)]
        guard let url = components.url else { NSSound.beep(); return }
        if helpWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = L("settings.helpWindowTitle"); window.isReleasedWhenClosed = false; window.center()
            let web = WKWebView(frame: .zero)
            web.navigationDelegate = helpLinks
            window.contentView = web
            helpWindow = NSWindowController(window: window)
        }
        // Reload each time so the current language is picked up.
        (helpWindow?.window?.contentView as? WKWebView)?.loadFileURL(url, allowingReadAccessTo: page.deletingLastPathComponent())
        helpWindow?.showWindow(nil); helpWindow?.window?.makeKeyAndOrderFront(nil)
    }
    func show(previewing note: NSWindow) {
        (window as? SettingsWindow)?.previewWindow = note
        refresh()
        if !snippetsLoaded { reloadSnippets() }
        #if INKFLIT_NATIVE_TEST
        if let value = ProcessInfo.processInfo.environment["INKFLIT_TEST_TAB"], let index = Int(value), let tab = Tab(rawValue: index) { select(tab) }
        #endif
        showWindow(nil); NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
}

/// Opens web links from the help page in the default browser instead of the help window.
final class HelpLinks: NSObject, WKNavigationDelegate {

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url); decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
}

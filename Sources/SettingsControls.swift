import Cocoa
import Carbon

/// A compact switch with an app-colored on state and standard button behavior.
final class OrangeSwitch: NSButton {
    var accentColor = EditorColorTheme.current.accent { didSet { needsDisplay = true } }
    private var reportedState: NSControl.StateValue = .off
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setButtonType(.toggle); isBordered = false; title = ""
        setAccessibilityRole(NSAccessibility.Role(rawValue: "AXSwitch"))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func accessibilityValue() -> Any? { state == .on ? 1 : 0 }
    override var state: NSControl.StateValue { didSet { reportState() } }

    // AppKit can toggle the cell directly. Report before the action can
    // replace a table row, without posting twice for the same change.
    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        reportState()
        return super.sendAction(action, to: target)
    }
    private func reportState() {
        guard reportedState != state else { return }
        reportedState = state
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    override func keyDown(with event: NSEvent) {
        guard Int(event.keyCode) == kVK_Space,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        if isEnabled && !event.isARepeat { performClick(nil) }
    }

    override var intrinsicContentSize: NSSize {
        controlSize == .small ? NSSize(width: 36, height: 20) : NSSize(width: 50, height: 26)
    }
    override func draw(_ dirtyRect: NSRect) {
        // NSTableView can stretch a cell view across the entire column.
        let size = intrinsicContentSize
        let frame = NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                           width: size.width, height: size.height)
        let track = frame.insetBy(dx: 1, dy: controlSize == .small ? 1 : 2)
        (state == .on && isEnabled ? accentColor : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()
        let diameter = track.height - 4
        let x = state == .on ? track.maxX - diameter - 2 : track.minX + 2
        let knob = NSBezierPath(ovalIn: NSRect(x: x, y: track.minY + 2, width: diameter, height: diameter))
        NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.55).setFill()
        knob.fill()
        NSColor.black.withAlphaComponent(0.17).setStroke()
        knob.lineWidth = 0.75
        knob.stroke()
        if isEnabled && window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let focus = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: frame.height / 2, yRadius: frame.height / 2)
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
    #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    #endif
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

import Cocoa

// Use opaque sRGB surfaces for the contrast check and for drawing. System colors
// (including translucent secondaryLabelColor) resolve in the control's appearance.
extension NSColor {
    private var rgb: NSColor {
        usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    }

    private var luminance: CGFloat {
        func linear(_ component: CGFloat) -> CGFloat {
            let v = (min(1, max(0, component)) * 255).rounded() / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(redComponent) + 0.7152 * linear(greenComponent) + 0.0722 * linear(blueComponent)
    }

    func over(_ background: NSColor, opacity: CGFloat? = nil) -> NSColor {
        let fg = rgb, bg = background.rgb
        // Named and grayscale system colors need conversion before component access.
        let alpha = opacity ?? fg.alphaComponent
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a * alpha + b * (1 - alpha) }
        return NSColor(srgbRed: mix(fg.redComponent, bg.redComponent),
                       green: mix(fg.greenComponent, bg.greenComponent),
                       blue: mix(fg.blueComponent, bg.blueComponent), alpha: 1)
    }

    // Preserve the original color when possible. For badges the background
    // itself changes with each candidate, so check both colors together.
    func readable(on background: NSColor, minimum: CGFloat = 4.5, tint: CGFloat = 0) -> NSColor {
        let base = background.rgb
        let original = over(base)
        // At this luminance white and black have equal contrast.
        let endpoint: NSColor = base.luminance > sqrt(0.05 * 1.05) - 0.05 ? .black : .white
        for step in 0...32 {
            let color = endpoint.over(original, opacity: CGFloat(step) / 32)
            let a = color.luminance, b = color.over(base, opacity: tint).luminance
            if max(a, b) + 0.05 >= minimum * (min(a, b) + 0.05) { return color }
        }
        return endpoint
    }
}

// Keep AppKit's tracking, keyboard handling, accessibility and intrinsic sizes.
// The system can substitute a white label or desaturate a tinted bezel, so draw
// both sides of the selected color pair together, even in a non-key window.
private func drawSettingsTitle(_ title: String, font: NSFont?, color: NSColor, in rect: NSRect, image: NSImage? = nil) {
    let type = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
    let text = NSAttributedString(string: title, attributes: [.font: type, .foregroundColor: color])
    let size = text.size()
    let iconWidth = image == nil ? 0 : type.pointSize + 4
    let x = rect.midX - (size.width + iconWidth) / 2
    if let image {
        let icon = image.withSymbolConfiguration(.init(paletteColors: [color])) ?? image
        icon.draw(in: NSRect(x: x, y: rect.midY - type.pointSize / 2, width: type.pointSize, height: type.pointSize))
    }
    text.draw(at: NSPoint(x: x + iconWidth, y: rect.midY - size.height / 2))
}

final class SettingsToolPicker: NSSegmentedControl {
    private var theme = EditorColorTheme.current

    init(labels: [String]) {
        super.init(frame: .zero)
        trackingMode = .selectOne
        segmentDistribution = .fillEqually
        segmentCount = labels.count
        for (index, title) in labels.enumerated() { setLabel(title, forSegment: index) }
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { nil }

    func refreshTheme(_ theme: EditorColorTheme) {
        self.theme = theme
        selectedSegmentBezelColor = theme.accent
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = alignmentRect(forFrame: bounds)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: track, xRadius: 5, yRadius: 5).fill()
        for segment in 0..<segmentCount {
            let width = track.width / CGFloat(segmentCount)
            let frame = NSRect(x: track.minX + CGFloat(segment) * width, y: track.minY, width: width, height: track.height)
            if isSelected(forSegment: segment) {
                theme.accent.setFill()
                NSBezierPath(roundedRect: frame, xRadius: 5, yRadius: 5).fill()
            }
            let color = isSelected(forSegment: segment) ? theme.paper : NSColor.labelColor
            drawSettingsTitle(label(forSegment: segment) ?? "", font: font, color: color, in: frame)
        }
    }
}

final class SettingsAccentButton: NSButton {
    enum Kind { case primary, filter, failedFilter, link }
    private let kind: Kind
    private var theme = EditorColorTheme.current

    init(_ kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { nil }

    func refreshTheme(_ theme: EditorColorTheme) {
        self.theme = theme
        switch kind {
        case .primary: bezelColor = theme.accent
        case .link: contentTintColor = theme.accent
        case .filter, .failedFilter: break
        }
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if kind == .link && isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isEnabled, kind != .filter || state == .on || isHighlighted else {
            super.draw(dirtyRect)
            return
        }
        let rect = alignmentRect(forFrame: bounds)
        let color: NSColor
        if kind == .link {
            color = theme.accent.readable(on: .windowBackgroundColor)
        } else {
            let fill: NSColor
            if kind == .failedFilter && state == .off && !isHighlighted {
                fill = NSColor.systemRed.over(.windowBackgroundColor, opacity: 0.06)
                color = NSColor.systemRed.readable(on: fill)
            } else if kind == .failedFilter {
                fill = NSColor.systemRed.readable(on: .white)
                color = .white
            } else {
                fill = theme.accent
                color = theme.paper
            }
            fill.setFill()
            let shape = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
            shape.fill()
            if isHighlighted {
                color.withAlphaComponent(0.5).setStroke()
                shape.stroke()
            }
        }
        drawSettingsTitle(title, font: font, color: color, in: rect, image: image)
    }
}

protocol SettingsRowContent: NSView {
    func refresh(on background: NSColor)
}

final class SettingsRowLabel: NSTextField, SettingsRowContent {
    // Leave attributed titles (in particular the green Ready dot) intact.
    var normalColor: NSColor? { didSet { textColor = normalColor } }
    func refresh(on background: NSColor) {
        if let normalColor { textColor = normalColor.readable(on: background) }
    }
}

final class SettingsRow: NSTableRowView {
    var failed = false
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isSelected: Bool { didSet { if oldValue != isSelected { refreshTheme() } } }
    override var isEmphasized: Bool { didSet { if oldValue != isEmphasized { refreshTheme() } } }
    override var backgroundColor: NSColor { didSet { if oldValue != backgroundColor { refreshTheme() } } }

    private var surface: NSColor {
        let base = backgroundColor.over(.controlBackgroundColor)
        if failed { return NSColor.systemRed.over(base, opacity: isSelected ? 0.15 : 0.06) }
        guard isSelected else { return base }
        return EditorColorTheme.current.accent.over(base, opacity: isEmphasized ? 0.14 : 0.08)
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if failed && !isSelected { highlight() }
    }
    override func drawSelection(in dirtyRect: NSRect) { highlight() }

    private func highlight() {
        let fill = surface
        fill.setFill()
        bounds.fill()
        let stripe = failed ? NSColor.systemRed : EditorColorTheme.current.accent
        stripe.readable(on: fill, minimum: 3).setFill()
        NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        refresh([subview])
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshTheme()
    }

    func refreshTheme() {
        needsDisplay = true
        refresh(subviews)
    }

    private func refresh(_ views: [NSView]) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let fill = surface
            func update(_ view: NSView) {
                if let control = view as? OrangeSwitch {
                    control.accentColor = EditorColorTheme.current.accent
                } else if let content = view as? SettingsRowContent {
                    content.refresh(on: fill)
                } else if let cell = view as? NSTableCellView {
                    cell.subviews.forEach(update)
                }
            }
            views.forEach(update)
        }
    }
}

extension NSTableView {
    // Leave any edits, selection and scroll position intact during a theme change.
    func refreshSettingsRows() {
        enumerateAvailableRowViews { row, _ in (row as? SettingsRow)?.refreshTheme() }
    }
}

import Cocoa
import Carbon

/// One radio group. Only real swatches participate in focus and accessibility.
final class ThemeSwatchGrid: NSStackView {
    private static let columns = 3
    private var rows: [[ThemeSwatch]] = []
    private let select: (String) -> Void
    var swatches: [ThemeSwatch] { rows.flatMap { $0 } }

    var selectedThemeID: String {
        didSet {
            guard selectedThemeID != oldValue else { return }
            for swatch in swatches { swatch.isSelected = swatch.theme.id == selectedThemeID }
        }
    }

    init(select: @escaping (String) -> Void) {
        self.select = select
        selectedThemeID = EditorColorTheme.current.id
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 8
        for (mode, title) in [("light", L("settings.lightThemes")), ("dark", L("settings.darkThemes"))] {
            let themes = EditorColorTheme.all.filter { $0.appearance == mode }
            guard !themes.isEmpty else { continue }
            if let last = arrangedSubviews.last { setCustomSpacing(12, after: last) }
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 11, weight: .semibold)
            label.textColor = .secondaryLabelColor
            addArrangedSubview(label)

            for start in stride(from: 0, to: themes.count, by: Self.columns) {
                let cards = themes[start...].prefix(Self.columns).map { theme in
                    let card = ThemeSwatch(theme: theme, grid: self)
                    card.target = self
                    card.action = #selector(choose(_:))
                    return card
                }
                rows.append(cards)
                let row = NSStackView(views: cards)
                row.distribution = .fillEqually
                row.spacing = 10
                row.alignment = .centerY
                for _ in cards.count..<Self.columns {
                    let spacer = NSView()
                    spacer.setAccessibilityElement(false)
                    spacer.heightAnchor.constraint(equalToConstant: 1).isActive = true
                    row.addArrangedSubview(spacer)
                }
                addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(L("settings.editorTheme"))
        setAccessibilityChildren(swatches)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func choose(_ sender: ThemeSwatch) {
        select(sender.theme.id)
    }

    // Horizontal traversal follows reading order. Vertical traversal keeps the
    // visual column, clamping to the last real card in a short row.
    fileprivate func move(from card: ThemeSwatch, dx: Int, dy: Int) {
        guard let row = rows.firstIndex(where: { $0.contains(card) }),
              let column = rows[row].firstIndex(of: card) else { return }
        var r = row + dy, c = column + dx
        if c < 0 { r -= 1; c = Self.columns - 1 }
        else if dx > 0 && c >= rows[row].count { r += 1; c = 0 }
        guard rows.indices.contains(r) else { return }
        window?.makeFirstResponder(rows[r][min(c, rows[r].count - 1)])
    }
}

final class ThemeSwatch: NSButton {
    private static let selectedFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
    private static let normalFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    // Measure once in both weights so focus and selection never move a label.
    private static let nameWidth = EditorColorTheme.all.reduce(CGFloat.zero) { width, theme in
        let name = theme.name as NSString
        return max(width, ceil(name.size(withAttributes: [.font: selectedFont]).width),
                   ceil(name.size(withAttributes: [.font: normalFont]).width))
    }

    let theme: EditorColorTheme
    private weak var grid: ThemeSwatchGrid?
    private var hoverArea: NSTrackingArea?
    private var hovered = false { didSet { needsDisplay = true } }
    fileprivate var isSelected: Bool {
        didSet {
            guard oldValue != isSelected else { return }
            needsDisplay = true
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    init(theme: EditorColorTheme, grid: ThemeSwatchGrid) {
        self.theme = theme
        self.grid = grid
        isSelected = grid.selectedThemeID == theme.id
        super.init(frame: .zero)
        title = ""
        isBordered = false
        focusRingType = .exterior
        heightAnchor.constraint(equalToConstant: 64).isActive = true
        toolTip = theme.name
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(theme.name)
        setAccessibilityChildren([])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func accessibilityValue() -> Any? { isSelected ? 1 : 0 }
    override func accessibilityPerformPress() -> Bool { isEnabled && sendAction(action, to: target) }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        scrollToVisible(bounds.insetBy(dx: -5, dy: -5))
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch Int(event.keyCode) {
        case kVK_LeftArrow: grid?.move(from: self, dx: -1, dy: 0)
        case kVK_RightArrow: grid?.move(from: self, dx: 1, dy: 0)
        case kVK_UpArrow: grid?.move(from: self, dx: 0, dy: -1)
        case kVK_DownArrow: grid?.move(from: self, dx: 0, dy: 1)
        case kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter: performClick(nil)
        default: super.keyDown(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = theme.color("ink", fallback: .labelColor)
        let paper = theme.paper, accent = theme.accent
        let width: CGFloat = isSelected ? 2 : hovered ? 1.5 : 1
        let border = isSelected ? accent : hovered ? accent.withAlphaComponent(0.55) :
            theme.color("border", fallback: .separatorColor)
        func fill(_ rect: NSRect, radius: CGFloat, color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }

        fill(bounds, radius: 9, color: paper)
        border.setStroke()
        let inset = width / 2
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: 9 - inset, yRadius: 9 - inset)
        outline.lineWidth = width
        outline.stroke()

        let available = bounds.width - 20
        fill(NSRect(x: 10, y: 9, width: 18, height: 4), radius: 2, color: accent)
        fill(NSRect(x: 33, y: 9, width: 44, height: 4), radius: 2, color: ink.withAlphaComponent(0.85))
        fill(NSRect(x: 10, y: 19, width: available * 0.78, height: 12), radius: 4, color: theme.color("bar", fallback: paper))
        fill(NSRect(x: 15, y: 23.5, width: 36, height: 3), radius: 1.5, color: theme.color("muted", fallback: .secondaryLabelColor))

        if isSelected {
            let badge = NSRect(x: bounds.maxX - 23, y: 7, width: 16, height: 16)
            fill(badge, radius: 8, color: accent)
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: badge.midX - 4, y: badge.midY))
            mark.line(to: NSPoint(x: badge.midX - 1, y: badge.midY + 3))
            mark.line(to: NSPoint(x: badge.midX + 4, y: badge.midY - 3))
            mark.lineWidth = 1.8
            mark.lineJoinStyle = .round
            mark.lineCapStyle = .round
            paper.setStroke()
            mark.stroke()
        }

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let font = isSelected ? Self.selectedFont : Self.normalFont
        let name = theme.name as NSString
        let height = ceil(name.size(withAttributes: [.font: font]).height)
        let margin = min(10, max(6, floor((bounds.width - Self.nameWidth) / 2)))
        let frame = NSRect(x: margin, y: bounds.maxY - 7 - height, width: bounds.width - margin * 2, height: height)
        name.draw(in: frame, withAttributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style])
    }
}

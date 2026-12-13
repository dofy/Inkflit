import Cocoa

/// Only the icon is a button. The rest of the row gives the boat room to sail.
final class PaperBoatView: NSView {
    private let icon = NSButton()
    private let tagline: NSTextField
    private var clicks = 0
    private var lastClick: TimeInterval = 0
    private var timer: Timer?
    private var elapsed: TimeInterval = 0
    override var isFlipped: Bool { true }

    init(tagline: NSTextField) {
        self.tagline = tagline
        super.init(frame: NSRect(x: 0, y: 0, width: 104, height: 104))
        icon.image = Bundle.main.url(forResource: "Inkflit", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
        icon.imagePosition = .imageOnly
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.isBordered = false
        icon.setAccessibilityLabel("Inkflit")
        icon.target = self
        icon.action = #selector(tap)
        icon.frame = bounds
        icon.autoresizingMask = [.minXMargin, .maxXMargin]
        addSubview(icon)
        heightAnchor.constraint(equalToConstant: 104).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(reset), name: NSWindow.willCloseNotification, object: window)
        } else {
            reset()
        }
    }

    @objc private func reset() {
        clicks = 0
        timer?.invalidate()
        timer = nil
        // The seventh click can start the animation while AppKit is still
        // highlighting the button. Restore its idle appearance before showing it.
        icon.highlight(false)
        icon.state = .off
        icon.isHidden = false
        icon.needsDisplay = true
        tagline.stringValue = L("settings.aboutTagline")
        needsDisplay = true
    }

    @objc private func tap() {
        guard timer == nil else { return }
        let start = ProcessInfo.processInfo.systemUptime
        clicks = start - lastClick > 0.8 ? 1 : clicks + 1
        lastClick = start
        guard clicks == 7 else { return }

        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        icon.isHidden = true
        elapsed = still ? 1.8 : 0
        if still { tagline.stringValue = L("settings.paperBoat") }
        needsDisplay = true
        let timer = Timer(timeInterval: still ? 5 : 1 / 60, repeats: !still) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let time = ProcessInfo.processInfo.systemUptime - start
            if still || time >= 5 { self.reset(); return }
            if self.elapsed < 1.8 && time >= 1.8 { self.tagline.stringValue = L("settings.paperBoat") }
            self.elapsed = time
            self.needsDisplay = true
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard timer != nil, let context = NSGraphicsContext.current?.cgContext else { return }
        context.translateBy(x: bounds.midX - 52, y: 0)
        if elapsed >= 3.75 {
            icon.image?.draw(in: CGRect(x: 0, y: 0, width: 104, height: 104), from: .zero, operation: .sourceOver,
                             fraction: min(1, (elapsed - 3.75) / 0.45), respectFlipped: true, hints: nil)
        }
        guard elapsed < 4.1 else { return }
        Departure(context: context, time: elapsed).draw(distance: bounds.midX + 40)
    }
}

private struct Departure {
    let context: CGContext
    let time: Double
    let coral = NSColor(srgbRed: 1, green: 0.404, blue: 0.302, alpha: 1)
    let blue = NSColor(srgbRed: 0.384, green: 0.58, blue: 0.714, alpha: 1)
    let shade = NSColor(srgbRed: 0.733, green: 0.847, blue: 0.922, alpha: 1)
    let paper = NSColor(srgbRed: 1, green: 0.992, blue: 0.969, alpha: 1)

    private func phase(_ start: Double, _ end: Double) -> Double {
        let t = min(1, max(0, (time - start) / (end - start)))
        return t * t * (3 - 2 * t)
    }

    func draw(distance: Double) {
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let dissolve = phase(1.25, 1.85)
        context.setAlpha(1 - dissolve)
        context.addPath(CGPath(roundedRect: CGRect(x: 6, y: 6, width: 92, height: 92),
                               cornerWidth: 23, cornerHeight: 23, transform: nil))
        context.setFillColor(coral.cgColor)
        context.fillPath()
        if time < 1.1 { drawNote() }

        let voyage = phase(1.8, 4.1)
        let tide = phase(1.4, 1.9) * (1 - phase(3.6, 4.1))
        context.setAlpha(tide * 0.7)
        for i in 0..<3 {
            let x = 10 + Double(i) * 26 - 10 * sin(time * 4 + Double(i))
            let y = 91 + Double(i % 2) * 5
            line(blue, 1.5, [(x, y), (x + 18, y)])
        }
        context.translateBy(x: 52 + voyage * distance, y: 66 + 2 * sin(time * 5) * dissolve)
        context.rotate(by: 0.06 * sin(time * 5 - 1) * dissolve)
        context.translateBy(x: -36, y: -22)
        context.setAlpha(phase(0.84, 1.04))
        foldBoat()
    }

    private func drawNote() {
        context.saveGState()
        defer { context.restoreGState() }
        let fade = 1 - phase(0.89, 1.09)
        context.setAlpha(fade)
        context.setFillColor(NSColor.white.cgColor)
        context.addPath(CGPath(roundedRect: CGRect(x: 25, y: 25, width: 47, height: 56),
                               cornerWidth: 11, cornerHeight: 11, transform: nil))
        context.fillPath()
        line(coral, 3, [(57, 24), (57, 37), (60, 40), (73, 40)])
        line(coral, 10, [(63, 21), (76, 34)])

        let ready = phase(0, 0.23)
        let lift = phase(0.73, 0.96)
        var x = 50 - 16 * ready
        var y = 77 - 30 * ready
        for i in 0..<3 {
            let start = 0.23 + 0.18 * Double(i)
            let progress = phase(start, start + 0.12)
            let length = 23 - 5 * Double(i)
            let row = 47 + 9 * Double(i)
            let width = length * (1 - ready + progress)
            if width > 0 { line(coral, 5, [(34, row), (34 + width, row)]) }
            if time >= start {
                let next = phase(start + 0.12, start + 0.18)
                x = 34 + length * (progress - next)
                y = row + 9 * next
            }
        }
        context.setAlpha(fade * (1 - lift))
        context.translateBy(x: x + 8 * lift, y: y - 15 * lift)
        line(coral, 18, [(5, -5), (23, -23)])
        line(.white, 12, [(6, -6), (23, -23)])
        context.addLines(between: [.zero, CGPoint(x: 2, y: -10), CGPoint(x: 10, y: -2)])
        context.fillPath()
        line(coral, 3, [(14, -24), (24, -14)])
    }

    // The upper corners meet first, then the lower flap swings up to form the hull.
    private func foldBoat() {
        let fold = phase(0.94, 1.36)
        let hull = phase(1.24, 1.74)
        let top = -17 + 19 * fold
        let left = 11 + 25 * fold
        face(paper, [(11, 23), (left, top), (36, top), (36, 31)])
        face(shade, [(36, top), (61 - 25 * fold, top), (60, 23), (36, 31)])
        let stern = (11 - 9 * hull, 20 - 3 * hull)
        let bow = (60 + 10 * hull, 20 - 6 * hull)
        let crease = (35.0, 20 + 7 * hull)
        let base = (59 - 5 * hull, 35 + 5 * hull)
        face(paper, [stern, crease, bow, base, (13 + 4 * hull, base.1)])
        face(shade, [stern, crease, base, (13 + 4 * hull, base.1)])
        context.setAlpha(hull)
        line(coral, 2, [(46, 27), (52, 27), (48, 35)])
        context.setAlpha(0.65 * hull)
        line(blue, 1.5, [(8, 43), (28, 43)])
        line(blue, 1.5, [(32, 45), (44, 45)])
        line(blue, 1.5, [(49, 43), (62, 43)])
    }

    private func face(_ color: NSColor, _ points: [(Double, Double)]) {
        context.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        context.closePath()
        context.setLineWidth(1.2)
        context.setStrokeColor(blue.cgColor)
        context.setFillColor(color.cgColor)
        context.drawPath(using: .fillStroke)
    }

    private func line(_ color: NSColor, _ width: CGFloat, _ points: [(Double, Double)]) {
        context.setLineWidth(width)
        context.setStrokeColor(color.cgColor)
        context.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        context.strokePath()
    }
}

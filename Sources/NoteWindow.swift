import Cocoa
import WebKit

enum WindowPinMode: String {
    case off, keepOpen, alwaysOnTop

    static func current(in defaults: UserDefaults = .standard) -> Self {
        if let saved = defaults.string(forKey: "windowPinMode"), let mode = Self(rawValue: saved) { return mode }
        return defaults.bool(forKey: "windowPinned") ? .keepOpen : .off
    }

    func apply(to window: NSPanel) {
        window.level = self == .alwaysOnTop ? .floating : .normal
        window.collectionBehavior = self == .alwaysOnTop
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.moveToActiveSpace, .fullScreenAuxiliary]
    }
}

final class NotePanel: NSPanel {
    #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    #else
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    #endif

    func installContent(_ content: NSView, paper: NSColor) {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        content.wantsLayer = true
        content.layer?.backgroundColor = paper.cgColor
        contentView = content

        // AppKit inserts the sheet dimmer alongside the content view. Clip
        // their common parent so both use the same outline during animation.
        let frameView = content.superview ?? content
        frameView.wantsLayer = true
        frameView.layer?.cornerRadius = 12
        frameView.layer?.masksToBounds = true
        invalidateShadow()
    }

    // currentEvent can still refer to the last mouse move during a later
    // layout or hit test. Pass through only while dispatching that event.
    private(set) var dispatchingHover = false
    override func sendEvent(_ event: NSEvent) {
        let previous = dispatchingHover
        defer { dispatchingHover = previous }
        switch event.type {
        case .mouseMoved, .mouseEntered, .mouseExited: dispatchingHover = true
        default: dispatchingHover = false
        }
        super.sendEvent(event)
    }
}
final class DragWebView: WKWebView {
    override var isOpaque: Bool { false }
}
class WindowDragView: NSView {
    private var dragStart: NSPoint?
    private var windowStart: NSPoint?
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStart = window.convertPoint(toScreen: event.locationInWindow)
        windowStart = window.frame.origin
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window, let dragStart, let windowStart else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        window.setFrameOrigin(NSPoint(x: windowStart.x + point.x - dragStart.x,
                                      y: windowStart.y + point.y - dragStart.y))
    }
    override func mouseUp(with event: NSEvent) { dragStart = nil; windowStart = nil }
}
final class ToolbarDragView: WindowDragView {
    var buttonRects: [NSRect] = [] { didSet { window?.invalidateCursorRects(for: self) } }
    var measuredWidth: CGFloat = 0 { didSet { window?.invalidateCursorRects(for: self) } }
    override var isFlipped: Bool { true }
    private var buttonExclusions: [NSRect] {
        if !buttonRects.isEmpty && abs(measuredWidth - bounds.width) <= 1 { return buttonRects }
        return [NSRect(x: 0, y: 10, width: 130, height: max(0, bounds.height - 10)),
                NSRect(x: max(0, bounds.width - 180), y: 10, width: 180, height: max(0, bounds.height - 10))]
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // WebKit needs the pointer transition from a button into the drag area
        // to clear :hover and its tooltip. Keep mouse-downs here for dragging.
        if (window as? NotePanel)?.dispatchingHover == true { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        // Until WebKit reports its current layout, leave both button groups alone.
        if buttonExclusions.contains(where: { $0.contains(local) }) { return nil }
        return self
    }
    override func resetCursorRects() {
        var areas = [bounds]
        for button in buttonExclusions {
            areas = areas.flatMap { area -> [NSRect] in
                let overlap = area.intersection(button)
                guard !overlap.isNull, !overlap.isEmpty else { return [area] }
                return [NSRect(x:area.minX, y:area.minY, width:overlap.minX-area.minX, height:area.height),
                        NSRect(x:overlap.maxX, y:area.minY, width:area.maxX-overlap.maxX, height:area.height),
                        NSRect(x:overlap.minX, y:area.minY, width:overlap.width, height:overlap.minY-area.minY),
                        NSRect(x:overlap.minX, y:overlap.maxY, width:overlap.width, height:area.maxY-overlap.maxY)].filter { $0.width > 0 && $0.height > 0 }
            }
        }
        for area in areas { addCursorRect(area, cursor: .arrow) }
    }
}
enum WindowPlacement {
    static func defaultSize(in visible: NSSize) -> NSSize {
        let width = max(1, min(480, (visible.height - 32) * 2 / 3, visible.width - 32))
        return NSSize(width: width, height: width * 3 / 2)
    }

    struct Anchor {
        let left: CGFloat, right: CGFloat, bottom: CGFloat, top: CGFloat
    }
    static func anchor(_ frame: NSRect, in source: NSRect) -> Anchor {
        let horizontalSpace = max(0, source.width - frame.width), verticalSpace = max(0, source.height - frame.height)
        let left = max(0, min(horizontalSpace, frame.minX-source.minX)), right = horizontalSpace-left
        let bottom = max(0, min(verticalSpace, frame.minY-source.minY)), top = verticalSpace-bottom
        return Anchor(left: horizontalSpace > 0 ? left / horizontalSpace : 0.5,
                      right: horizontalSpace > 0 ? right / horizontalSpace : 0.5,
                      bottom: verticalSpace > 0 ? bottom / verticalSpace : 0.5,
                      top: verticalSpace > 0 ? top / verticalSpace : 0.5)
    }
    static func frame(size: NSSize, anchor: Anchor, in destination: NSRect) -> NSRect {
        guard destination.width > 0, destination.height > 0 else { return NSRect(origin: destination.origin, size: size) }
        let width = min(size.width, destination.width), height = min(size.height, destination.height)
        let xSpace = max(0, destination.width-width), ySpace = max(0, destination.height-height)
        let xOffset = anchor.right < anchor.left ? 1-anchor.right : anchor.left
        let yOffset = anchor.top < anchor.bottom ? 1-anchor.top : anchor.bottom
        return NSRect(x: destination.minX + xSpace * max(0,min(1,xOffset)),
                      y: destination.minY + ySpace * max(0,min(1,yOffset)), width: width, height: height)
    }
    static func onScreen(_ frame: NSRect, from source: NSRect, to destination: NSRect) -> NSRect {
        guard source.width > 0, source.height > 0, destination.width > 0, destination.height > 0 else { return frame }
        return self.frame(size: frame.size, anchor: anchor(frame, in: source), in: destination)
    }

    static func settingsOrigin(_ settings: NSRect, beside note: NSRect, in screen: NSRect) -> NSPoint {
        if screen.contains(settings), !settings.intersects(note) { return settings.origin }
        let gap: CGFloat = 12
        let left = note.minX - screen.minX, right = screen.maxX - note.maxX
        let x = left > right ? note.minX - settings.width - gap : note.maxX + gap
        let y = note.maxY - settings.height
        return NSPoint(x: max(screen.minX, min(x, screen.maxX - settings.width)),
                       y: max(screen.minY, min(y, screen.maxY - settings.height)))
    }
}

struct EditorColorTheme: Decodable {
    let id: String
    let name: String
    let appearance: String
    let ui: [String: String]

    static let all: [EditorColorTheme] = {
        guard let url = Bundle.main.url(forResource: "EditorThemes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let themes = try? JSONDecoder().decode([EditorColorTheme].self, from: data),
              !themes.isEmpty else {
            return [EditorColorTheme(id: "github-light", name: "GitHub Light Default", appearance: "light",
                                     ui: ["paper": "#ffffff", "accent": "#0969da"])]
        }
        return themes
    }()

    static var current: EditorColorTheme {
        let id = UserDefaults.standard.string(forKey: "editorColorTheme")
        return all.first { $0.id == id } ?? all[0]
    }

    var nativeAppearance: NSAppearance? { NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua) }

    func color(_ key: String, fallback: NSColor) -> NSColor {
        guard let hex = ui[key], hex.count == 7, let rgb = UInt32(hex.dropFirst(), radix: 16) else { return fallback }
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    var paper: NSColor { color("paper", fallback: .textBackgroundColor) }
    var accent: NSColor { color("accent", fallback: .controlAccentColor) }
}

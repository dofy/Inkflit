import AppKit
import CoreText

extension NSView {
    func visible<T: NSView>(_ type: T.Type) -> [T] {
        guard !isHiddenOrHasHiddenAncestor else { return [] }
        return [self as? T].compactMap { $0 } + subviews.flatMap { $0.visible(type) }
    }

    func requireView<T: NSView>(_ type: T.Type, matching: (T) -> Bool = { _ in true }) -> T {
        let matches = visible(type).filter(matching)
        guard matches.count == 1 else { NativeDesktop.fail("missing or ambiguous \(type)") }
        return matches[0]
    }
}

@MainActor struct ContentProof {
    let window: BackgroundPanel
    let root: NSView
    let size: NSSize
    let output: URL

    func scripts(_ page: TextScriptSettings, row: Int, name: String, disabled: ScriptID? = nil) throws {
        let table = page.proofTable
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        try capture(name, row: row) {
            let item = page.proofRows[row]
            let title = item.script.user ? item.label : L("script.builtin." + item.label)
            let detail = page.proofDetails
            let actions = page.visible(NSButton.self).map(\.title)
            let readOnly = !item.script.user
            guard table.selectedRowIndexes == IndexSet(integer: row),
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView,
                  let label = cell.textField, label.stringValue == title,
                  actions.contains(L("scripts.open")) == !readOnly,
                  actions.contains(L("scripts.delete")) == !readOnly,
                  detail.isSelectable, !detail.isEditable else { NativeDesktop.fail("selected script row or actions") }
            if let disabled {
                let line = String(format: L("scripts.line"), 5)
                guard item.issue == ScriptIssue(.token, 5),
                      detail.string == "scripts/Broken.js · " + line + "\n" + L("scripts.issue.token"),
                      page.proofRows[2].script == disabled,
                      let state = table.view(atColumn: 2, row: 2, makeIfNecessary: false),
                      let controls = table.view(atColumn: 3, row: 2, makeIfNecessary: false),
                      let failed = table.view(atColumn: 3, row: row, makeIfNecessary: false),
                      !failed.requireView(OrangeSwitch.self).isEnabled,
                      controls.requireView(OrangeSwitch.self).state == .off else { NativeDesktop.fail("failure and disabled row") }
                let status = state.requireView(NSTextField.self) { $0.stringValue.contains(L("scripts.disabled")) }
                return toolbar(page) + [label, detail, status]
            }
            let path = readOnly ? L("scripts.readOnly") : "scripts/Trim.js"
            let body = readOnly ? L("script.builtin." + item.label + ".detail") : item.detail
            guard item.issue == nil, !body.isEmpty, detail.string == [path, title, body].joined(separator: "\n") else {
                NativeDesktop.fail("script details did not switch")
            }
            return toolbar(page) + [label, detail]
        }
    }

    private func toolbar(_ page: TextScriptSettings) -> [NSView] {
        let filters = page.proofFilters
        let keys = ["scripts.all", "script.source.user", "script.source.bundled", "scripts.failed"]
        let total = page.proofRows.count
        let titles = zip(keys, [total, 2, total - 2, 1]).map { L($0) + " (\($1))" }
        let reload = page.requireView(NSButton.self) { $0.title == L("scripts.reload") && $0.image != nil }
        let create = page.requireView(NSButton.self) { $0.title == L("scripts.new") }
        let buttons = filters + [reload, create]
        guard filters.map(\.title) == titles, filters[0].state == .on,
              buttons.allSatisfy({ $0.bounds.width + 1 >= $0.intrinsicContentSize.width }),
              reload.accessibilityLabel() == L("scripts.reload"),
              size.width > 736 || reload.imagePosition == .imageOnly else {
            NativeDesktop.fail("missing or compressed toolbar control")
        }
        let rects = buttons.map { $0.convert($0.bounds, to: root) }
        guard zip(rects, rects.dropFirst()).allSatisfy({ $0.maxX <= $1.minX + 1 }) else {
            NativeDesktop.fail("overlapping toolbar controls")
        }
        return buttons
    }

    func snippets(_ editor: SnippetsEditor) throws {
        let table = editor.requireView(NSTableView.self)
        table.selectRowIndexes([0], byExtendingSelection: false)
        try capture("04-snippets", row: 0) {
            guard table.selectedRow == 0, editor.testRows().count == 3,
                  let trigger = table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? NSTextField,
                  trigger.stringValue == "review", root.visible(TextScriptSettings.self).isEmpty else {
                NativeDesktop.fail("snippet selection did not switch")
            }
            let text = editor.requireView(NSTextView.self) { $0.string == editor.testRows()[0].content }
            return [trigger, text]
        }
    }

    private func checkWindow() {
        guard window.contentView === root, root.bounds.size == size,
              !NSApp.isActive, NSApp.keyWindow == nil, NSApp.mainWindow == nil, !window.canBecomeKey,
              !window.canBecomeMain, window.ignoresMouseEvents, window.alphaValue == 0, window.attachedSheet == nil,
              !NSScreen.screens.isEmpty, NSScreen.screens.allSatisfy({ !$0.frame.intersects(window.frame) }),
              NSApp.windows.filter(\.isVisible) == [window] else { NativeDesktop.fail("unsafe settings window") }
    }

    // Check the shaped runs including system font fallback for CJK. A zero
    // glyph means the content cannot be reviewed as rendered.
    private func checkGlyphs(_ view: NSView) {
        let text: NSAttributedString
        if let detail = view as? NSTextView {
            text = detail.attributedString()
        } else if let card = view as? ThemeSwatch {
            // Swatches draw the catalog name themselves. Their NSButton title is empty.
            let weight: NSFont.Weight = (card.accessibilityValue() as? Int) == 1 ? .semibold : .medium
            text = NSAttributedString(string: card.theme.name, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: weight)])
        } else if let control = view as? NSControl {
            let title: String
            if let button = control as? NSButton { title = button.title }
            else if let picker = control as? NSSegmentedControl {
                title = (0..<picker.segmentCount).compactMap { picker.label(forSegment: $0) }.joined(separator: " ")
            } else { title = control.stringValue }
            text = NSAttributedString(string: title, attributes: [.font: control.font ?? NSFont.systemFont(ofSize: 12)])
        } else { NativeDesktop.fail("unexpected proof control") }
        let string = text.string
        guard !string.isEmpty else { NativeDesktop.fail("missing control text") }
        string.enumerateSubstrings(in: string.startIndex..., options: .byLines) { _, range, _, _ in
            let shaped = CTLineCreateWithAttributedString(text.attributedSubstring(from: NSRange(range, in: string)))
            for run in CTLineGetGlyphRuns(shaped) as! [CTRun] {
                var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                CTRunGetGlyphs(run, CFRange(), &glyphs)
                guard !glyphs.contains(0) else { NativeDesktop.fail("missing glyph") }
            }
        }
    }

    private func capture(_ name: String, row: Int, verify: () -> [NSView]) throws {
        try captureContent(name, dark: name == "02-failure-dark", language: name == "05-japanese" ? "ja" : "zh-Hans") {
            let picker = root.requireView(NSSegmentedControl.self) {
                $0.segmentCount == 2 && $0.label(forSegment: 0) == L("scripts.snippets")
            }
            guard picker.selectedSegment == (name == "04-snippets" ? 0 : 1),
                  picker.label(forSegment: 1) == L("scripts.tab") else {
                NativeDesktop.fail("wrong settings segment")
            }
            return verify() + [picker]
        }
        print("PASS \(name) \(Int(size.width))x\(Int(size.height)) selectedRow=\(row)")
        fflush(stdout)
    }

    func captureContent(_ name: String, dark: Bool, language: String, verify: () -> [NSView]) throws {
        // Two fixed samples of the same content view, never a screen or a
        // window-server capture. Neither sample may be discarded and retried.
        func sample() -> Data {
            checkWindow()
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            guard root.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == (dark ? .darkAqua : .aqua),
                  Localization.current == language else {
                NativeDesktop.fail("wrong language or appearance")
            }
            let views = verify()
            guard !views.isEmpty else { NativeDesktop.fail("no proof controls") }
            var regions = [NSRect]()
            for view in views {
                checkGlyphs(view)
                let rect = view.convert(view.visibleRect, to: root)
                guard view.window === window, !view.isHiddenOrHasHiddenAncestor, !rect.isEmpty,
                      root.bounds.insetBy(dx: -1, dy: -1).contains(rect),
                      view is NSTextView || (rect.width + 1 >= view.bounds.width && rect.height + 1 >= view.bounds.height) else {
                    NativeDesktop.fail("missing or clipped \(type(of: view))")
                }
                regions.append(rect)
            }
            guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
                NativeDesktop.fail("no content bitmap")
            }
            root.cacheDisplay(in: root.bounds, to: rep)
            guard let image = rep.cgImage, let png = rep.representation(using: .png, properties: [:]) else {
                NativeDesktop.fail("could not encode content")
            }
            checkPixels(image, regions: regions)
            checkWindow()
            return png
        }

        root.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        let first = sample()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        guard first == sample() else { NativeDesktop.fail("unstable settings content") }
        try first.write(to: output.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
    }

    private func checkPixels(_ image: CGImage, regions: [NSRect]) {
        let width = image.width, height = image.height
        let scale = CGFloat(width) / size.width
        guard [1, 2].contains(scale), CGFloat(height) == size.height * scale,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { NativeDesktop.fail("invalid content dimensions") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        // Require actual contrast inside each expected control, row and detail.
        for rect in regions {
            let top = root.isFlipped ? rect.minY : size.height - rect.maxY
            let x = max(0, Int(rect.minX * scale) + 1), y = max(0, Int(top * scale) + 1)
            let endX = min(width, Int(rect.maxX * scale) - 1)
            let endY = min(height, Int((top + rect.height) * scale) - 1)
            guard endX > x, endY > y else { NativeDesktop.fail("empty content region") }
            var edges = 0
            for line in y..<endY {
                let row = bytes + line * width * 4
                for column in (x + 1)..<endX {
                    let pixel = row + column * 4
                    if abs(Int(pixel[1]) - Int(pixel[-3])) + abs(Int(pixel[3]) - Int(pixel[-1])) > 45 {
                        edges += 1
                    }
                }
            }
            guard edges >= 8 else { NativeDesktop.fail("blank content region") }
        }
    }
}

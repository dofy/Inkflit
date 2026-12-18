import AppKit
import WebKit
import ApplicationServices

// L4 sends page-local DOM events to a real WKWebView. Only the explicitly
// selected interactive cases compile the AppKit keyboard and pointer drivers.
final class NativeCodeEditingTest {
    private var owner: AppDelegate?
    private let unit: String
    private var completedText = ""
    private var streamStartedAt: TimeInterval = 0
    private static var running: NativeCodeEditingTest?
    #if INKFLIT_INTERACTIVE
    private static var backdropWindow: NSWindow?

    static func installBackdrop(_ app: AppDelegate) {
        final class Pattern: NSView {
            override func draw(_ dirtyRect: NSRect) {
                NSColor.systemBlue.setFill(); bounds.fill()
                NSColor.systemRed.setFill()
                for x in stride(from: CGFloat(0), through: bounds.width, by: 120) { NSRect(x: x, y: 0, width: 60, height: bounds.height).fill() }
            }
        }
        let window = NSWindow(contentRect: app.window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = Pattern(frame: NSRect(origin: .zero, size: app.window.frame.size)); window.isReleasedWhenClosed = false
        window.orderFront(nil); app.window.makeKeyAndOrderFront(nil); backdropWindow = window
        if let path = ProcessInfo.processInfo.environment["INKFLIT_TEST_CAPTURE"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard app.window.isVisible,
                      let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(app.window.windowNumber)) as? [[String: Any]],
                      let bounds = windows.first?[kCGWindowBounds as String] as? [String: NSNumber],
                      let x = bounds["X"], let y = bounds["Y"], let width = bounds["Width"], let height = bounds["Height"] else { fputs("FAIL: could not locate backdrop fixture\n", stderr); exit(1) }
                let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-R\(x.intValue),\(y.intValue),\(width.intValue),\(height.intValue)", path]
                do { try process.run(); process.waitUntilExit(); if process.terminationStatus != 0 { throw NSError(domain: "Screenshot", code: Int(process.terminationStatus)) }; print("Saved fixture screenshot \(path)") }
                catch { fputs("FAIL: fixture screenshot could not be saved\n", stderr); exit(1) }
                app.restoreInputSource(); exit(0)
            }
        }
    }
    #endif

    init(_ app: AppDelegate) {
        self.owner = app
        switch app.codeIndentation() { case "spaces4": unit = "    "; case "tabs": unit = "\t"; default: unit = "  " }
    }
    static func start(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app)
        running?.focusNoteEditor { running?.run() }
    }
    static func startAutomationEdit(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app);app.showWindow()
        running?.focusNoteEditor { running?.testAutomationEdit() }
    }
    private func testAutomationEdit() {
        sequence([{ self.key(34,"i") }, { self.key(7,"x") }, { self.key(53,"\u{1b}") }]) { [self] in
            guard let path=NativeBatch.environment["INKFLIT_EDIT_READY_PATH"] else { fail("missing test ready path") }
            do { try "ready".write(toFile:path,atomically:true,encoding:.utf8) } catch { fail("could not signal editing") }
            if let hiddenPath=NativeBatch.environment["INKFLIT_HIDDEN_READY_PATH"] {
                DispatchQueue.main.asyncAfter(deadline:.now()+1) { [self] in
                    app.hideWindow()
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [self] in
                        guard !app.window.isVisible else { fail("test window did not hide") }
                        do { try "hidden".write(toFile:hiddenPath,atomically:true,encoding:.utf8) } catch { fail("could not signal hidden window") }
                    }
                }
            }
        }
    }
    static func startAutomationUI(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app);app.window.setContentSize(NSSize(width:360,height:560));app.showWindow()
        running?.focusNoteEditor { running?.testAutomationUI() }
    }
    private func testAutomationUI() {
        key(3,"F","f",[.command,.shift]); later { [self] in
            app.web.evaluateJavaScript("[document.getElementById('search-panel').hidden,document.activeElement.id,document.documentElement.dataset.editorTheme]") { [self] value,error in
                guard error == nil, let result=value as? [Any], result[0] as? Bool == false, result[1] as? String == "search-input" else { fail("search shortcut did not open focused search") }
                guard result.count == 3, let theme = UserDefaults.standard.string(forKey: "editorColorTheme"),
                      result[2] as? String == theme else { fail("search opened with a different theme") }
                sequence([{ self.key(11,"b") }, { self.key(14,"e") }, { self.key(17,"t") }, { self.key(0,"a") }]) { [self] in
                    app.web.evaluateJavaScript("[...document.querySelectorAll('.search-result')].map(e=>e.textContent)") { [self] value,error in
                        guard error == nil, let rows=value as? [String], rows.count==1, rows[0].contains("Beta") else { fail("search results: \(String(describing:value))") }
                        captureSearchIfRequested { [self] in
                        key(36,"\r"); later { [self] in
                            app.web.evaluateJavaScript("[JSON.parse(window.exportNotesJSON()).selected,document.getElementById('search-panel').hidden]") { [self] value,error in
                                guard error == nil, let result=value as? [Any], result[0] as? String == "second", result[1] as? Bool == true else { fail("search did not open matching note") }
                                key(3,"F","f",[.command,.shift]);key(53,"\u{1b}");later { [self] in
                                    guard app.window.isVisible else { fail("Escape closed window instead of search") }
                                    print("PASS native search shortcut, live filtering, selection and Escape")
                                    testAutomationScheme()
                                }
                            }
                        }
                        }
                    }
                }
            }
        }
    }
    private func captureSearchIfRequested(_ completion: @escaping () -> Void) {
        guard let path=NativeBatch.environment["INKFLIT_SEARCH_CAPTURE"] else { completion();return }
        app.web.takeSnapshot(with:nil) { [self] image,error in
            guard error == nil, let tiff=image?.tiffRepresentation, let rep=NSBitmapImageRep(data:tiff),
                  let png=rep.representation(using:.png,properties:[:]) else { fail("could not capture search") }
            do { try png.write(to:URL(fileURLWithPath:path));completion() } catch { fail("could not save search capture") }
        }
    }
    private func testAutomationScheme() {
        let urls=["inkflit://note/create?content=Scheme%20first&position=first", "inkflit://note/append?index=1&content=Scheme%20append", "inkflit://note/replace?index=2&content=Scheme%20replace"]
        app.application(NSApp,open:urls.compactMap(URL.init(string:)))
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [self] in
            app.web.evaluateJavaScript("JSON.parse(window.exportNotesJSON()).notes.map(n=>n.content)") { [self] value,error in
                guard error == nil, let texts=value as? [String], texts == ["Scheme first\nScheme append","Scheme replace","Beta note"] else { fail("scheme mutations: \(String(describing:value))") }
                app.application(NSApp,open:[URL(string:"inkflit://note/search?query=Beta")!])
                later { [self] in
                    app.web.evaluateJavaScript("[document.getElementById('search-input').value,document.querySelectorAll('.search-result').length]") { [self] value,error in
                        guard error == nil, let result=value as? [Any], result[0] as? String == "Beta", result[1] as? Int == 1 else { fail("scheme search") }
                        app.application(NSApp,open:[URL(string:"inkflit://note/get?index=3&x-success=shortcuts%3A%2F%2Fdone")!])
                        later { [self] in
                            guard let callback=app.testAutomationCallbacks.last, let encoded=URLComponents(url:callback,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="result"})?.value,
                                  let data=encoded.data(using:.utf8), let value=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                                  let note=value["note"] as? [String:Any], note["content"] as? String == "Beta note" else { fail("scheme get callback") }
                            app.application(NSApp,open:[URL(string:"inkflit://note/get?index=999&x-error=shortcuts%3A%2F%2Ferror")!])
                            later { [self] in
                                guard app.testAutomationCallbacks.count==2, let callback=app.testAutomationCallbacks.last,
                                      let encoded=URLComponents(url:callback,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="result"})?.value,
                                      let data=encoded.data(using:.utf8), let value=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any], value["error"] is String else { fail("scheme error callback") }
                                app.application(NSApp,open:[URL(string:"inkflit://note/get?index=1")!])
                                later { [self] in
                                app.application(NSApp,open:[URL(string:"inkflit://note/delete?index=1")!])
                                DispatchQueue.main.asyncAfter(deadline:.now()+0.5) { [self] in
                            do {
                                let snapshot=try NoteFiles.read(app.storageURL.deletingLastPathComponent())
                                guard snapshot.notes.map(\.content) == ["Scheme replace","Beta note"] else { fail("scheme delete not persisted") }
                                let trash=app.storageURL.deletingLastPathComponent().appendingPathComponent("trash")
                                guard !(try FileManager.default.contentsOfDirectory(atPath:trash.path)).isEmpty else { fail("scheme deletion bypassed trash") }
                            } catch { fail("could not read scheme test files: \(error)") }
                            app.web.evaluateJavaScript("document.querySelector('.cm-content')?.textContent") { [self] value,error in
                                guard error == nil, let text=value as? String, text.contains("Scheme replace") else { fail("cached editor did not reflect external replacement") }
                                let delete=URL(string:"inkflit://note/delete?index=1")!
                                app.application(NSApp,open:[delete,delete])
                                DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { [self] in
                                    do {
                                        let snapshot=try NoteFiles.read(app.storageURL.deletingLastPathComponent())
                                        guard snapshot.notes.count==1, snapshot.notes[0].content.isEmpty else { fail("deleting last note did not create a blank note") }
                                    } catch { fail("could not read final scheme state") }
                                    app.application(NSApp,open:[URL(string:"inkflit://note/create?content=Tail&position=last")!,URL(string:"inkflit://note/create?content=Head&position=1")!])
                                    DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { [self] in
                                        do { let snapshot=try NoteFiles.read(app.storageURL.deletingLastPathComponent());guard snapshot.notes.map(\.content) == ["Head","","Tail"] else { fail("scheme create position was not persisted") } }
                                        catch { fail("could not read scheme position test") }
                                        print("PASS scheme create, position, append, replace, search, callbacks, cached editor and deletion with trash")
                                        app.restoreInputSource(); return NativeBatch.finish(app)
                                    }
                                }
                            }
                                }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    #if INKFLIT_INTERACTIVE
    static func startPlacement(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app)
        running?.focusNoteEditor { running?.testPlacement() }
    }
    private func testPlacement() {
        if ["legacy", "v2"].contains(ProcessInfo.processInfo.environment["INKFLIT_PLACEMENT_RESTART"] ?? "") {
            guard let screen=app.window.screen, let target=NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { fail("legacy placement screen unavailable") }
            let source=screen.visibleFrame, size=app.window.frame.size
            let version=ProcessInfo.processInfo.environment["INKFLIT_PLACEMENT_RESTART"] == "legacy" ? 1 : 2
            UserDefaults.standard.set(["version":version,"right":true,"top":true,"horizontal":version == 1 ? 45.0 : 45/source.width,"vertical":version == 1 ? 35.0 : 35/source.height],forKey:"windowAnchor")
            app.window.orderOut(nil); app.showWindow()
            let x=45/(source.width-size.width), y=35/(source.height-size.height)
            let anchor=WindowPlacement.Anchor(left:1-x,right:x,bottom:1-y,top:y)
            let expected=WindowPlacement.frame(size:size,anchor:anchor,in:target.visibleFrame), actual=app.window.frame
            guard abs(actual.minX-expected.minX)<2, abs(actual.minY-expected.minY)<2,
                  UserDefaults.standard.dictionary(forKey:"windowAnchor")?["version"] as? Int == 3 else { fail("legacy window position migration") }
            print("PASS previous edge position converts to percentages"); app.restoreInputSource(); exit(0)
        }
        if ProcessInfo.processInfo.environment["INKFLIT_PLACEMENT_RESTART"] == "1" {
            guard UserDefaults.standard.bool(forKey:"testHasMultipleScreens") else { print("SKIP placement restart: only one display"); exit(0) }
            guard let target=NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { fail("mouse screen unavailable") }
            let frame=app.window.frame, visible=target.visibleFrame
            let xRatio=UserDefaults.standard.double(forKey:"testHorizontalRatio"), yRatio=UserDefaults.standard.double(forKey:"testVerticalRatio")
            guard abs(visible.maxX-frame.maxX-xRatio*(visible.width-frame.width))<2, abs(visible.maxY-frame.maxY-yRatio*(visible.height-frame.height))<2 else { fail("remembered edge position after restart: \(frame)") }
            print("PASS window edge position is restored after restart"); app.restoreInputSource(); exit(0)
        }
        let source=NSRect(x:0,y:0,width:1000,height:800), target=NSRect(x:-1200,y:100,width:1200,height:900)
        let leftBottom=WindowPlacement.onScreen(NSRect(x:50,y:90,width:200,height:300),from:source,to:target)
        guard leftBottom == NSRect(x:-1137.5,y:208,width:200,height:300) else { fail("left/bottom anchor incorrect: \(leftBottom)") }
        let rightTop=WindowPlacement.onScreen(NSRect(x:740,y:460,width:200,height:300),from:source,to:target)
        guard rightTop == NSRect(x:-275,y:652,width:200,height:300) else { fail("right/top anchor incorrect: \(rightTop)") }
        for x in [CGFloat(0), 150, 400, 650, 800] {
            for y in [CGFloat(0), 100, 250, 400, 500] {
                let original=NSRect(x:x,y:y,width:200,height:300)
                let before=WindowPlacement.anchor(original,in:source)
                let mapped=WindowPlacement.onScreen(original,from:source,to:target)
                let after=WindowPlacement.anchor(mapped,in:target)
                guard abs(before.left-after.left)<0.000001, abs(before.right-after.right)<0.000001,
                      abs(before.top-after.top)<0.000001, abs(before.bottom-after.bottom)<0.000001 else { fail("four edge proportions changed after screen switch") }
                let restored=WindowPlacement.onScreen(mapped,from:target,to:source)
                guard abs(restored.minX-original.minX)<0.001, abs(restored.minY-original.minY)<0.001 else { fail("window position drifted after screen round trip") }
            }
        }
        let fill=WindowPlacement.anchor(NSRect(x:0,y:0,width:1000,height:800),in:source)
        guard fill.left==0.5, fill.right==0.5, fill.top==0.5, fill.bottom==0.5 else { fail("zero travel range is not handled") }
        let tiny=NSRect(x:30,y:-30,width:100,height:120)
        let fitted=WindowPlacement.onScreen(NSRect(x:740,y:460,width:200,height:300),from:source,to:tiny)
        guard tiny.contains(fitted), fitted.size == tiny.size else { fail("small screen fitting incorrect") }
        print("PASS four screen edges and fitting")
        if let destination=NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
           let other=NSScreen.screens.first(where: { $0 !== destination && $0.frame != destination.frame }) {
            let screen=other.visibleFrame
            let frame=NSRect(x:screen.maxX-360-45,y:screen.maxY-480-35,width:360,height:480)
            app.window.setFrame(frame,display:false)
            guard app.window.screen?.frame == other.frame else { fail("could not move isolated window to another screen") }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [self] in
                guard let saved=UserDefaults.standard.dictionary(forKey:"windowAnchor"),
                      abs((saved["right"] as? Double ?? -1)-45/(screen.width-360))<0.001,
                      abs((saved["top"] as? Double ?? -1)-35/(screen.height-480))<0.001,
                      abs((saved["left"] as? Double ?? -1)+(saved["right"] as? Double ?? -1)-1)<0.001,
                      abs((saved["bottom"] as? Double ?? -1)+(saved["top"] as? Double ?? -1)-1)<0.001 else { fail("window edge position was not saved: \(String(describing: UserDefaults.standard.dictionary(forKey: "windowAnchor"))) screen \(screen)") }
                UserDefaults.standard.set(true,forKey:"testHasMultipleScreens")
                UserDefaults.standard.set(45/(screen.width-360),forKey:"testHorizontalRatio"); UserDefaults.standard.set(35/(screen.height-480),forKey:"testVerticalRatio")
                app.window.orderOut(nil)
                let expected=WindowPlacement.onScreen(frame,from:screen,to:destination.visibleFrame)
                app.showWindow()
                let actual=app.window.frame
                guard abs(actual.minX-expected.minX)<2, abs(actual.minY-expected.minY)<2 else { fail("mouse-screen placement: expected \(expected), got \(actual)") }
                print("PASS actual multi-screen summon preserves edge percentages")
                for mode in [WindowPinMode.keepOpen, .alwaysOnTop] {
                    UserDefaults.standard.set(mode.rawValue, forKey: "windowPinMode")
                    mode.apply(to: app.window)
                    app.window.setFrame(frame, display: false)
                    guard app.window.isVisible, app.window.screen?.frame == other.frame else { fail("could not position visible pinned note") }
                    app.toggleWindow()
                    let actual = app.window.frame
                    guard app.window.isVisible, app.window.screen?.frame == destination.frame,
                          abs(actual.minX - expected.minX) < 2, abs(actual.minY - expected.minY) < 2 else {
                        fail("global shortcut did not relocate \(mode) to the pointer display: \(actual)")
                    }
                }
                print("PASS global shortcut moves both visible pin modes to the pointer display")
                testSettingsPreview([.off, .keepOpen, .alwaysOnTop])
            }
            return
        } else { print("SKIP real multi-screen summon: only one display available") }
        testSettingsPreview([.off, .keepOpen, .alwaysOnTop])
    }
    private func testSettingsPreview(_ modes: ArraySlice<WindowPinMode>) {
        guard let mode = modes.first else { testEscapeRevealsSettings(); return }
        app.settingsController?.window?.orderOut(nil)
        UserDefaults.standard.set(mode.rawValue, forKey: "windowPinMode")
        mode.apply(to: app.window)
        if mode == .off { app.window.orderOut(nil) }
        app.showSettings()
        app.hideWindow(automatically: true)
        later { [self] in
            guard app.window.isVisible, let settings = app.settingsController?.window, settings.isVisible,
                  settings.isKeyWindow, settings.level == app.window.level else {
                fail("settings did not keep \(mode) visible and editable")
            }
            if let screen = app.window.screen, screen.visibleFrame.width >= settings.frame.width {
                let left = app.window.frame.minX - screen.visibleFrame.minX
                let right = screen.visibleFrame.maxX - app.window.frame.maxX
                if max(left, right) >= settings.frame.width + 12 {
                    guard screen.visibleFrame.contains(settings.frame), !settings.frame.intersects(app.window.frame) else {
                        fail("settings overlap the note despite room beside it")
                    }
                }
            }
            print("PASS Settings keeps the \(mode) note visible for preview")
            if mode == .alwaysOnTop {
                UserDefaults.standard.set(WindowPinMode.off.rawValue, forKey: "windowPinMode")
                WindowPinMode.off.apply(to: app.window)
                settings.orderOut(nil)
            }
            testSettingsPreview(modes.dropFirst())
        }
    }
    private func testEscapeRevealsSettings() {
        app.showSettings()
        guard let settings = app.settingsController?.window, let noteScreen = app.window.screen else {
            fail("settings or note screen unavailable")
        }
        if let other = NSScreen.screens.first(where: { $0.frame != noteScreen.frame
            && $0.visibleFrame.width >= settings.frame.width && $0.visibleFrame.height >= settings.frame.height }) {
            settings.setFrameOrigin(NSPoint(x: other.visibleFrame.midX - settings.frame.width / 2,
                                            y: other.visibleFrame.midY - settings.frame.height / 2))
            guard settings.screen?.frame == other.frame else { fail("could not move settings to the other display") }
        }
        guard settings.collectionBehavior.contains(.moveToActiveSpace) else { fail("settings cannot follow the active Space") }
        let vimEnabled = app.vimEnabled()
        app.updateVimEnabled(false)
        focusNoteEditor { [self] in
            waitForJavaScript("document.getElementById('mode').hidden") { [self] in
                app.hideWindow(automatically: true)
                guard app.window.isKeyWindow else { fail("passive hiding raised Settings") }
                key(53, "\u{1b}")
                later { [self] in
                    guard app.window.isVisible, settings.isKeyWindow, settings.isOnActiveSpace,
                          settings.screen?.frame == app.window.screen?.frame else {
                        fail("Escape did not raise Settings on the note's display")
                    }
                    print("PASS Escape raises Settings on the note's display; passive hiding does not take focus")
                    app.updateVimEnabled(vimEnabled)
                    app.toggleWindow()
                    later { [self] in
                        guard app.window.isVisible, settings.isKeyWindow, settings.screen?.frame == app.window.screen?.frame else {
                            fail("global shortcut did not bring the note and Settings together")
                        }
                        print("PASS the global shortcut brings open Settings forward with the note")
                        app.restoreInputSource(); exit(0)
                    }
                }
            }
        }
    }
    static func startToolbarCursor(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testToolbarCursor(0,original:CGEvent(source:nil)?.location ?? .zero) }
    }
    private func testToolbarCursor(_ index: Int, original: CGPoint) {
        guard AXIsProcessTrusted() else { print("SKIP native cursor test: Accessibility permission unavailable"); exit(0) }
        guard let root=app.window.contentView, let primary=NSScreen.screens.first else { CGWarpMouseCursorPosition(original); fail("cursor test screen unavailable") }
        guard app.toolbarDrag.buttonRects.count == 7 else { CGWarpMouseCursorPosition(original); fail("cursor test button regions unavailable") }
        func center(_ index: Int) -> NSPoint {
            let rect = app.toolbarDrag.buttonRects[index]
            return NSPoint(x: rect.midX, y: root.bounds.height - rect.midY)
        }
        let editor = NSPoint(x: root.bounds.midX, y: root.bounds.height - 110)
        let gap = NSPoint(x: root.bounds.midX, y: root.bounds.height - 25)
        let strip = NSPoint(x: center(0).x, y: root.bounds.height - 5)
        let steps: [(point: NSPoint, cursor: NSCursor, hovered: String)] = [
            (editor, .iBeam, ""), (gap, .arrow, ""),
            (center(2), .pointingHand, "next"), (gap, .arrow, ""),
            (center(0), .pointingHand, "previous"), (strip, .arrow, ""),
            (center(1), .pointingHand, "position"), (gap, .arrow, ""),
            (center(3), .pointingHand, "search"), (editor, .iBeam, "")
        ]
        guard index < steps.count else {
            CGWarpMouseCursorPosition(original)
            print("PASS pointer and hover clear across navigation buttons, drag gaps, top strip and editor")
            app.restoreInputSource(); exit(0)
        }
        let step = steps[index]
        let screen = app.window.convertPoint(toScreen: step.point)
        let location = CGPoint(x: screen.x, y: primary.frame.maxY - screen.y)
        CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:location,mouseButton:.left)?.post(tap:.cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { [self] in
            let pointerMatches = NSCursor.currentSystem?.image.tiffRepresentation == step.cursor.image.tiffRepresentation
            app.web.evaluateJavaScript("document.querySelector('header button:hover')?.id ?? ''") { [self] value, error in
                guard pointerMatches, error == nil, value as? String == step.hovered else {
                    CGWarpMouseCursorPosition(original)
                    fail("hover at step \(index): expected '\(step.hovered)', got \(String(describing: value)), pointer matches: \(pointerMatches)")
                }
                let advance = { [self] in testToolbarCursor(index + 1, original: original) }
                if step.hovered == "next" {
                    // Wait for WebKit to process the click before sending the
                    // next mouse move through the system event queue.
                    clickToolbarButton(2)
                    waitForJavaScript("document.getElementById('next').disabled", advance)
                } else {
                    advance()
                }
            }
        }
    }
    static func startRealToolbarDrag(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testRealToolbarDrag(0, original: CGEvent(source:nil)?.location ?? .zero) }
    }
    private func testRealToolbarDrag(_ index: Int, original: CGPoint) {
        guard AXIsProcessTrusted() else { print("SKIP real toolbar drag: Accessibility permission unavailable"); exit(0) }
        guard index<6 else { CGWarpMouseCursorPosition(original); print("PASS real mouse drags across toolbar gaps, top strip and gaps around the page button"); app.restoreInputSource(); exit(0) }
        guard let root=app.window.contentView, let screen=app.window.screen, let primary=NSScreen.screens.first else { CGWarpMouseCursorPosition(original); fail("screen not available") }
        let buttons=app.toolbarDrag.buttonRects
        guard buttons.count==7 else { CGWarpMouseCursorPosition(original); fail("toolbar buttons unavailable") }
        // Use the actual gaps. With compact margins a fixed 8pt inset
        // lands on the first navigation button instead of the drag region.
        let positions: [CGPoint] = [
            CGPoint(x: buttons[0].minX / 2, y: 28),
            CGPoint(x: (buttons[0].maxX + buttons[1].minX) / 2, y: 28),
            CGPoint(x: (buttons[2].maxX + buttons[3].minX) / 2, y: 28),
            CGPoint(x: (buttons[3].maxX + buttons[4].minX) / 2, y: 28),
            CGPoint(x: root.bounds.midX, y: 5),
            CGPoint(x: (buttons[6].maxX + root.bounds.maxX) / 2, y: 28)
        ]
        let point=positions[index]
        guard root.hitTest(NSPoint(x:point.x,y:root.bounds.height-point.y)) is ToolbarDragView else { CGWarpMouseCursorPosition(original); fail("real drag start is not draggable at \(point)") }
        let before=app.window.frame, viewPoint=NSPoint(x:point.x,y:root.bounds.height-point.y)
        let appKitPoint=app.window.convertPoint(toScreen:viewPoint)
        let start=CGPoint(x:appKitPoint.x,y:primary.frame.maxY-appKitPoint.y)
        let dx: CGFloat = before.maxX+36 < screen.visibleFrame.maxX ? 30 : -30
        let dy: CGFloat = before.minY-24 > screen.visibleFrame.minY ? 18 : -18
        DispatchQueue.global(qos:.userInitiated).async {
            func post(_ type: CGEventType, _ position: CGPoint) { CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:position,mouseButton:.left)?.post(tap:.cghidEventTap) }
            post(.mouseMoved,start); usleep(100_000); post(.leftMouseDown,start); usleep(100_000)
            for step in 1...6 { post(.leftMouseDragged,CGPoint(x:start.x+dx*CGFloat(step)/6,y:start.y+dy*CGFloat(step)/6)); usleep(50_000) }
            post(.leftMouseUp,CGPoint(x:start.x+dx,y:start.y+dy))
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { [self] in
                let after=app.window.frame
                guard abs(after.minX-before.minX)>10 || abs(after.minY-before.minY)>10 else { CGWarpMouseCursorPosition(original); fail("real drag did not move window at \(point)") }
                testRealToolbarDrag(index+1,original:original)
            }
        }
    }
    static func startHeaderDrag(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testHeaderHitRegions(0) }
    }
    private func testHeaderHitRegions(_ index: Int) {
        let widths: [CGFloat] = [300, 480, 680]
        guard index < widths.count else { testToolbarDynamicLayout(); return }
        app.window.setContentSize(NSSize(width:widths[index],height:500))
        DispatchQueue.main.asyncAfter(deadline: .now()+0.4) { [self] in
            guard let root=app.window.contentView else { fail("missing window content") }
            let overlay=app.toolbarDrag!
            guard overlay.buttonRects.count==7, abs(overlay.measuredWidth-root.bounds.width)<1 else { fail("toolbar layout not synchronized") }
            var draggable=0, buttons=0
            for y in stride(from: CGFloat(2), through: 44, by: 4) {
                for x in stride(from: CGFloat(2), through: root.bounds.width-2, by: 4) {
                    let local=NSPoint(x:x,y:y), expectedButton=overlay.buttonRects.contains { $0.insetBy(dx: -0.3, dy: -0.3).contains(local) }
                    let closeToButton=overlay.buttonRects.contains { $0.insetBy(dx: -1.5, dy: -1.5).contains(local) && !$0.insetBy(dx: 1.5, dy: 1.5).contains(local) }
                    if closeToButton { continue }
                    let hit=root.hitTest(NSPoint(x:x,y:root.bounds.height-y))
                    if expectedButton { buttons += 1; if hit is ToolbarDragView { fail("button covered at \(x), \(y)") } }
                    else { draggable += 1; if !(hit is ToolbarDragView) { fail("toolbar gap cannot drag at \(x), \(y)") } }
                }
            }
            guard buttons>20 && draggable>100 else { fail("toolbar test did not cover regions") }
            print("PASS toolbar button and drag regions at width \(Int(widths[index]))")
            testHeaderHitRegions(index+1)
        }
    }
    private func testToolbarDynamicLayout() {
        app.web.evaluateJavaScript("document.getElementById('position').textContent = '100000 / 100000'") { [self] _,error in
            guard error == nil else { fail("could not enlarge page number") }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [self] in
                app.web.evaluateJavaScript("document.getElementById('next').getBoundingClientRect().x") { [self] value,error in
                    guard error == nil, let x=value as? Double, abs(app.toolbarDrag.buttonRects[2].minX-x)<0.5 else { fail("toolbar button region did not follow page number width") }
                    print("PASS toolbar regions track changing page-number width")
                    app.web.evaluateJavaScript("document.getElementById('position').textContent = '1 / 2'") { [self] _,error in
                        guard error == nil else { fail("could not restore page number") }
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { [self] in testToolbarClicks() }
                    }
                }
            }
        }
    }
    private func clickToolbarButton(_ index: Int) {
        let rect=app.toolbarDrag.buttonRects[index], root=app.window.contentView!
        let pos=NSPoint(x:rect.midX,y:root.bounds.height-rect.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event=NSEvent.mouseEvent(with:type,location:pos,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:app.window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1) else { fail("cannot create mouse event") }
            app.window.sendEvent(event)
        }
    }
    private func testToolbarClicks() {
        clickToolbarButton(2)
        later { [self] in
            app.web.evaluateJavaScript("JSON.parse(window.exportNotesJSON()).selected") { [self] value,error in
                guard error == nil, value as? String == "second" else { fail("next button click: \(String(describing:value))") }
                clickToolbarButton(0); later { [self] in
                    app.web.evaluateJavaScript("JSON.parse(window.exportNotesJSON()).selected") { [self] value,error in
                        guard error == nil, value as? String == "first" else { fail("previous button click: \(String(describing:value))") }
                        clickToolbarButton(4); later { [self] in
                            app.web.evaluateJavaScript("JSON.parse(window.exportNotesJSON()).notes.length") { [self] value,error in
                                guard error == nil, value as? Int == 3 else { fail("new button click: \(String(describing:value))") }
                                app.web.evaluateJavaScript("window.confirm = () => { window.__deleteAsked = true; return false; }; true") { [self] _,error in
                                    guard error == nil else { fail("could not set up delete confirmation") }
                                    clickToolbarButton(6); later { [self] in
                                        app.web.evaluateJavaScript("if (!document.getElementById('more-panel').hidden) document.getElementById('delete').click()")
                                        waitForNoteCount(2) { [self] in
                                            app.web.evaluateJavaScript("[window.__deleteAsked === true, JSON.parse(window.exportNotesJSON()).notes.length]") { [self] value,error in
                                                guard error == nil, let result=value as? [Any], result.count==2, result[0] as? Bool == false, result[1] as? Int == 2 else { fail("delete button did not delete without confirmation") }
                                                clickToolbarButton(3); later { [self] in
                                                    app.web.evaluateJavaScript("document.getElementById('search-panel').hidden") { [self] value,error in
                                                        guard error == nil, value as? Bool == false else { fail("search button did not open search") }
                                                        print("PASS native toolbar mouse clicks, search and delete from More")
                                                        key(53, "\u{1b}")
                                                        waitForJavaScript("document.getElementById('search-panel').hidden") { [self] in testPinnedWindow() }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    private func testPinnedWindow() {
        clickToolbarButton(5)
        waitForWindowPinMode(.keepOpen) { [self] in
            app.toggleWindow()
            key(34, "i")
            waitForJavaScript("document.getElementById('mode').textContent === 'INSERT'") { [self] in
                key(53, "\u{1b}")
                waitForJavaScript("document.getElementById('mode').textContent === 'NORMAL'") { [self] in
                    key(53, "\u{1b}")
                    later { [self] in
                        app.web.evaluateJavaScript("document.getElementById('escape-hint').hidden") { [self] value, error in
                            guard error == nil, value as? Bool == true, app.window.isVisible else { fail("pinned Vim Escape showed a hint or hid the window") }
                            key(53, "\u{1b}")
                            app.updateVimEnabled(false)
                            testPinnedPlainEscape()
                        }
                    }
                }
            }
        }
    }
    private func testPinnedPlainEscape() {
        waitForJavaScript("document.getElementById('mode').hidden") { [self] in
            key(53, "\u{1b}")
            later { [self] in
                guard app.window.isVisible else { fail("Escape hid the pinned window") }
                closePinnedWindow { [self] in testAlwaysOnTop() }
            }
        }
    }
    private func closePinnedWindow(_ completion: @escaping () -> Void) {
        guard let close = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window.windowNumber,
                                           context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13),
              NSApp.mainMenu?.performKeyEquivalent(with: close) == true else { fail("Cmd-W was not handled") }
        later { [self] in
            guard !app.window.isVisible else { fail("Cmd-W did not close the pinned window") }
            focusNoteEditor(completion)
        }
    }
    private func waitForWindowPinMode(_ mode: WindowPinMode, _ completion: @escaping () -> Void) {
        let top = mode == .alwaysOnTop
        let upright = mode != .off
        waitForJavaScript("""
            document.getElementById('pin-window').dataset.mode === '\(mode.rawValue)' &&
            document.getElementById('pin-window').getAttribute('aria-label') === '\(L("windowPin." + mode.rawValue))' &&
            (getComputedStyle(document.querySelector('#pin-window svg')).transform === 'none') === \(upright) &&
            (getComputedStyle(document.querySelector('#pin-window .pin-head')).fill !== 'none') === \(top) &&
            document.querySelectorAll('#pin-window svg path').length === 2
            """) { [self] in
            later { [self] in
                guard UserDefaults.standard.string(forKey: "windowPinMode") == mode.rawValue,
                      app.window.level == (top ? .floating : .normal),
                      app.window.collectionBehavior.contains(.canJoinAllSpaces) == top else {
                    fail("wrong native pin mode or preference: \(mode)")
                }
                completion()
            }
        }
    }
    private func testAlwaysOnTop() {
        key(17, "T", "t", [.command, .shift])
        waitForWindowPinMode(.alwaysOnTop) { [self] in
            key(53, "\u{1b}")
            app.hideWindow(automatically: true)
            later { [self] in
                guard app.window.isVisible else { fail("automatic hiding closed the Always on Top window") }
                closePinnedWindow { [self] in
                    chooseTestCommand("pin window") { [self] in testUnpinnedWindow() }
                }
            }
        }
    }
    private func testUnpinnedWindow() {
        waitForWindowPinMode(.off) { [self] in
            key(53, "\u{1b}")
            later { [self] in
                guard !app.window.isVisible else { fail("Escape did not close the unpinned window") }
                print("PASS three pin modes through toolbar, Cmd-Shift-T, and palette; Escape and Cmd-W")
                app.restoreInputSource(); exit(0)
            }
        }
    }
    #endif
    static func startSettingsAccent(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app)
        running?.focusNoteEditor { running?.testSettingsAccent() }
    }
    static func startCodeLineNumbers(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app)
        running?.focusNoteEditor { running?.testCodeLineNumbers() }
    }
    private func testCodeLineNumbers() {
        app.showSettings()
        guard let settings = app.settingsController else { fail("line number settings unavailable") }
        settings.select(.edit)
        guard settings.testEditingControlsVisible() else { fail("line number switches are clipped") }
        let restarted = NativeBatch.environment["INKFLIT_TEST_NUMBER_PREFS_RESTART"] == "1"
        let absolute = [1, 2, 3, 4, 1, 2]
        guard settings.testCodeLineNumberControls(enabled: restarted, relative: restarted) else {
            fail("line number preferences on open")
        }
        if restarted {
            waitForNumbers(absolute) { [self] in
                print("PASS code line number preferences survive restart")
                app.restoreInputSource(); return NativeBatch.finish(app)
            }
            return
        }
        waitForNumbers([]) { [self] in
            settings.testToggleCodeLineNumbers()
            guard settings.testCodeLineNumberControls(enabled: true, relative: false) else { fail("relative switch did not enable") }
            waitForNumbers(absolute) { [self] in
                settings.testToggleCodeLineNumbers(relative: true)
                guard settings.testCodeLineNumberControls(enabled: true, relative: true) else { fail("relative switch did not save") }
                settings.window?.orderOut(nil)
                focusNoteEditor { [self] in
                    sequence([{ self.key(21, "4") }, { self.key(38, "j") }]) { [self] in
                        waitForNumbers([2, 1, 3, 1, 1, 2]) { [self] in
                            sequence([{ self.key(38, "j") }]) { [self] in
                                waitForNumbers([3, 2, 1, 4, 1, 2]) { [self] in
                                    testToggleNumbersAndChangeNote(settings)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    private func testToggleNumbersAndChangeNote(_ settings: SettingsController) {
        let script = """
        const input = document.getElementById('command-input');
        const search = query => {
          input.value = query;
          input.dispatchEvent(new Event('input', { bubbles: true }));
        };
        const row = (title, current = false) => [...document.querySelectorAll('#command-results .command-row')]
          .find(row => row.querySelector('.palette-row-title').textContent === title
            && (!current || row.getAttribute('aria-current') === 'true'));
        const waitFor = async (read, description) => {
          for (let attempt = 0; attempt < 40; attempt++) {
            const value = read();
            if (value) return value;
            await new Promise(resolve => setTimeout(resolve, 30));
          }
          throw Error(description);
        };
        const numbers = () => [...document.querySelectorAll('.cm-code-numbered-line')].map(line => line.dataset.codeLineNumber).join(',');
        const mainOn = main + '：' + on, mainOff = main + '：' + off;
        const relativeOn = relative + '：' + on, relativeOff = relative + '：' + off;

        window.openCommands();
        search('code line numbers');
        await waitFor(() => row(mainOn, true), 'code line numbers on');
        row(mainOff).click();
        await waitFor(() => numbers() === '', 'code line numbers hidden');

        window.openCommands();
        search('code line numbers');
        await waitFor(() => row(mainOff, true), 'code line numbers off');
        search('relative line numbers');
        if (row(relative)) throw Error('relative command available while line numbers are off');
        search('code line numbers');
        row(mainOn).click();
        await waitFor(() => numbers() === '3,2,1,4,1,2', 'relative preference restored');

        window.openCommands();
        search('relative line numbers');
        await waitFor(() => row(relativeOn, true), 'relative line numbers on');
        row(relativeOff).click();
        await waitFor(() => numbers() === '1,2,3,4,1,2', 'absolute line numbers restored');

        window.openCommands();
        search('relative line numbers');
        await waitFor(() => row(relativeOff, true), 'relative line numbers off');
        row(relativeOn).click();
        return true;
        """
        let labels = ["main": L("settings.codeLineNumbers"), "relative": L("settings.relativeCodeLineNumbers"),
                      "on": L("palette.on"), "off": L("settings.off")]
        app.web.callAsyncJavaScript(script, arguments: labels, in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("line number commands: \(error)") }
            waitForNumbers([3, 2, 1, 4, 1, 2]) { [self] in
                guard settings.testCodeLineNumberControls(enabled: true, relative: true) else { fail("palette did not sync with Settings") }
                app.web.evaluateJavaScript("window.inkflitSelectNote('whole-code')") { [self] _, _ in
                    // The whole-note mode header is editable and starts with the cursor on it.
                    waitForNumbers([1, 2, 3]) { [self] in
                        print("PASS code line number gutter, settings and palette dependency, relative numbers and note switching")
                        app.restoreInputSource(); return NativeBatch.finish(app)
                    }
                }
            }
        }
    }
    private func waitForNumbers(_ expected: [Int], _ completion: @escaping () -> Void) {
        waitForJavaScript("""
        (() => {
          const lines = [...document.querySelectorAll('.cm-code-numbered-line')];
          if (JSON.stringify(lines.map(line => Number(line.dataset.codeLineNumber))) !== JSON.stringify(\(expected))) return false;
          if (lines.length && ![...document.fonts].some(face => face.family.includes('Space Mono') && face.status === 'loaded')) return false;
          return lines.every(line => {
            const number = line.dataset.codeLineNumber;
            const gutter = getComputedStyle(line, '::after');
            const surface = getComputedStyle(line, '::before');
            const padding = parseFloat(getComputedStyle(line).paddingInlineStart);
            return line.classList.contains('cm-code-line')
              && gutter.content === '"' + number + '"'
              && gutter.fontFamily.includes('Space Mono')
              && gutter.backgroundColor !== 'rgba(0, 0, 0, 0)'
              && gutter.backgroundColor !== surface.backgroundColor
              && Math.abs(parseFloat(gutter.height) - line.getBoundingClientRect().height) < 1
              && parseFloat(gutter.width) < padding;
          });
        })()
        """, completion)
    }
    private func testSettingsAccent() {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        guard let screen = NSScreen.main, !app.window.isKeyWindow else { fail("no reference screen for offscreen window") }
        #else
        guard let screen = app.window.screen else { fail("no screen for note window") }
        #endif
        let visible = screen.visibleFrame
        let defaultSize = WindowPlacement.defaultSize(in: visible.size)
        let defaults = UserDefaults.standard
        let size = NSSize(width: defaultSize.width - 24, height: defaultSize.height - 32)
        app.window.setFrame(NSRect(origin: app.window.frame.origin, size: size), display: false)
        guard defaults.dictionary(forKey: "windowSize") != nil else { fail("custom size was not saved") }
        app.showSettings()
        guard let settings=app.settingsController else { fail("settings unavailable") }
        guard settings.testSettingsNavigation() else { fail("Settings sidebar or navigation history is out of sync") }
        guard settings.testAboutControls() else { fail("About must show the bundle version and open Help") }
        print("PASS About shows the running bundle version and opens Help")
        func aboutIcon(_ view: NSView) -> NSButton? {
            if view is PaperBoatView { return view.subviews.first as? NSButton }
            return view.subviews.lazy.compactMap(aboutIcon).first
        }
        guard let root = settings.window?.contentView, let icon = aboutIcon(root) else { fail("About icon missing") }
        for _ in 0..<6 { icon.performClick(nil) }
        guard !icon.isHidden else { fail("Paper boat departed early") }
        icon.performClick(nil)
        guard icon.isHidden else { fail("Seventh click did not launch the paper boat") }
        // Reproduce the pressed appearance left by a click during the transition.
        icon.highlight(true)
        settings.testSelectSettingsTab(1)
        guard !icon.isHidden, icon.cell?.isHighlighted == false, icon.state == .off else {
            fail("Leaving About must restore the unpressed icon")
        }
        print("PASS Seven About clicks launch the paper boat and navigation resets it")
        guard settings.testEditingControlsVisible() else { fail("font or window-size controls are clipped") }
        let previousAnchor = defaults.dictionary(forKey: "windowAnchor") as? [String: Double]
        settings.testResetWindowSize()
        guard app.window.frame.size == defaultSize, defaults.object(forKey: "windowSize") == nil,
              defaults.dictionary(forKey: "windowAnchor") as? [String: Double] == previousAnchor else {
            fail("reset did not restore the default size and preserve the window anchor")
        }
        print("PASS Reset restores default window size and preserves position")
        guard app.window.contentView?.subviews.contains(where: { $0 is NSVisualEffectView }) == false,
              EditorColorTheme.all.count == 12 else { fail("expected twelve themes on an opaque note") }
        let restarting = NativeBatch.environment["INKFLIT_TEST_THEME_RESTART"] == "1"
        let options = app.editorTypography()
        guard [options.systemBody, options.focusWriting, options.attachmentNames].allSatisfy({ $0 == restarting }) else {
            fail("wrong reading options on launch")
        }
        if !restarting { settings.testToggleReadingOptions() }
        let initial = restarting ? "dracula" : "github-light"
        guard EditorColorTheme.current.id == initial else { fail("wrong initial theme") }
        waitForJavaScript("['systemBody','focusWriting','attachmentNames'].every(key => document.documentElement.dataset[key] === 'true')") { [self] in
            print("PASS reading options apply to editor" + (restarting ? " after restart" : " after toggling"))
            checkAppliedTheme(EditorColorTheme.current) { [self] in
                if restarting { print("PASS selected theme survives restart"); app.restoreInputSource(); return NativeBatch.finish(app) }
                testThemePicker(0, settings)
            }
        }
    }

    private func checkAppliedTheme(_ theme: EditorColorTheme, _ completion: @escaping () -> Void) {
        let dark = theme.appearance == "dark"
        guard (app.window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) == dark,
              app.web.underPageBackgroundColor == theme.paper else { fail("native theme mismatch: \(theme.name)") }
        waitForJavaScript("""
          document.documentElement.dataset.editorTheme === '\(theme.id)' &&
          getComputedStyle(document.documentElement).colorScheme.includes('\(theme.appearance)') &&
          getComputedStyle(document.documentElement).getPropertyValue('--ui-paper').trim() === '\(theme.ui["paper"]!)' &&
          [...document.querySelectorAll('#shortcut kbd')].map(key => key.textContent).join('|') === '⌃|⌥|Space' &&
          document.querySelectorAll('#command-panel .palette-keys > kbd + [aria-hidden=true] + kbd').length === 3 &&
          [...document.querySelector('#command-panel .palette-keys').children].map(el =>
            el.textContent.trim()).join('|') === '↑|·|↓|·|↵|·|Esc' &&
          ['backgroundColor','color','borderBottomWidth','borderRadius','paddingLeft','fontSize'].every(property =>
            getComputedStyle(document.querySelector('#shortcut kbd'))[property] ===
            getComputedStyle(document.querySelector('#command-panel .palette-keys kbd'))[property]) &&
          !document.querySelector('.note-background') && !window.setUIAppearance && !window.setCodeTheme
          """, completion)
    }

    private func testThemePicker(_ index: Int, _ settings: SettingsController) {
        if index == EditorColorTheme.all.count {
            print("PASS all settings themes apply to AppKit and the editor")
            app.showWindow()
            focusNoteEditor { [self] in
                key(35, "P", "p", [.command, .shift])
                waitForJavaScript("!document.getElementById('command-panel').hidden") { [self] in
                    testThemePreview()
                }
            }
            return
        }
        let theme = EditorColorTheme.all[index]
        guard settings.testSelectColorTheme(theme.id), EditorColorTheme.current.id == theme.id else { fail("theme picker") }
        checkAppliedTheme(theme) { [self] in testThemePicker(index + 1, settings) }
    }
    private func testThemePreview() {
        let saved = EditorColorTheme.current
        let papers = Dictionary(uniqueKeysWithValues: EditorColorTheme.all.map { ($0.id, $0.ui["paper"]!) })
        NativeBatch.task(.editorTask) { [self] in
            do {
                _ = try await app.web.callAsyncJavaScript("""
                    const root = document.documentElement, input = document.getElementById('command-input');
                    const selected = () => document.querySelector('.command-row[aria-selected=true]');
                    const filter = query => { input.value = query; input.dispatchEvent(new Event('input')); };
                    const press = key => input.dispatchEvent(new KeyboardEvent('keydown', {key, bubbles:true, cancelable:true}));
                    const verify = preview => {
                      const paper = getComputedStyle(root).getPropertyValue('--ui-paper').trim();
                      if (root.dataset.editorTheme !== saved || root.dataset.previewTheme !== preview ||
                          paper !== papers[preview ?? saved]) throw Error('theme mismatch at ' + preview + ' / ' + paper);
                    };
                    filter('color theme'); press('Enter');
                    verify(saved);
                    const checked = selected();
                    if (!checked.matches('[aria-current=true]')) throw Error('missing saved theme');
                    press('ArrowDown'); verify('github-light');
                    if (!checked.matches('[aria-current=true]')) throw Error('preview moved checkmark');
                    const target = [...document.querySelectorAll('.command-row')].find(row => row.textContent.includes('Dracula'));
                    target.dispatchEvent(new PointerEvent('pointermove', {bubbles:true}));
                    verify('dracula');
                    if (selected() !== target) throw Error('pointer did not select theme');
                    filter('no-such-theme'); verify(undefined);
                    filter('Dracula'); verify('dracula');
                    press('Escape'); verify(undefined);
                    filter('Dracula'); verify('dracula');
                    window.openNoteSearch(); verify(undefined);
                    window.openCommands(); filter('Dracula'); verify('dracula');
                    """, arguments: ["papers": papers, "saved": saved.id], contentWorld: .page)
                guard EditorColorTheme.current.id == saved.id, app.web.underPageBackgroundColor == saved.paper
                    else { fail("preview changed the saved theme") }
                print("PASS palette theme preview, keyboard, pointer, filtering, cancel and switching panels")
                _ = try await app.web.callAsyncJavaScript("""
                    document.querySelector('.command-row[aria-selected=true]').click();
                    const panel = document.getElementById('command-panel');
                    if (!panel.hidden || document.documentElement.dataset.previewTheme) throw Error('preview still open');
                    // Check keycap colors on the visible panel. WebKit can cache inherited
                    // colors on hidden descendants until they participate in layout again.
                    window.openCommands();
                    if (!panel.getClientRects().length) throw Error('palette did not reopen');
                    """, contentWorld: .page)
                guard EditorColorTheme.current.id == "dracula" else { fail("command did not save theme") }
                checkAppliedTheme(EditorColorTheme.current) { [self] in
                    print("PASS Cmd-Shift-P switches to a theme by name")
                    app.restoreInputSource(); return NativeBatch.finish(app)
                }
            } catch { fail("theme preview: \(error)") }
        }
    }
    static func startBlockCalculation(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testVariableHighlightEditing() }
    }
    private func testVariableHighlightEditing() {
        key(7,"x"); later { [self] in
            app.web.evaluateJavaScript("[...document.querySelectorAll('.cm-calc-line .tok-variableName')].map(x=>x.textContent)") { [self] value,error in
                guard error == nil, let markers=value as? [String], markers == ["rice"] else { fail("variable highlighting after editing definition: \(String(describing:value))") }
                key(32,"u"); later { [self] in
                    app.web.evaluateJavaScript("[...document.querySelectorAll('.cm-calc-line .tok-variableName')].map(x=>x.textContent)") { [self] value,error in
                        guard error == nil, let markers=value as? [String], markers == ["price", "price"] else { fail("variable highlighting after undo: \(String(describing:value))") }
                        print("PASS variable highlighting updates after edit and undo")
                        checkCalculation("math")
                    }
                }
            }
        }
    }
    private func checkCalculation(_ mode: String) {
        let body="price: 80\nprice * 2 =\n10 km to mi ="
        content { [self] text in
            expect(text,":::inkflit \(mode)\n\(body)\n:::end","\(mode) preserves block body")
            let markers = mode == "math" ? ["price", "price"] : []
            app.web.evaluateJavaScript("[...document.querySelectorAll('.cm-calc-line .tok-variableName')].map(x=>x.textContent)") { [self] value,error in
                guard error == nil, value as? [String] == markers else { fail("variable highlighting for \(mode)") }
                self.checkCalculationResults(mode)
            }
        }
    }
    private func checkCalculationResults(_ mode: String) {
            app.web.evaluateJavaScript("[...document.querySelectorAll('.calculation-result')].map(x=>x.textContent.trim())") { [self] value,error in
                guard error == nil, let results=value as? [String] else { fail("cannot read calculation results") }
                if mode == "math" {
                    guard results.count == 2, results[0] == "160", results[1].contains("6.213711922 mi") else { fail("math results: \(results)") }
                    if NativeBatch.environment["INKFLIT_CALC_RETURNED"] == "1" { app.restoreInputSource(); return NativeBatch.finish(app) }
                    switchCalculation(to:"sum")
                } else if mode == "sum" {
                    guard results.count == 1, results[0].contains("92"), results[0].contains("3") else { fail("sum results: \(results)") }
                    switchCalculation(to:"avg")
                } else {
                    guard results.count == 1, results[0].contains("30.66666667"), results[0].contains("3") else { fail("average results: \(results)") }
                    switchCalculation(to:"math", finish:true)
                }
            }
    }
    private func switchCalculation(to mode: String, finish: Bool = false) {
        let script="""
        (()=>{ document.querySelector('.block-type')?.click(); const item=[...document.querySelectorAll('.block-menu-item')].find(x=>x.querySelector('kbd')?.textContent==='\(mode)'); if(!item)return false; item.click(); return true; })()
        """
        app.web.evaluateJavaScript(script) { [self] value,error in
            guard error == nil, value as? Bool == true else { fail("cannot switch block to \(mode)") }
            later { [self] in
                if finish {
                    content { [self] text in
                        expect(text,":::inkflit math\nprice: 80\nprice * 2 =\n10 km to mi =\n:::end","return to math preserves block body")
                        app.web.evaluateJavaScript("[...document.querySelectorAll('.calculation-result')].map(x=>x.textContent.trim())") { [self] value,error in
                            guard error == nil, let results=value as? [String], results.count==2, results[0]=="160", results[1].contains("6.213711922 mi") else { fail("math results after switching back: \(String(describing:value))") }
                            app.web.evaluateJavaScript("[...document.querySelectorAll('.cm-calc-line .tok-variableName')].map(x=>x.textContent)") { [self] value,error in
                                guard error == nil, let markers=value as? [String], markers == ["price", "price"] else { fail("variable highlighting not restored after switching back: \(String(describing:value))") }
                                print("PASS native block type switch refreshes results, highlighting and preserves content")
                                testMathCodeTheme()
                            }
                        }
                    }
                } else { checkCalculation(mode) }
            }
        }
    }
    private func testMathCodeTheme() {
        app.web.evaluateJavaScript("window.inkflitSelectNote('style')") { [self] value, error in
            guard error == nil, value as? Bool == true else { fail("select math style fixture") }
            let codeSelector = ".cm-code-line:not(.cm-calc-line)"
            waitForJavaScript("!!document.querySelector('\(codeSelector) .tok-variableName')") { [self] in
                let script = """
                (() => {
                  const find = (selector, text) => [...document.querySelectorAll(selector)].filter(node => node.textContent === text);
                  const code = '\(codeSelector)', math = '.cm-calc-line';
                  const [reference] = find(code + ' .tok-variableName', 'price');
                  const [keyword] = find(code + ' .tok-keyword', 'const');
                  const [assignment] = find(code + ' .tok-operator', '=');
                  const variables = find(math + ' .tok-variableName', 'price');
                  const [usd] = find(math + ' .tok-keyword', 'USD'), [km] = find(math + ' .tok-keyword', 'km');
                  const [equals] = find(math + ' .tok-operator', '=');
                  if (!reference || !keyword || !assignment || variables.length !== 2 || !usd || !km || !equals) return 'missing tokens';
                  const sameStyle = (left, right) => {
                    const a = getComputedStyle(left), b = getComputedStyle(right);
                    return a.color === b.color && a.fontWeight === b.fontWeight;
                  };
                  if (!variables.every(node => sameStyle(node, reference)) || !sameStyle(usd, km) ||
                      !sameStyle(km, keyword) || !sameStyle(equals, assignment)) return 'math styles differ';
                  return 'ok';
                })()
                """
                app.web.evaluateJavaScript(script) { [self] value, error in
                    guard error == nil, value as? String == "ok" else { fail("math and code token styles differ: \(String(describing: value)) \(String(describing: error))") }
                    print("PASS native math variables, currency, units and equals match code colors and weights")
                    app.restoreInputSource(); return NativeBatch.finish(app)
                }
            }
        }
    }
    static func startSnippets(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app);app.showWindow()
        running?.focusNoteEditor { running?.testSnippets() }
    }
    /// Types "@ip" in the real page: previews must come from the network and from
    /// the app, not only in a browser.
    private func testSnippets() {
        let rows = "[...document.querySelectorAll('.cm-tooltip-autocomplete li')].map(li=>[li.querySelector('.cm-completionLabel')?.textContent,li.querySelector('.cm-completionDetail')?.textContent])"
        sequence([{ self.key(34,"i") }, { self.key(19,"@","2",.shift) }, { self.key(34,"i") }, { self.key(35,"p") }]) { [self] in
            waitForJavaScript("\(rows).some(row => /^\\d+\\.\\d+\\.\\d+\\.\\d+$/.test(row[1]))", timeout: 8) { [self] in
                app.web.evaluateJavaScript(rows) { [self] value,error in
                    // "@ip" opens the whole group; one of its rows previews the public IPv4.
                    guard error == nil, let list = value as? [[Any]], list.count == 4,
                          list.contains(where: { ($0.last as? String)?.range(of: #"^\d+\.\d+\.\d+\.\d+$"#, options: .regularExpression) != nil }) else { fail("@ip previews missing in the app") }
                    print("PASS native public IP preview")
                    testUserSnippets()
                }
            }
        }
    }
    /// Settings → Snippets writes snippets.json and the note window offers the rows.
    private func testUserSnippets() {
        key(53,"\u{1b}"); key(53,"\u{1b}")
        app.showSettings()
        guard let settings = app.settingsController else { fail("settings missing") }
        guard settings.testTabCount() == SettingsController.Tab.allCases.count else { fail("settings tabs are missing") }
        #if INKFLIT_INTERACTIVE
        if let directory = NativeBatch.environment["INKFLIT_SETTINGS_CAPTURE_DIR"], !directory.isEmpty {
            for tab in [SettingsController.Tab.general, .appearance, .edit, .snippets, .data, .mcp] {
                settings.select(tab); settings.window?.contentView?.layoutSubtreeIfNeeded(); settings.window?.displayIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                // screencapture draws the real window, text and controls included.
                let capture = Process(); capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-l\(settings.window?.windowNumber ?? 0)", "\(directory)/settings-\(tab.rawValue).png"]
                do { try capture.run() } catch { fail("could not run settings capture: \(error)") }
                capture.waitUntilExit()
                guard capture.terminationStatus == 0 else { fail("settings capture failed") }
            }
        }
        #endif
        settings.select(.snippets)
        let editor = settings.testSnippetsEditor()
        guard editor.testIsEditable(), editor.testRows().isEmpty else { fail("snippets editor should start empty") }
        editor.testAdd(trigger: "addr", content: "Home")
        editor.testAdd(trigger: "addr", content: "first")
        editor.testEditSelectedContent("Office\nFloor 3")
        editor.testAdd(trigger: "Bad trigger", content: "ignored")
        let directory = app.storageURL.deletingLastPathComponent()
        guard let saved = try? NoteFiles.readSnippets(directory), saved == [UserSnippet(trigger: "addr", content: "Home"), UserSnippet(trigger: "addr", content: "Office\nFloor 3")] else { fail("snippets.json: \(String(describing: try? NoteFiles.readSnippets(directory)))") }
        guard editor.testStatus() == L("settings.snippetInvalidTrigger") else { fail("status after saving: \(editor.testStatus())") }
        print("PASS native snippets settings save")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        func hasPlaceholder(_ token: String, in menu: NSMenu?) -> Bool {
            menu?.items.contains { ($0.representedObject as? String) == token } == true
        }
        guard let menu = editor.testPlaceholderMenu(),
              hasPlaceholder("ipv4", in: menu.item(withTitle: "@ip")?.submenu),
              hasPlaceholder("date#2", in: menu.item(withTitle: "@date")?.submenu),
              hasPlaceholder("timesec", in: menu.item(withTitle: "@time")?.submenu),
              hasPlaceholder("sqrt", in: menu.item(withTitle: "@fn")?.submenu),
              hasPlaceholder("usd", in: menu.item(withTitle: "@cur")?.submenu),
              let units = menu.item(withTitle: "@unit")?.submenu,
              units.items.allSatisfy({ $0.submenu != nil }),
              hasPlaceholder("km", in: units.item(withTitle: L("snippet.unit.length"))?.submenu),
              hasPlaceholder("kg", in: units.item(withTitle: L("snippet.unit.mass"))?.submenu),
              let constants = menu.item(withTitle: "@const")?.submenu,
              hasPlaceholder("pi", in: constants.item(withTitle: L("snippet.const.math"))?.submenu),
              hasPlaceholder("speedoflight", in: constants.item(withTitle: L("snippet.const.science"))?.submenu)
        else { fail("placeholder menu groups or entries missing") }
        editor.testAdd(trigger: "ip4", content: "IP ")
        guard editor.testInsertPlaceholder("ipv4") == "IP {ipv4}", (try? NoteFiles.readSnippets(directory))?.last == UserSnippet(trigger: "ip4", content: "IP {ipv4}") else { fail("insert placeholder") }
        editor.testAdd(trigger: "fx", content: "10 ")
        guard editor.testInsertPlaceholder("usd") == "10 {usd}", (try? NoteFiles.readSnippets(directory))?.last == UserSnippet(trigger: "fx", content: "10 {usd}") else { fail("insert currency placeholder") }
        editor.testAdd(trigger: "distance", content: "10 ")
        guard editor.testInsertPlaceholder("km") == "10 {km}", (try? NoteFiles.readSnippets(directory))?.last == UserSnippet(trigger: "distance", content: "10 {km}") else { fail("insert unit placeholder from category submenu") }
        editor.testAdd(trigger: "circle", content: "2 * ")
        guard editor.testInsertPlaceholder("pi") == "2 * {pi}", (try? NoteFiles.readSnippets(directory))?.last == UserSnippet(trigger: "circle", content: "2 * {pi}") else { fail("insert constant placeholder from category submenu") }
        print("PASS native placeholder menu")
        settings.window?.orderOut(nil); app.showWindow()
        focusNoteEditor { [self] in
            sequence([{ self.key(31,"o") }, { self.key(19,"@","2",.shift) }, { self.key(0,"a") }, { self.key(2,"d") }, { self.key(2,"d") }, { self.key(15,"r") }]) { [self] in
                waitForJavaScript("document.querySelectorAll('.cm-tooltip-autocomplete li').length === 2") { [self] in
                    app.web.evaluateJavaScript("[...document.querySelectorAll('.cm-tooltip-autocomplete li')].map(li=>li.querySelector('.cm-completionDetail')?.textContent)") { [self] value,error in
                        guard error == nil, let details = value as? [String], details == ["Home", "Office …"] else { fail("@addr rows: \(String(describing: value))") }
                        print("PASS native user snippets in the editor")
                        testUnitCategoryCompletion()
                    }
                }
            }
        }
    }
    private func testUnitCategoryCompletion() {
        app.web.evaluateJavaScript("window.inkflitSelectNote('math')") { [self] value, error in
            guard error == nil, value as? Bool == true else { fail("could not select the math test note") }
            focusNoteEditor { [self] in
                sequence([
                    { self.key(5, "G", "g", .shift) }, { self.key(34, "i") },
                    { self.key(19, "@", "2", .shift) }, { self.key(32, "u") },
                    { self.key(45, "n") }, { self.key(34, "i") }, { self.key(0, "a") },
                ]) { [self] in
                    waitForSnippet("@unit-area") { [self] in
                        key(125, "\u{f701}")
                        waitForSnippet("@unit-angle") { [self] in testUnitMenuBack() }
                    }
                }
            }
        }
    }
    private func testUnitMenuBack() {
        key(48, "\t")
        waitForSnippet("@deg") { [self] in
            key(53, "\u{1b}")
            waitForSnippet("@unit-angle") { [self] in
                content { [self] text in
                    expect(text, "math\n@unia", "native Escape restores the parent query and non-default selection")
                    key(53, "\u{1b}")
                    waitForJavaScript("!document.querySelector('.cm-tooltip-autocomplete')") { [self] in
                        sequence([{ self.key(45, "n") }, { self.key(5, "g") }]) { [self] in
                            waitForSnippet("@unit-angle") { [self] in insertAngleSnippet() }
                        }
                    }
                }
            }
        }
    }
    private func insertAngleSnippet() {
        key(48, "\t")
        waitForSnippet("@deg") { [self] in
            key(36, "\r")
            later { [self] in content { [self] text in
                expect(text, "math\ndeg", "native unit category completion inserts deg")
                testConstantCategoryCompletion()
            } }
        }
    }
    private func waitForSnippet(_ label: String, _ completion: @escaping () -> Void) {
        let selected = "document.querySelector('.cm-tooltip-autocomplete li[aria-selected=true] .cm-completionLabel')?.textContent"
        waitForJavaScript("\(selected) === '\(label)'", completion)
    }
    private func testConstantCategoryCompletion() {
        sequence([
            { self.key(36, "\r") }, { self.key(19, "@", "2", .shift) },
            { self.key(8, "c") }, { self.key(31, "o") }, { self.key(45, "n") },
            { self.key(1, "s") }, { self.key(17, "t") },
        ]) { [self] in
            waitForSnippet("@const-math") { [self] in
                key(48, "\t")
                waitForSnippet("@pi") { [self] in
                    key(48, "\t")
                    later { [self] in content { [self] text in
                        expect(text, "math\ndeg\npi", "native constant category completion inserts pi")
                        app.restoreInputSource(); return NativeBatch.finish(app)
                    } }
                }
            }
        }
    }
    static func startCommandPalette(_ app: AppDelegate) {
        #if !INKFLIT_INTERACTIVE
        if NativeBatch.environment["INKFLIT_PROTECTION_TEST"] == "1" {
            SceneTrace.log("protection focus editor")
        }
        #endif
        running=NativeCodeEditingTest(app);app.showWindow()
        running?.focusNoteEditor {
            if NativeBatch.environment["INKFLIT_PROTECTION_TEST"] == "1" {
                running?.testProtectedNote()
            } else if let stage = NativeBatch.environment["INKFLIT_NOTE_ORDER_TEST"] {
                running?.testNoteOrdering(restart: stage == "restart")
            } else if NativeBatch.environment["INKFLIT_COMMAND_HISTORY_RESTART_TEST"] == "1" {
                running?.testCommandHistoryOrder()
            } else {
                running?.testCommandPalette()
            }
        }
    }
    private func testNoteOrdering(restart: Bool) {
        if restart {
            waitForJavaScript("""
                (() => {
                  const state = JSON.parse(window.exportNotesJSON());
                  return state.selected === 'first' && state.notes.map(note => note.content).join('|') === 'Back|initial|Front'
                    && document.getElementById('position').textContent === '2 / 3';
                })()
                """) { print("PASS note order and selection survive restart"); return NativeBatch.finish(self.app) }
            return
        }
        key(45, "N", "n", [.command, .shift])
        let counter = "document.getElementById('position').textContent"
        waitForJavaScript("\(counter) === '1 / 2'") { [self] in
            key(30, "‘", "]", [.command, .option])
            waitForJavaScript("\(counter) === '2 / 2'") { [self] in
                key(33, "“", "[", [.command, .option])
                waitForJavaScript("\(counter) === '1 / 2'") { [self] in testNotePicker() }
            }
        }
    }

    private func testNotePicker() {
        app.web.evaluateJavaScript("""
            (() => {
              const el = id => document.getElementById(id);
              const selected = () => el('search-results').querySelector('[aria-selected=true]')?.dataset.id;
              const id = JSON.parse(window.exportNotesJSON()).selected;
              if (!el('mode').hidden) {
                el('mode').click();
                if (el('mode-panel').hidden || !el('mode-help').textContent.includes('Esc')) return 'Vim hints';
                el('mode').click();
              }
              const centers = ['previous', 'position', 'next'].map(name => {
                const rect = el(name).getBoundingClientRect();
                return rect.y + rect.height / 2;
              });
              if (Math.max(...centers) - Math.min(...centers) > 0.5) return 'page controls misaligned';
              el('position').click();
              if (selected() !== id || !el('earlier').disabled || el('later').disabled) return 'opening page';
              el('later').click();
              if (el('position').textContent !== '2 / 2' || selected() !== id || !el('later').disabled) return 'move down';
              const input = el('search-input');
              input.value = 'init'; input.dispatchEvent(new Event('input'));
              if (!el('reorder').hidden || el('search-results').querySelector('mark')?.textContent !== 'init') return 'filter';
              input.value = ''; input.dispatchEvent(new Event('input'));
              if (selected() !== id || el('reorder').hidden) return 'clear filter';
              el('earlier').click();
              el('position').click();
              if (!el('search-panel').hidden || el('position').textContent !== '1 / 2') return 'move up';
              // Short and long lists share an anchor and input, but their heights can differ.
              const geometry = name => {
                const panel = el(name + '-panel');
                const card = panel.querySelector('.palette-card').getBoundingClientRect();
                const input = el(name + '-input').getBoundingClientRect();
                return [card.x, card.y, card.width, input.x, input.y, input.height,
                        panel.querySelector('.palette-footer').offsetHeight].join(',');
              };
              window.openNoteSearch();
              if (!el('search-panel').querySelector('.palette-prompt svg')) return 'search icon';
              const searchGeometry = geometry('search');
              window.openCommands();
              if (!el('search-panel').hidden || el('command-panel').hidden ||
                  geometry('command') !== searchGeometry) return 'palette alignment';
              if (el('command-panel').querySelector('.palette-prompt').textContent !== '›') return 'command icon';
              el('command-input').dispatchEvent(new KeyboardEvent('keydown', {key:'Escape', bubbles:true, cancelable:true}));
              if (!el('command-panel').hidden) return 'close commands';
              window.saveResult(false, 'test save failure');
              el('save').click();
              if (el('save-detail').hidden || el('save-detail').textContent !== 'test save failure') return 'save error';
              window.saveResult(true);
              if (!el('save-detail').hidden || el('save').textContent) return 'clear error';
              return 'ok';
            })()
            """) { [self] value, error in
                guard error == nil, value as? String == "ok" else { fail("note picker: \(String(describing: value)), \(String(describing: error))") }
                print("PASS page picker, reorder, filtering, palette alignment, distinct icons and save error recovery")
                focusNoteEditor { [self] in testOrderCommands() }
            }
    }

    private func testOrderCommands() {
        NativeBatch.task(.editorTask) { [self] in
            do {
                _ = try await app.web.callAsyncJavaScript("""
                    const state = () => JSON.parse(window.exportNotesJSON());
                    const check = (ok, message) => { if (!ok) throw Error(message + ': ' + JSON.stringify(state())); };
                    const order = () => state().notes.map(note => note.content).join('|');
                    const input = document.querySelector('#command-input');
                    const choose = query => {
                      window.openCommands(); input.value = query;
                      input.dispatchEvent(new Event('input', { bubbles: true }));
                      const rows = document.querySelectorAll('.command-row');
                      check(rows.length === 1, query + ': expected one command');
                      rows[0].click();
                    };
                    const move = right => document.querySelector('.cm-content').dispatchEvent(new KeyboardEvent('keydown', {
                      key: right ? '‘' : '“', code: right ? 'BracketRight' : 'BracketLeft',
                      bubbles: true, cancelable: true, metaKey: true, altKey: true
                    }));
                    const write = content => window.inkflitNotesOperation({ action: 'replace', id: state().selected, content });
                    await write('Front');
                    move(false); check(order() === 'Front|initial', 'first boundary');
                    choose('append note'); await write('Back');
                    const tail = state().selected, editor = document.querySelector('.cm-content');
                    move(true); check(order() === 'Front|initial|Back', 'last boundary');
                    move(false); check(order() === 'Front|Back|initial', 'move earlier shortcut');
                    choose('move note earlier'); check(order() === 'Back|Front|initial', 'move earlier command');
                    choose('move note later'); move(true);
                    check(state().selected === tail && document.querySelector('.cm-content') === editor
                      && order() === 'Front|initial|Back', 'moving must preserve the editor and selected note');
                    window.inkflitSelectNote('first');
                    await window.inkflitNotesOperation({action:'delete', id:'first'});
                    move(false); choose('undo deleted note');
                    check(order() === 'Back|initial|Front' && state().selected === 'first', 'restore after reordering');
                    """, contentWorld: .page)
                print("PASS first/last creation, order shortcuts and commands, boundaries and undo after reordering")
                // Quit immediately through the production flush path. The next
                // launch verifies the final restore reached disk before exit.
                NativeBatch.expectQuit(app); NSApp.terminate(nil)
            } catch { fail("note ordering: \(error)") }
        }
    }
    private func testCommandPalette() {
        key(35,"P","p",[.command,.shift]);later { [self] in
            app.web.evaluateJavaScript("[document.getElementById('command-panel').hidden,document.activeElement.id,document.querySelectorAll('.command-row').length]") { [self] value,error in
                guard error == nil, let v=value as? [Any],v[0] as? Bool == false,v[1] as? String == "command-input",(v[2] as? Int ?? 0)>10 else { fail("command palette did not open: \(String(describing:value))") }
                key(125,"\u{f701}");later { [self] in
                    app.web.evaluateJavaScript("document.querySelector('.command-row[aria-selected=true]')?.id") { [self] value,error in
                        guard error == nil,value as? String == "command-option-1" else { fail("command keyboard navigation") }
                        key(53,"\u{1b}");later { [self] in
                            guard app.window.isVisible else { fail("command Escape hid window") }
                            key(35,"P","p",[.command,.shift]);later { [self] in
                                sequence([{ self.key(9,"v") }, { self.key(34,"i") }, { self.key(46,"m") }, { self.key(36,"\r") }]) { [self] in
                                    DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { [self] in
                                        guard !app.vimEnabled(),UserDefaults.standard.object(forKey:"vimEnabled") as? Bool == false else { fail("palette did not persist Vim setting") }
                                        if let path=NativeBatch.environment["INKFLIT_COMMAND_CAPTURE"] {
                                            key(35,"P","p",[.command,.shift]);later { [self] in
                                                app.web.takeSnapshot(with:nil) { [self] image,_ in
                                                    if let tiff=image?.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:]) { try? png.write(to:URL(fileURLWithPath:path)) }
                                                    key(53,"\u{1b}");later { [self] in testCommandCreate() }
                                                }
                                            }
                                        } else { testCommandCreate() }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    private func testCommandCreate() {
        key(35,"P","p",[.command,.shift]);later { [self] in
            sequence([{ self.key(45,"n") },{ self.key(14,"e") },{ self.key(13,"w") },{ self.key(36,"\r") }]) { [self] in
                app.web.evaluateJavaScript("[document.getElementById('command-panel').hidden,JSON.parse(window.exportNotesJSON()).notes.map(n=>n.content)]") { [self] value,error in
                    guard error == nil,let v=value as? [Any],v[0] as? Bool == true,let notes=v[1] as? [String],notes == ["initial",""] else { fail("palette create note: \(String(describing:value))") }
                    print("PASS command palette search, navigation, settings persistence, Escape and new note")
                    testEditorFontSizeShortcuts()
                }
            }
        }
    }
    private func testEditorFontSizeShortcuts() {
        let cssSize = "document.documentElement.style.getPropertyValue('--editor-font-size')"
        let toast = "document.getElementById('command-toast').textContent"
        let baseline = app.editorTypography().size
        key(24, "+", "=", [.command, .shift])
        waitForJavaScript("\(cssSize) === '\(baseline + 1)px' && \(toast).endsWith('\(baseline + 1) pt')") { [self] in
            key(27, "-", "-", .command)
            waitForJavaScript("\(cssSize) === '\(baseline)px' && \(toast).endsWith('\(baseline) pt')") { [self] in
                print("PASS native Cmd+ and Cmd- adjust the editor font size and show the current size")
                testEditorFontSizeCommand()
            }
        }
    }
    private func testEditorFontSizeCommand() {
        let script = """
        const input = document.getElementById('command-input');
        const search = text => {
          input.value = text;
          input.dispatchEvent(new Event('input', { bubbles: true }));
        };
        const toast = document.getElementById('command-toast');
        const editor = document.querySelector('.cm-content');
        const waitFor = async (condition, description) => {
          for (let attempt = 0; attempt < 100; attempt++) {
            if (condition()) return;
            await new Promise(resolve => setTimeout(resolve, 30));
          }
          throw Error(description);
        };
        const changeSize = async (title, size) => {
          window.openCommands();
          search('font size');
          const rows = [...document.querySelectorAll('#command-results .command-row')];
          if (rows.length !== 2) throw Error('Expected exactly two font size commands');
          rows.find(row => row.querySelector('.palette-row-title').textContent === title).click();
          await waitFor(() => document.getElementById('command-panel').hidden &&
            getComputedStyle(editor).fontSize === size + 'px' && toast.textContent.endsWith(size + ' pt'), title);
        };
        const baseline = parseFloat(getComputedStyle(editor).fontSize);
        await changeSize(decreaseTitle, baseline - 1);
        await changeSize(increaseTitle, baseline);
        await changeSize(increaseTitle, baseline + 1);
        await waitFor(() => !toast.textContent, 'font size toast did not clear');
        return true;
        """
        let baseline = app.editorTypography().size
        let labels = ["increaseTitle": L("palette.increaseFontSize"), "decreaseTitle": L("palette.decreaseFontSize")]
        app.web.callAsyncJavaScript(script, arguments: labels, in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("editor font size command: \(error)") }
            guard app.editorTypography().size == baseline + 1 else { fail("editor font size command did not persist") }
            print("PASS two direct font size commands show the new size and clear the toast")
            testFormatCommand()
        }
    }
    private func testFormatCommand() {
        let original = "```math\nsin( 30 deg )=\n```\n:::inkflit code js\nif(true){f(1)}\n:::end\n:::inkflit env\nENDPOINT : https://example.test/?a=b\nEMPTY = \n:::end"
        let expected = "```math\nsin(30 deg) =\n```\n:::inkflit code js\nif (true) {\n  f(1);\n}\n:::end\n:::inkflit env\nENDPOINT=https://example.test/?a=b\nEMPTY=\n:::end"
        verifyFormatCommand(original, expected, "Format Note updates math, code and env in WKWebView") { [self] in
            let page = "env\r\nBEFORE : sample:a=b\r\n~~~math\r\nsubtotal : 2+3\r\n~~~\r\n```ts\r\nconst    dasdf=83\r\ncount =  42\r\n```\r\nAFTER = sample"
            let formatted = "env\r\nBEFORE=sample:a=b\r\n~~~math\r\nsubtotal: 2 + 3\r\n~~~\r\n```ts\r\nconst dasdf = 83;\r\ncount = 42;\r\n```\r\nAFTER=sample"
            verifyFormatCommand(page, formatted, "Format Note formats math, TypeScript and env in a CRLF note") { [self] in
                testCopyCodeToast()
            }
        }
    }
    private func verifyFormatCommand(_ original: String, _ expected: String, _ message: String, then completion: @escaping () -> Void) {
        let script = """
        const id = JSON.parse(window.exportNotesJSON()).selected;
        await window.inkflitNotesOperation({ action: 'replace', id, content: original });
        window.openCommands();
        const input = document.getElementById('command-input');
        input.value = 'format';
        input.dispatchEvent(new Event('input', { bubbles: true }));
        const command = document.querySelector('#command-results .command-row');
        if (!command) throw Error('Format Note is missing from the palette');
        command.click();
        return true;
        """
        app.web.callAsyncJavaScript(script, arguments: ["original": original], in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("run Format Note: \(error)") }
            waitForCommandToast(L("toast.noteFormatted")) { [self] in
                content { [self] text in
                    expect(text, expected, message)
                    chooseTestCommand("format note") { [self] in
                        waitForCommandToast(L("toast.noFormattingChanges")) { [self] in
                            key(6, "z", "z", .command)
                            later { [self] in content { [self] restored in
                                expect(restored, original, "Format Note undo restores the full note")
                                completion()
                            } }
                        }
                    }
                }
            }
        }
    }
    private func chooseTestCommand(_ query: String, _ completion: @escaping () -> Void) {
        let script = """
        window.openCommands();
        const input = document.getElementById('command-input');
        input.value = query;
        input.dispatchEvent(new Event('input', { bubbles: true }));
        const rows = document.querySelectorAll('#command-results .command-row');
        if (rows.length !== 1) throw Error('Expected one command for ' + query);
        rows[0].click();
        return true;
        """
        app.web.callAsyncJavaScript(script, arguments: ["query": query], in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("run \(query): \(error)") }
            completion()
        }
    }
    private func waitForCommandToast(_ text: String, _ completion: @escaping () -> Void) {
        let literal = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
        waitForJavaScript("document.getElementById('command-toast').textContent === \(literal)", completion)
    }
    private func testCopyCodeToast() {
        let pasteboard = NSPasteboard.withUniqueName()
        app.testCodePasteboard = pasteboard
        let code = "console.log(42);"
        let script = """
        const id = JSON.parse(window.exportNotesJSON()).selected;
        await window.inkflitNotesOperation({ action: 'replace', id, content: 'code js\\n' + code });
        return true;
        """
        app.web.callAsyncJavaScript(script, arguments: ["code": code], in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("prepare code copy: \(error)") }
            key(125, "\u{f701}")
            key(8, "c", "c", .command)
            waitForCommandToast(L("toast.codeCopied")) { [self] in
                guard pasteboard.string(forType: .string) == code else { fail("Cmd+C did not copy the code") }
                pasteboard.clearContents()
                app.web.evaluateJavaScript("document.getElementById('command-toast').textContent = ''") { [self] _, _ in
                    chooseTestCommand("copy code block") { [self] in
                        waitForCommandToast(L("toast.codeCopied")) { [self] in
                            guard pasteboard.string(forType: .string) == code else { fail("copy command did not copy the code") }
                            pasteboard.releaseGlobally()
                            app.testCodePasteboard = nil
                            print("PASS Cmd+C and Copy Code Block write to the pasteboard and show feedback")
                            testEnvironmentEntries()
                        }
                    }
                }
            }
        }
    }
    private func testEnvironmentEntries() {
        NativeBatch.task(.editorTask) { [self] in
            let pasteboard = NSPasteboard.withUniqueName()
            app.testCodePasteboard = pasteboard
            defer { app.testCodePasteboard = nil; pasteboard.releaseGlobally() }
            do {
                let copyValue = #"  sample:a=b\n$NAME𐐀42７\"oké\"👩‍💻  "#
                let pair = "  export DEMO_KEY = \"\(copyValue)\""
                let body = pair + "\nEMPTY: ''\nSECOND: other-value"
                _ = try await app.web.callAsyncJavaScript(#"""
                    const id = JSON.parse(window.exportNotesJSON()).selected;
                    await window.inkflitNotesOperation({action:'replace', id, content:''});
                    const view = document.querySelector('.cm-content').cmTile.root.view;
                    const vim = !document.querySelector('#mode').hidden;
                    window.setVimEnabled(false);
                    view.contentDOM.dispatchEvent(new KeyboardEvent('keydown', {key:'/',bubbles:true,cancelable:true}));
                    const choice = [...document.querySelectorAll('.block-menu-item')].find(el => el.querySelector('kbd').textContent === 'env');
                    choice.click();
                    const at = view.state.selection.main.head;
                    view.dispatch({changes:{from:at,insert:body}});
                    const row = document.querySelector('.cm-env-line');
                    if (row.querySelector('.cm-env-key')?.textContent !== 'DEMO_KEY' || row.textContent.includes('sample:a=b')) throw Error('initial highlight and mask');
                    if (row.querySelector('.env-toggle')?.textContent !== '******' || document.querySelector('.cm-env-value')) throw Error('expected only the mask');
                    const buttons = [...row.querySelectorAll('.env-copy button')];
                    if (buttons.length !== 3 || buttons.some(b => b.textContent || !b.title || b.title !== b.getAttribute('aria-label') ||
                        !b.querySelector('svg[aria-hidden="true"] path') || !b.querySelector('svg').getBoundingClientRect().width)) throw Error('labelled copy icons');
                    row.querySelector('.env-toggle').click();
                    if (!row.textContent.includes('sample:a=b') || document.querySelector('.cm-content').textContent.includes('other-value')) throw Error('reveal only selected entry');
                    const samples = {upper:'NAME𐐀', lower:'oké', digit:'42７', symbol:'👩‍💻'};
                    const marks = Object.entries(samples).map(([kind, sample]) => {
                      const mark = [...row.querySelectorAll('.cm-env-' + kind)].find(el => el.textContent.includes(sample));
                      if (!mark) throw Error('missing value highlight for ' + kind);
                      return mark;
                    });
                    const colors = marks.map(mark => getComputedStyle(mark).color);
                    if (new Set(colors).size !== 4) throw Error('value colors overlap');
                    const hide = row.querySelector('.env-toggle[aria-expanded="true"]');
                    const icon = hide?.querySelector('svg[aria-hidden="true"]');
                    if (!icon?.getBoundingClientRect().width || hide.textContent || !hide.title || hide.title !== hide.getAttribute('aria-label')) throw Error('labelled hide icon');
                    icon.dispatchEvent(new MouseEvent('click', {bubbles:true}));
                    if (row.textContent.includes('sample:a=b') || document.querySelector('.cm-env-value')) throw Error('hide again');
                    window.setVimEnabled(vim);
                    return true;
                    """#, arguments: ["body": body], contentWorld: .page)
                for (index, expected) in ["DEMO_KEY", copyValue, pair].enumerated() {
                    _ = try await app.web.evaluateJavaScript("document.querySelectorAll('.cm-env-line .env-copy button')[\(index)].click()")
                    guard pasteboard.string(forType: .string) == expected else { fail("masked environment copy button \(index)") }
                }
                _ = try await app.web.evaluateJavaScript("document.querySelectorAll('.cm-env-line')[1].querySelector('.env-copy button:nth-child(2)').click()")
                guard pasteboard.string(forType: .string) == "" else { fail("copying a quoted empty value must clear the previous text") }
                key(8, "c", "c", .command)
                try await Task.sleep(nanoseconds: 120_000_000)
                guard pasteboard.string(forType: .string) == body else { fail("copy environment block body") }
                _ = try await app.web.callAsyncJavaScript(#"""
                    const id = JSON.parse(window.exportNotesJSON()).selected;
                    await window.inkflitNotesOperation({action:'replace', id, content:'env: Project\n' + body});
                    const row = () => document.querySelector('#editor .cm-env-line');
                    if (row().textContent.includes('sample:a=b')) throw Error('page starts hidden');
                    row().querySelector('.env-toggle').click();
                    document.querySelector('#previous').click();
                    document.querySelector('#next').click();
                    if (!row() || row().textContent.includes('sample:a=b')) throw Error('page revisit revealed a value');
                    const view = document.querySelector('#editor .cm-content').cmTile.root.view;
                    view.dispatch({selection:{anchor: view.state.doc.line(2).to}});
                    view.focus();
                    return true;
                    """#, arguments: ["body": body], contentWorld: .page)
                pasteboard.clearContents()
                key(8, "c", "c", .command)
                try await Task.sleep(nanoseconds: 120_000_000)
                guard pasteboard.string(forType: .string) == body else { fail("copy environment page without header") }
                let vim = try await app.web.evaluateJavaScript("!document.querySelector('#mode').hidden") as? Bool ?? false
                _ = try await app.web.callAsyncJavaScript("""
                    window.setVimEnabled(false);
                    const view = document.querySelector('#editor .cm-content').cmTile.root.view;
                    view.dispatch({selection:{anchor:view.state.doc.length}});
                    view.focus();
                    """, contentWorld: .page)
                key(7, "x")
                try await Task.sleep(nanoseconds: 120_000_000)
                _ = try await app.web.callAsyncJavaScript("""
                    const row = document.querySelector('#editor .cm-env-line:last-child');
                    const view = row.closest('.cm-content').cmTile.root.view;
                    if (!view.state.doc.toString().endsWith('other-valuex') || row.textContent.includes('other-value')) throw Error('typing into a hidden value');
                    row.querySelector('.env-toggle').click();
                    """, contentWorld: .page)
                key(16, "y")
                try await Task.sleep(nanoseconds: 120_000_000)
                _ = try await app.web.callAsyncJavaScript("""
                    const row = document.querySelector('#editor .cm-env-line:last-child');
                    if (!row.textContent.includes('other-valuexy')) throw Error('editing a revealed value');
                    window.prepareToHide();
                    if (row.textContent.includes('other-valuexy')) throw Error('hide window leaves value visible');
                    window.setVimEnabled(vim);
                    """, arguments: ["vim":vim], contentWorld: .page)
                _ = try await app.web.callAsyncJavaScript(#"""
                    const id = JSON.parse(window.exportNotesJSON()).selected;
                    window.setVimEnabled(true);
                    window.focusEditor();
                    const editor = document.querySelector('#editor .cm-content'), view = editor.cmTile.root.view;
                    const doc = () => view.state.doc.toString();
                    const move = pos => view.dispatch({selection:{anchor:pos}});
                    const key = key => editor.dispatchEvent(new KeyboardEvent('keydown', {key,shiftKey:key === 'J',bubbles:true,cancelable:true}));
                    const assert = (ok, why) => { if (!ok) throw Error(why); };
                    const visible = text => editor.textContent.includes(text);
                    const mixed = 'env\nBEFORE=sample-before\n~~~ts\ncount = 42\n~~~\nAFTER=sample-after';
                    await window.inkflitNotesOperation({action:'replace',id,content:mixed});
                    assert(visible('count = 42') && !visible('sample-before') && !visible('sample-after'), 'only env entries are masked around code');
                    const url = 'postgresql://demo_user:p%40ss@127.0.0.1:05432/books_test?mode=read#top';
                    await window.inkflitNotesOperation({action:'replace',id,content:'env\nDB=' + url});
                    const row = editor.querySelector('.cm-env-line');
                    row.querySelector('.env-toggle').click();
                    const roles = {scheme:'postgresql', username:'demo_user', password:'p%40ss', host:'127.0.0.1',
                      port:'05432', path:'books_test', property:'mode', string:'read', fragment:'top'};
                    for (const [kind, expected] of Object.entries(roles)) {
                      assert(row.querySelector('.cm-env-' + kind)?.textContent === expected, 'URL highlight for ' + kind);
                    }
                    const colors = ['scheme','username','password','host','port'].map(kind => getComputedStyle(row.querySelector('.cm-env-' + kind)).color);
                    assert(new Set(colors).size === colors.length && !row.querySelector('[data-note-url]'), 'URL component colors in the editor');
                    row.querySelector('.env-toggle').click();
                    assert(!visible('p%40ss') && !row.querySelector('.cm-env-value'), 'hiding removes URL component marks');
                    const first = 'FIRST = alpha beta', second = 'SECOND: bravo';
                    for (const [header, footer] of [['env: Test',''], [':::inkflit env','\n:::end']]) {
                      const original = [header, first, second].join('\n') + footer;
                      await window.inkflitNotesOperation({action:'replace',id,content:original});
                      const at = original.indexOf('alpha');
                      move(original.indexOf('FIRST'));
                      for (const ch of '"ayiw') key(ch);
                      move(at);
                      for (const command of ['"ax','dw','cw','rz','rJ','D','gJ']) {
                        for (const ch of command) key(ch);
                        assert(doc() === original && !visible('alpha beta') && !view.cm.state.vim.insertMode, 'hidden value edited by ' + command);
                      }
                      for (const revealFirst of [false, true]) {
                        if (revealFirst) editor.querySelector('.env-toggle').click();
                        move(original.indexOf('FIRST'));
                        key('J');
                        assert(doc() === header + '\n' + first + ' ' + second + footer, 'Normal J should join env entries');
                        assert(!visible('alpha beta') && !visible('bravo') && !view.cm.state.vim.insertMode &&
                          editor.querySelectorAll('.env-toggle[aria-expanded=false]').length === 1, 'J masks the entire joined value');
                        key('u');
                        assert(doc() === original && !visible('alpha beta') && !visible('bravo'), 'u restores both masked entries');
                      }
                      move(original.indexOf('FIRST'));
                      for (const ch of '"aP') key(ch);
                      assert(doc().includes('FIRSTFIRST = alpha beta'), 'blocked delete preserves named register');
                      key('u');
                      move(original.indexOf('='));
                      key('x');
                      assert(doc() === original && !visible('alpha beta'), 'deleting delimiter exposed value');
                      move(original.indexOf('FIRST'));
                      key('i');
                      assert(visible('alpha beta') && !visible('bravo'), 'Insert reveals current entry from key');
                      move(original.indexOf('bravo'));
                      assert(!visible('alpha beta') && visible('bravo'), 'Insert reveal follows caret');
                      view.dispatch({changes:{from:view.state.selection.main.head,insert:'X'},userEvent:'input.type'});
                      assert(editor.querySelector('.cm-env-string')?.textContent === 'Xbravo', 'Insert highlights the edited text as one value');
                      key('Escape');
                      assert(!visible('Xbravo') && !editor.querySelector('.cm-env-value') && !view.cm.state.vim.insertMode, 'Escape immediately after typing conceals the value');
                      move(at);
                      key('d'); key('d');
                      assert(doc() === header + '\nSECOND: Xbravo' + footer, 'dd removes first entry');
                      key('u');
                      assert(doc().includes(first), 'undo restores full entry');
                      move(doc().indexOf('Xbravo'));
                      key('d'); key('d');
                      assert(!doc().includes('SECOND') && doc().includes(first) && doc().endsWith(footer), 'dd removes last entry');
                      editor.querySelector('.env-toggle').click();
                      move(doc().indexOf('alpha'));
                      key('x');
                      assert(doc().includes('lpha beta') && !doc().includes('alpha beta'), 'Normal edits explicitly revealed value');
                    }
                    key('i');
                    document.querySelector('#previous').click();
                    document.querySelector('#next').click();
                    assert(!document.querySelector('#editor .cm-content').textContent.includes('lpha beta'), 'reopening a note clears Insert reveal');
                    window.setVimEnabled(vim);
                    return true;
                    """#, arguments: ["vim":vim], contentWorld: .page)
                let source = ":::inkflit env\n" + body + "\n:::end\nORDINARY=visible"
                expect(RecoveryEntry.maskEnvironmentValues(source),
                       ":::inkflit env\n  export DEMO_KEY = ******\nEMPTY: ******\nSECOND: ******\n:::end\nORDINARY=visible",
                       "recovery preview masks environment values")
                let mixed = "env\nHOST=sample\n~~~ts\ncount = 42\n~~~\nPORT=sample\n~~~ts\nOTHER=sample"
                expect(RecoveryEntry.maskEnvironmentValues(mixed),
                       "env\nHOST=******\n~~~ts\ncount = 42\n~~~\nPORT=******\n~~~ts\nOTHER=******",
                       "recovery recognizes complete embedded code blocks in env pages")
                print("PASS environment block and page, clipboard payloads, Vim Insert reveal and protected Normal edits")
                #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
                testCommandHistoryOrder()
                #else
                testGlobalShortcutToasts()
                #endif
            } catch { fail("environment editor: \(error)") }
        }
    }

    private func testProtectedNote() {
        #if !INKFLIT_INTERACTIVE
        SceneTrace.log("protection editor ready")
        let trace = "const stage = name => window.webkit.messageHandlers.nativeProtectionTrace.postMessage(name);"
        let advance = "checkLayout(); if (incoming) window.nativeFinishProtectionTurn(page, outgoing, incoming, departing);"
        app.testProtectionFocus = true
        #else
        let trace = "const stage = () => {};"
        let advance = "await new Promise(resolve => requestAnimationFrame(resolve));"
        #endif
        NativeBatch.task(.protectionTask) { [self] in
            do {
                #if !INKFLIT_INTERACTIVE
                ProtectionTrace.install(on: app.web)
                #endif
                SceneTrace.log("protection start script")
                _ = try await app.web.callAsyncJavaScript(#"""
                    \#(trace)
                    stage('begin');
                    const el = id => document.getElementById(id);
                    const check = (ok, what) => { if (!ok) throw Error(what); };
                    const wait = async fn => {
                      for (let i = 0; i < 100; i++) {
                        if (fn()) return;
                        await new Promise(r => setTimeout(r, 15));
                      }
                      throw Error('Timed out waiting for protection form');
                    };
                    const palette = (term, choose = false) => {
                      window.openCommands();
                      const input = el('command-input');
                      input.value = term; input.dispatchEvent(new Event('input', {bubbles:true}));
                      const title = {'set note password':'Encrypt Note','decrypt remove password':'Remove Note Encryption','unlock protected note':'Unlock Note','manual relock note':'Lock Note'}[term];
                      const row = [...el('command-results').querySelectorAll('button')].find(r => r.querySelector('.palette-row-title')?.textContent === title);
                      if (choose) { check(row, 'missing command ' + term + ' (' + el('command-results').textContent.slice(0, 120) + ')'); row.click(); }
                      else input.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape',bubbles:true}));
                      return !!row;
                    };
                    const enter = (value, confirming = false) => {
                      el('note-password').value = value;
                      if (confirming) el('confirm-password').value = value;
                      el('note-password-form').requestSubmit();
                    };
                    // The note body can match a native error tag verbatim.
                    const secret = 'password-rejected', pw = 'test-only 密碼🔑';
                    const snapshot = () => JSON.parse(window.exportNotesJSON());
                    const id = snapshot().selected;
                    const attachment = payload => window.webkit.messageHandlers.inkflitAttachment.postMessage(payload);
                    const canvas = document.createElement('canvas'); canvas.width = canvas.height = 2;
                    const image = canvas.toDataURL().split(',')[1];
                    const addImage = () => attachment({action:'import-image',noteID:id,data:image,name:'fixture.png'});
                    stage('importImage');
                    const firstImage = await addImage();
                    const preview = item => attachment({action:'thumbnail',path:item.path});
                    const blocked = async promise => { try { await promise; return false; } catch { return true; } };
                    stage('replaceNote');
                    await window.inkflitNotesOperation({action:'replace',id,content:secret});
                    stage('plainCommands');
                    check(!palette('decrypt remove password'), 'ordinary note has remove encryption command');
                    stage('openEncryption');
                    palette('set note password', true);
                    const password = el('note-password'), confirm = el('confirm-password');
                    const expectFieldError = (field, message) => {
                      check(field.getAttribute('aria-invalid') === 'true' && document.activeElement === field &&
                            el('protection-error').textContent === message, 'expected password feedback: ' + message);
                    };
                    stage('emptyField');
                    enter(''); expectFieldError(password, 'Enter a password.');
                    stage('emptyConfirmation');
                    enter(pw); expectFieldError(confirm, 'Re-enter the password.');
                    stage('mismatch');
                    confirm.value = 'does not match'; enter(pw);
                    expectFieldError(confirm, 'Enter the same password twice.');
                    stage('encrypt');
                    enter(pw, true);
                    stage('awaitLock');
                    await wait(() => el('note-lock').dataset.locked === 'true' && !el('note-lock').hidden);
                    stage('lockedPrivacy');
                    check(!el('note-password-form').hidden && !el('editor').textContent.includes(secret), 'locked page exposed editor');
                    check(!window.exportNotesJSON().includes(secret) && !window.exportNotesJSON().includes(pw), 'snapshot exposed plaintext');
                    stage('lockedAttachments');
                    check(await blocked(preview(firstImage)) && await blocked(addImage()), 'locked attachment accessible');
                    stage('lockedCommands');
                    check(!palette('set note password'), 'locked note has encrypt command');
                    check(palette('unlock protected note') && !palette('manual relock note'), 'locked commands');
                    for (const [language, message] of [
                      ['en', 'Enter a password.'], ['zh-Hans', '请输入密码。'],
                      ['zh-Hant', '請輸入密碼。'], ['ja', 'パスワードを入力してください。'],
                    ]) {
                      stage('localizedFeedback');
                      window.setLanguage(language);
                      el('protection-submit').click();
                      expectFieldError(password, message);
                      check(el('note-lock').dataset.locked === 'true', 'empty password unlocked note');
                    }
                    window.setLanguage('en');
                    const chooseWithEnter = query => {
                      window.openCommands();
                      const input = el('command-input');
                      input.value = query; input.dispatchEvent(new Event('input', {bubbles:true}));
                      input.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter',bubbles:true,cancelable:true}));
                      check(el('command-panel').hidden, 'command was not selected: ' + query);
                    };
                    stage('caret');
                    password.value = 'partly typed'; password.setSelectionRange(3, 3);
                    chooseWithEnter('first note top start');
                    check(document.activeElement === password && password.value === 'partly typed' && password.selectionStart === 3,
                          'command did not return focus and caret to the password field');
                    stage('shortcut');
                    el('pin-window').focus();
                    el('pin-window').dispatchEvent(new KeyboardEvent('keydown', {key:'1',code:'Digit1',metaKey:true,bubbles:true,cancelable:true}));
                    check(document.activeElement === password, 'direct note shortcut left focus on the toolbar');
                    stage('search');
                    chooseWithEnter('search find note');
                    check(document.activeElement === el('search-input'), 'password field took focus from note search');
                    stage('restoreFocus');
                    el('search-input').dispatchEvent(new KeyboardEvent('keydown', {key:'Escape',bubbles:true,cancelable:true}));
                    check(document.activeElement === password, 'closing note search did not restore password focus');
                    const media = window.matchMedia;
                    let reduce = false;
                    window.matchMedia = query => query === '(prefers-reduced-motion: reduce)' ? { matches: reduce } : media.call(window, query);
                    try {
                      stage('shake');
                      enter('incorrect');
                      const first = password.getAnimations()[0];
                      check(first && document.activeElement === password && password.selectionEnd === password.value.length &&
                            password.selectionStart === 0, 'wrong password did not shake and select the field');
                      const swings = first.effect.getKeyframes().map(frame => new DOMMatrix(frame.transform).m41);
                      check(Math.min(...swings) <= -12 && Math.max(...swings) >= 12, 'password shake is too small');
                      stage('restartShake');
                      enter('incorrect');
                      check(first.playState === 'idle' && password.getAnimations().length === 1 &&
                            password.getAnimations()[0] !== first, 'repeat failure did not restart the shake');
                      stage('clearFeedback');
                      password.dispatchEvent(new Event('input', {bubbles:true}));
                      check(!password.hasAttribute('aria-invalid') && !password.getAnimations().length &&
                            !el('protection-error').textContent, 'editing retained the password error');
                      reduce = true;
                      stage('reducedMotion');
                      enter('incorrect');
                      check(password.getAttribute('aria-invalid') === 'true' && el('protection-error').textContent &&
                            !password.getAnimations().length, 'reduced motion should show a static password error');
                    } finally { window.matchMedia = media; }
                    check(el('note-lock').dataset.locked === 'true', 'wrong password unlocked note');
                    stage('unlock');
                    enter(pw);
                    await wait(() => el('note-lock').dataset.locked === 'false');
                    stage('unlockedCommands');
                    check(palette('manual relock note') && !palette('unlock protected note'), 'unlocked commands');
                    stage('addImage');
                    const secondImage = await addImage();
                    stage('previewImages');
                    check(await preview(firstImage) && await preview(secondImage), 'unlocked attachment preview');
                    stage('edit');
                    const view = el('editor').querySelector('.cm-content').cmTile.root.view;
                    check(view.state.doc.toString() === secret, 'incorrect unlocked text');
                    view.dispatch({changes:{from:view.state.doc.length,insert:' edited'}});
                    stage('listNotes');
                    const list = await window.inkflitNotesOperation({action:'list'});
                    check(list.notes.find(n => n.id === id).encrypted && !JSON.stringify(list).includes(secret), 'automation exposed note');
                    stage('autosave');
                    check(!window.snapshotForFlush().json.includes(secret), 'edit leaked to autosave');
                    stage('relock');
                    el('note-lock').click();
                    check(el('note-lock').dataset.locked === 'true' && await blocked(preview(secondImage)), 'manual lock and protected import');
                    stage('reopen');
                    enter(pw); await wait(() => el('note-lock').dataset.locked === 'false');
                    stage('prepareHide');
                    window.prepareToHide();
                    check(!el('editor').textContent.includes(secret) && el('note-password').value === '', 'hide retained plaintext or password');
                    stage('resume');
                    enter(pw); await wait(() => el('note-lock').dataset.locked === 'false');
                    stage('newNote');
                    el('new').click();
                    stage('createPrevious');
                    await window.inkflitNotesOperation({action:'create',content:'Previous page',position:'first'});
                    stage('measureChrome');
                    const chrome = ['header', 'footer', 'main'].map(selector => document.querySelector(selector));
                    const frames = () => chrome.map(node => {
                      const {x,y,width,height} = node.getBoundingClientRect();
                      return [x,y,width,height].map(Math.round).join(',');
                    }).join('/');
                    const baseline = frames();
                    const page = el('note-page'), main = page.parentElement;
                    const checkLayout = () => {
                      check(frames() === baseline, 'page turn shifted window chrome: ' + frames() + ' expected ' + baseline);
                      check(!document.querySelector('.app').scrollLeft && !document.scrollingElement.scrollLeft,
                            'page turn scrolled the window sideways');
                      check(el('previous').getBoundingClientRect().left >= 0 &&
                            el('pin-window').getBoundingClientRect().right <= innerWidth, 'toolbar buttons extend beyond the window');
                    };
                    const turn = async (button, locked) => {
                      const fromProtected = !el('note-lock').hidden;
                      if (fromProtected && !el('note-password-form').hidden) password.value = 'unfinished password';
                      stage('turn');
                      el(button).click();
                      checkLayout();
                      const outgoing = main.querySelector('.note-page-outgoing');
                      const incoming = page.getAnimations()[0], departing = outgoing?.getAnimations()[0];
                      if (matchMedia('(prefers-reduced-motion: reduce)').matches) {
                        stage('staticTurn');
                        check(!incoming && !outgoing, 'page turn played with reduced motion');
                      } else {
                        stage('animatedTurn');
                        check(incoming && departing, button + ' did not animate both pages');
                        if (fromProtected) {
                          stage('outgoingPrivacy');
                          const form = outgoing.querySelector('.note-password-form');
                          check(form && getComputedStyle(form).display === 'grid' && outgoing.inert, 'missing departing lock screen');
                          check(!outgoing.querySelector('.editor,.insights,img') && !outgoing.textContent.includes(secret) &&
                                [...form.querySelectorAll('input')].every(input => !input.value), 'departing page retained private content');
                        }
                        stage('sampleDirection');
                        incoming.currentTime = departing.currentTime = incoming.effect.getTiming().duration * .4;
                        const origin = main.getBoundingClientRect().left, sign = button === 'next' ? 1 : -1;
                        check(sign * (page.getBoundingClientRect().left - origin) > 5 &&
                              sign * (outgoing.getBoundingClientRect().left - origin) < -5, 'incorrect page slide direction');
                      }
                      stage('advanceTurn');
                      \#(advance)
                      checkLayout();
                      stage('checkAnimations');
                      await wait(() => !page.getAnimations().length);
                      stage('checkRemoval');
                      check(!main.querySelector('.note-page-outgoing'), 'departing page remained after the turn');
                      checkLayout();
                      if (locked) {
                        const form = el('note-password-form').getBoundingClientRect(), area = main.getBoundingClientRect();
                        stage('lockedFocus');
                        check(document.activeElement === el('note-password'), 'locked page lost password focus');
                        check(Math.abs(form.x + form.width/2 - area.x - area.width/2) < 2, 'locked form shifted off center');
                      }
                    };
                    stage('returnToNote');
                    await turn('previous', false);
                    stage('returnPreview');
                    check(el('editor').textContent.includes(secret + ' edited') && await preview(secondImage), 'returning lost note or attachment access');
                    stage('lockBeforeTurn');
                    el('note-lock').click();
                    stage('leaveLocked');
                    await turn('previous', false);
                    stage('enterLocked');
                    await turn('next', true);
                    stage('unlockAfterTurn');
                    enter(pw); await wait(() => el('note-lock').dataset.locked === 'false');
                    stage('leaveUnlocked');
                    await turn('next', false);
                    stage('rapidNavigation');
                    el('previous').click();
                    el('next').click();
                    stage('returnAfterRapid');
                    await turn('previous', false);
                    check(el('note-lock').dataset.locked === 'false' && el('editor').textContent.includes(secret), 'rapid navigation lost the unlock');
                    stage('removeEncryption');
                    palette('decrypt remove password', true);
                    stage('emptyRemoval');
                    enter(''); expectFieldError(password, 'Enter a password.');
                    stage('rejectRemoval');
                    enter('incorrect');
                    await wait(() => el('protection-error').textContent.startsWith('Check the password'));
                    check(password.getAttribute('aria-invalid') === 'true', 'remove encryption did not mark the rejected password');
                    check(!window.exportNotesJSON().includes(secret), 'wrong password removed encryption');
                    stage('decrypt');
                    enter(pw);
                    stage('awaitDecryption');
                    await wait(() => el('note-lock').hidden);
                    check(el('note-password-form').hidden && el('editor').textContent.includes(secret + ' edited'), 'permanent decryption lost edit');
                    stage('plainAccess');
                    check((await window.inkflitNotesOperation({action:'get',id})).note.content === secret + ' edited', 'ordinary note access');
                    stage('plainPreviews');
                    check(await preview(firstImage) && await preview(secondImage), 'attachment access after removing password');
                    stage('reencrypt');
                    palette('set note password', true); enter(pw, true);
                    stage('awaitLockedFocus');
                    await wait(() => document.activeElement === password && el('note-lock').dataset.locked === 'true');
                    window.testTwoUnlockedNotes = async () => {
                      stage('waitFirstNote');
                      await wait(() => el('position').textContent === '1 / 3' && el('editor').textContent.includes('Previous page'));
                      stage('encryptOther');
                      palette('set note password', true); enter('other password', true);
                      stage('awaitOtherLock');
                      await wait(() => el('note-lock').dataset.locked === 'true' && !el('note-lock').hidden);
                      stage('unlockOther');
                      enter('other password'); await wait(() => el('note-lock').dataset.locked === 'false');
                      stage('unlockSecond');
                      el('next').click(); enter(pw); await wait(() => el('note-lock').dataset.locked === 'false');
                      stage('checkFirst');
                      el('previous').click();
                      check(el('editor').textContent.includes('Previous page'), 'unlocking a second note locked the first');
                      stage('checkSecond');
                      el('next').click();
                      check(el('editor').textContent.includes(secret + ' edited') && await preview(secondImage), 'second note did not resume');
                    };
                    window.testLockedAfterBlur = async () => {
                      stage('awaitBlur');
                      await wait(() => el('note-lock').dataset.locked === 'true' && !el('note-password-form').hidden);
                      stage('blurPrivacy');
                      check(!el('editor').textContent.includes(secret) && await blocked(preview(secondImage)), 'blur retained private content');
                    };
                    window.testOtherNoteAfterBlur = () => {
                      stage('inactiveLock');
                      el('previous').click();
                      check(el('note-lock').dataset.locked === 'true' && !el('editor').textContent.includes('Previous page'), 'blur retained inactive unlock');
                      stage('unlockAgain');
                      enter('other password');
                      check(el('editor').textContent.includes('Previous page'), 'could not unlock again');
                      stage('navigateAway');
                      el('next').click(); el('next').click();
                    };
                    stage('ready');
                    return true;
                    """#, contentWorld: .page)
                SceneTrace.log("protection select first")
                key(18, "1", "1", .command)
                SceneTrace.log("protection two unlocked notes")
                _ = try await app.web.callAsyncJavaScript("await window.testTwoUnlockedNotes()", contentWorld: .page)
                SceneTrace.log("protection pin window")
                UserDefaults.standard.set(WindowPinMode.keepOpen.rawValue, forKey: "windowPinMode")
                WindowPinMode.keepOpen.apply(to: app.window)
                #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
                SceneTrace.log("protection resign focus")
                app.testProtectionFocus = false
                app.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: app.window))
                #else
                _ = try await app.web.evaluateJavaScript("window.webkit.messageHandlers.inkflitAttachment.postMessage({action:'choose',noteID:JSON.parse(window.exportNotesJSON()).selected}); true")
                for _ in 0..<100 where app.window.attachedSheet == nil { try await Task.sleep(nanoseconds: 20_000_000) }
                guard let picker = app.window.attachedSheet as? NSOpenPanel else { fail("attachment sheet did not open") }
                let unlocked = try await app.web.evaluateJavaScript("document.getElementById('note-lock').dataset.locked === 'false'")
                guard unlocked as? Bool == true else { fail("note locked inside its attachment sheet") }
                picker.cancel(nil)
                for _ in 0..<100 where !app.window.isKeyWindow { try await Task.sleep(nanoseconds: 20_000_000) }
                guard app.window.isKeyWindow else { fail("attachment sheet did not give focus back to the note") }
                let other = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 100, height: 80), styleMask: .titled, backing: .buffered, defer: false)
                other.makeKeyAndOrderFront(nil)
                #endif
                SceneTrace.log("protection check locked after blur")
                _ = try await app.web.callAsyncJavaScript("await window.testLockedAfterBlur()", contentWorld: .page)
                guard app.window.isVisible, !app.window.isKeyWindow else { fail("pinned note did not stay visible in the background") }
                #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
                SceneTrace.log("protection restore focus")
                app.testProtectionFocus = true
                app.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: app.window))
                #else
                app.window.makeKeyAndOrderFront(nil)
                other.orderOut(nil)
                #endif
                SceneTrace.log("protection submit empty")
                key(36, "\r")
                SceneTrace.log("protection check validation")
                _ = try await app.web.callAsyncJavaScript("""
                    const error = document.getElementById('protection-error');
                    for (let i = 0; i < 50 && !error.textContent; i++) await new Promise(resolve => setTimeout(resolve, 15));
                    if (error.textContent !== 'Enter a password.' || document.activeElement.id !== 'note-password')
                      throw Error('Return on an empty password did not show inline validation');
                    """, contentWorld: .page)
                SceneTrace.log("protection edit field")
                key(7, "x")
                SceneTrace.log("protection check feedback cleared")
                _ = try await app.web.callAsyncJavaScript("""
                    const field = document.getElementById('note-password');
                    const error = document.getElementById('protection-error');
                    const cleared = () => document.activeElement === field && field.value === 'x' && !error.textContent;
                    for (let i = 0; i < 50 && !cleared(); i++) await new Promise(resolve => setTimeout(resolve, 15));
                    if (!cleared()) throw Error('typing after Return: focus=' + document.activeElement.id +
                      ', length=' + field.value.length + ', hasError=' + !!error.textContent);
                    """, contentWorld: .page)
                SceneTrace.log("protection check inactive note")
                _ = try await app.web.callAsyncJavaScript("window.testOtherNoteAfterBlur()", contentWorld: .page)
                SceneTrace.log("protection unpin window")
                UserDefaults.standard.set(WindowPinMode.off.rawValue, forKey: "windowPinMode")
                WindowPinMode.off.apply(to: app.window)
                SceneTrace.log("protection hide window")
                app.hideWindow()
                for _ in 0..<100 where app.window.isVisible { try await Task.sleep(nanoseconds: 20_000_000) }
                guard !app.window.isVisible else { fail("ordinary note window did not hide") }
                SceneTrace.log("protection show window")
                app.showWindow()
                SceneTrace.log("protection select first again")
                key(18, "1", "1", .command)
                SceneTrace.log("protection wait for final lock")
                waitForJavaScript("document.getElementById('position').textContent === '1 / 3' && document.getElementById('note-lock').dataset.locked === 'true'") {
                    SceneTrace.log("protection complete")
                    print("PASS multiple note unlocks survive navigation, pinned focus loss and ordinary close lock all notes")
                    return NativeBatch.finish(self.app)
                }
            } catch { fail("note protection: \(error)") }
        }
    }

    #if INKFLIT_INTERACTIVE
    private func testGlobalShortcutToasts() {
        chooseTestCommand("clear shortcut") { [self] in
            waitForCommandToast(L("settings.globalShortcutCleared")) { [self] in
                guard app.hotKeyDisabled, UserDefaults.standard.bool(forKey: "hotKeyDisabled") else {
                    fail("clear command left the global shortcut enabled")
                }
                chooseTestCommand("reset shortcut") { [self] in
                    waitForJavaScript("""
                        document.getElementById('command-toast').textContent.includes('⌃⌥Space') ||
                          document.getElementById('save').classList.contains('error')
                        """) { [self] in
                        if app.hotKeyDisabled {
                            if NativeBatch.environment["INKFLIT_REQUIRE_SHORTCUT_RESTORE_TEST"] == "1" {
                                fail("default global shortcut could not be registered")
                            }
                            print("PASS clearing the global shortcut shows a toast, and a registration conflict reports an error")
                            testCommandHistoryOrder()
                        } else {
                            let message = L("toast.globalShortcutRestored").replacingOccurrences(of: "%s", with: "⌃⌥Space")
                            waitForCommandToast(message) { [self] in
                                guard app.hotKey != nil, !UserDefaults.standard.bool(forKey: "hotKeyDisabled") else {
                                    fail("restored global shortcut did not persist")
                                }
                                print("PASS clearing and restoring the global shortcut show the correct feedback")
                                testCommandHistoryOrder()
                            }
                        }
                    }
                }
            }
        }
    }
    #endif
    private func testCommandHistoryOrder() {
        #if INKFLIT_INTERACTIVE
        let expected = ["reset-shortcut", "clear-shortcut", "copy-code-block", "format-note", "increase-editor-font-size",
                        "decrease-editor-font-size", "new-note", "toggle-vim"]
        #else
        let expected = ["copy-code-block", "format-note", "increase-editor-font-size",
                        "decrease-editor-font-size", "new-note", "toggle-vim"]
        #endif
        guard UserDefaults.standard.stringArray(forKey: "commandPaletteHistory") == expected else {
            fail("command palette history did not preserve execution order")
        }
        guard app.editorTypography().size == 15 else { fail("editor font size did not survive restart") }
        key(35, "P", "p", [.command, .shift])
        #if INKFLIT_INTERACTIVE
        let condition = """
            document.activeElement.id === 'command-input'
              && document.querySelector('#command-option-0[aria-selected=true] .palette-row-title')?.textContent === '\(L("palette.resetShortcut"))'
              && document.querySelector('#command-option-1 .palette-row-title')?.textContent === '\(L("settings.clearGlobalShortcut"))'
              && getComputedStyle(document.querySelector('.cm-content')).fontSize === '15px'
              && !document.getElementById('command-toast').textContent
            """
        #else
        let condition = """
            document.activeElement.id === 'command-input'
              && getComputedStyle(document.querySelector('.cm-content')).fontSize === '15px'
              && !document.getElementById('command-toast').textContent
            """
        #endif
        waitForJavaScript(condition) { [self] in
            print("PASS command history and typography")
            if NativeBatch.environment["INKFLIT_COMMAND_HISTORY_RESTART_TEST"] == "1" {
                chooseTestCommand("mcp") { [self] in
                    later { [self] in
                        guard let settings = app.settingsController, settings.window?.isVisible == true else { fail("MCP settings did not open") }
                        do { try testMCPClientDetection(settings) } catch { fail("MCP client fixtures: \(error)") }
                        print("PASS MCP menu tracks installed clients, preserves selection and copies working configurations")
                        app.restoreInputSource(); return NativeBatch.finish(app)
                    }
                }
            } else {
                app.restoreInputSource(); return NativeBatch.finish(app)
            }
        }
    }
    private func testMCPClientDetection(_ settings: SettingsController) throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent("Inkflit's MCP test \(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: home) }
        let bin = home.appendingPathComponent(".local/bin", isDirectory: true)
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        let dirs = InkflitMCP.Client.searchDirectories(environment: ["PATH": "/usr/bin:/bin"], home: home)
        guard dirs.contains(where: { $0.path == bin.path }) else { fail("Finder launch missed the user bin directory") }
        let codex = bin.appendingPathComponent("codex"), claude = bin.appendingPathComponent("claude")
        let binary = home.appendingPathComponent("cli")
        try Data().write(to: binary)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: binary.path)
        try files.createSymbolicLink(at: claude, withDestinationURL: binary)
        try files.createDirectory(at: codex, withIntermediateDirectories: false)
        guard settings.testMCPSettings(in: bin, expected: [.json], selected: "JSON")
        else { fail("Directories and non-executable files should leave only JSON") }
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        guard settings.testMCPSettings(in: bin, expected: [.claudeCode(claude), .json], selected: "JSON")
        else { fail("Claude Code installation should preserve the JSON selection") }
        try files.removeItem(at: codex)
        try files.copyItem(at: binary, to: codex)
        guard settings.testMCPSettings(in: bin, expected: [.codex(codex), .claudeCode(claude), .json], selected: "Claude Code")
        else { fail("Installing Codex should preserve the selected Claude Code client") }
        try files.removeItem(at: binary)
        guard settings.testMCPSettings(in: bin, expected: [.codex(codex), .json], selected: "Codex")
        else { fail("Removed symlink targets must disappear from the menu") }
        try files.removeItem(at: codex)
        guard settings.testMCPSettings(in: bin, expected: [.json], selected: "JSON")
        else { fail("Removing the selected client should fall back to JSON") }
    }
    static func startDeleteNotices(_ app: AppDelegate) {
        running=NativeCodeEditingTest(app);app.showWindow()
        running?.focusNoteEditor { running?.testDeleteNotices() }
    }
    private func testDeleteNotices() {
        func trace(_ stage: String) {
            fputs("[delete] \(stage)\n", stderr)
            fflush(stderr)
        }
        // Retain the assertion labels without printing note snapshots or WebKit paths.
        func fail(_ message: String) -> Never {
            self.fail(String(message.prefix { $0 != ":" }))
        }
        trace("confirmation probe -> JS")
        app.web.evaluateJavaScript("window.confirm=()=>{window.__deleteAsked=true;return false};true") { [self] _,error in
            trace("confirmation probe returned")
            guard error == nil else { fail("could not install confirmation probe") }
            key(30,"]","]",.command);later { [self] in
                sequence([{ self.key(34,"i") }, { self.key(7,"x") }, { self.key(53,"\u{1b}") }]) { [self] in
                trace("rapid delete")
                key(2,"d","d",.command);key(2,"d","d",.command)
                DispatchQueue.main.asyncAfter(deadline:.now()+1) { [self] in
                    // A blocked page cannot fire its own timeout. Log before crossing into WebKit.
                    trace("geometry -> JS")
                    app.web.callAsyncJavaScript("""
                        const unavailable = 'unavailable';
                        let stage = 'cards', timer, expired = false, toast, animations;
                        let rightDelta = unavailable, gap = unavailable, topDelta = unavailable;
                        const metrics = () => `rightDelta=${rightDelta} gap=${gap} topDelta=${topDelta}`;
                        function details() {
                          const list = animations ?? toast?.getAnimations();
                          const states = list ? `[${list.map(a => a.playState).join(',')}]` : unavailable;
                          return `stage=${stage} className=${toast?.className ?? unavailable} ` +
                            `animations=${list?.length ?? unavailable} playStates=${states} ` +
                            `transform=${toast ? getComputedStyle(toast).transform : unavailable} devicePixelRatio=${window.devicePixelRatio}`;
                        }
                        function finishEntrance(element) {
                          void element.offsetWidth; // Flush pending style and layout before enumerating animations.
                          const own = element.getAnimations();
                          for (const animation of own) {
                            if (animation.animationName === 'inkflit-notice-in') animation.finish();
                          }
                          return own;
                        }
                        async function inspect() {
                          const stack = document.getElementById('delete-notices');
                          const first = stack.firstElementChild;
                          for (const card of stack.children) finishEntrance(card);
                          const rect = first.getBoundingClientRect();
                          stage = 'toast-ready';
                          window.showToast('toast.copied');
                          toast = document.getElementById('command-toast');
                          const status = toast.firstChild;
                          await Promise.resolve(); // Let showToast's is-ready microtask run, even offscreen.
                          if (expired) return;
                          stage = 'toast-entrance';
                          if (!status || toast.firstChild !== status || !toast.classList.contains('is-ready'))
                            throw Error(`copy toast disappeared or changed before measurement: ${details()}`);
                          animations = finishEntrance(toast);
                          stage = 'geometry';
                          const feedback = toast.getBoundingClientRect();
                          rightDelta = feedback.right - rect.right;
                          gap = rect.top - feedback.bottom;
                          topDelta = first.getBoundingClientRect().top - rect.top;
                          if (!toast.textContent || !toast.isConnected ||
                              !(feedback.width > 0 && feedback.height > 0) || getComputedStyle(toast).visibility !== 'visible' ||
                              Number(getComputedStyle(toast).opacity) === 0)
                            throw Error(`copy toast disappeared or changed before measurement: ${details()}`);
                          const surface = getComputedStyle(document.querySelector('.app'));
                          for (const card of [toast, ...stack.children]) {
                            const style = getComputedStyle(card), expected = (\(Self.noticeAppearance))(card, toast);
                            if (style.color !== surface.color || style.backgroundColor === surface.color ||
                                style.backgroundColor === surface.backgroundColor)
                              throw Error('notice should retain the theme text on a tinted surface');
                            if (!expected.borderMatches)
                              throw Error('unexpected notice border');
                            if (style.backgroundColor !== expected.backgroundColor)
                              throw Error('copy and delete notices use different surfaces');
                          }
                          const shadow = getComputedStyle(stack).filter;
                          if (!shadow.includes('drop-shadow') || shadow !== getComputedStyle(toast).filter)
                            throw Error('apply a shared shadow outside the scrolling list');
                          if (!Number.isFinite(rightDelta) || Math.abs(rightDelta) > 0.5)
                            throw Error(`toast right edge misaligned: rightDelta=${rightDelta} ${details()}`);
                          if (!Number.isFinite(gap) || gap <= 0)
                            throw Error(`toast touches or covers undo: gap=${gap} ${details()}`);
                          if (!Number.isFinite(topDelta) || Math.abs(topDelta) > 0.5)
                            throw Error(`undo card moved: topDelta=${topDelta} ${details()}`);
                          stage = 'snapshot';
                          return [window.__deleteAsked === true, JSON.parse(window.exportNotesJSON()).notes.map(n => n.content),
                            [...stack.querySelectorAll('.delete-notice-title')].map(n => n.textContent),
                            [...stack.querySelectorAll('.delete-notice-time')].map(n => parseInt(n.textContent)),
                            rect.top >= stack.getBoundingClientRect().top &&
                            stack.lastElementChild.getBoundingClientRect().bottom <= stack.getBoundingClientRect().bottom,
                            metrics()];
                        }
                        const timeout = new Promise((_, reject) => {
                          timer = setTimeout(() => {
                            expired = true;
                            reject(Error(`geometry timeout after 5s: ${metrics()} ${details()}`));
                          }, 5000);
                        });
                        try {
                          return await Promise.race([timeout, inspect()]);
                        } catch (error) {
                          // Keep assertion diagnostics, but never forward snapshot or parser output.
                          const diagnostic = expired || (stage !== 'snapshot' && error?.constructor === Error);
                          throw `delete-notices: ${diagnostic ? error.message : 'unexpected failure at ' + stage}`;
                        } finally {
                          clearTimeout(timer);
                        }
                        """, arguments: [:], in: nil, in: .page) { [self] result in
                        trace("geometry returned")
                        let value: Any?, error: Error?
                        switch result {
                        case .success(let response):
                            guard let fields = response as? [Any], fields.count == 6, let metrics = fields.last as? String else { fail("missing geometry metrics") }
                            trace(metrics)
                            value = response; error = nil
                        case .failure(let failure):
                            let info = failure as NSError
                            let reason = info.userInfo.values.compactMap { $0 as? String }.first { $0.hasPrefix("delete-notices: ") }
                            trace(reason ?? "geometry JS failed (code \(info.code))")
                            value = nil; error = failure
                        }
                        guard error == nil,let v=value as? [Any],v[0] as? Bool == false,let notes=v[1] as? [String],notes == ["alpha"],let titles=v[2] as? [String],Set(titles)==Set(["xbeta","gamma"]),let times=v[3] as? [Int],times.count==2,times.allSatisfy({$0>0 && $0<=12}),v[4] as? Bool == true else { fail("rapid delete notices: \(String(describing:value)), \(String(describing:error))") }
                        if let path=NativeBatch.environment["INKFLIT_DELETE_CAPTURE"] {
                            app.web.takeSnapshot(with:nil) { image,_ in
                                guard let tiff=image?.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:]) else { return }
                                try? png.write(to:URL(fileURLWithPath:path))
                            }
                        }
                        trace("verify rapid delete on disk")
                        do { let snap=try NoteFiles.read(app.storageURL.deletingLastPathComponent());guard snap.notes.map(\.content)==["alpha"] else { fail("rapid deletes not saved") } } catch { fail("cannot read after rapid deletion") }
                        trace("undo target -> JS")
                        app.web.evaluateJavaScript("[document.querySelector('.delete-notice.is-next .delete-notice-title')?.textContent,document.querySelectorAll('.delete-notice.is-next').length,document.querySelector('.delete-notice.is-next button')?.textContent]") { [self] value,error in
                            trace("undo target returned")
                            guard error == nil,let v=value as? [Any],v[0] as? String == "gamma",v[1] as? Int == 1,(v[2] as? String)?.contains("⌘U") == true else { fail("newest notice not highlighted: \(String(describing:value))") }
                            trace("first shortcut undo")
                            key(32,"u","u",.command); later { [self] in
                                trace("first restore -> JS")
                                app.web.evaluateJavaScript("[JSON.parse(window.exportNotesJSON()).notes.map(n=>n.content),document.querySelector('.delete-notice.is-next .delete-notice-title')?.textContent]") { [self] value,error in
                                    trace("first restore returned")
                                    guard error == nil,let v=value as? [Any],v[0] as? [String] == ["alpha","gamma"],v[1] as? String == "xbeta" else { fail("first shortcut did not restore newest: \(String(describing:value))") }
                                    trace("second shortcut undo")
                                    key(32,"u","u",.command)
                                    DispatchQueue.main.asyncAfter(deadline:.now()+0.7) { [self] in
                                        do { let snap=try NoteFiles.read(app.storageURL.deletingLastPathComponent());guard snap.notes.map(\.content)==["alpha","xbeta","gamma"] else { fail("restored notes lost order or content") } } catch { fail("cannot read restored notes") }
                                        trace("order verified, delete all")
                                        key(2,"d","d",.command);key(2,"d","d",.command);key(2,"d","d",.command)
                                        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [self] in
                                            trace("placeholder -> JS")
                                            app.web.evaluateJavaScript("[JSON.parse(window.exportNotesJSON()).notes.map(n=>n.content),document.querySelectorAll('.delete-notice').length]") { [self] value,error in
                                                trace("placeholder returned")
                                                guard error == nil, let v=value as? [Any],v[0] as? [String] == [""], v[1] as? Int == 3 else { fail("delete last note placeholder: \(String(describing:value))") }
                                                trace("individual restore -> JS")
                                                app.web.evaluateJavaScript("[...document.querySelectorAll('.delete-notice')].find(n=>n.querySelector('.delete-notice-title').textContent==='alpha').querySelector('button').click()") { [self] _,error in
                                                    trace("individual restore returned")
                                                    guard error == nil else { fail("could not restore last note") }
                                                    DispatchQueue.main.asyncAfter(deadline:.now()+0.7) { [self] in
                                                        do { let snap=try NoteFiles.read(app.storageURL.deletingLastPathComponent());guard snap.notes.map(\.content)==["alpha"] else { fail("placeholder was not removed on restore") } } catch { fail("cannot read last note restore") }
                                                        trace("restore verified, wait for expiry")
                                                        DispatchQueue.main.asyncAfter(deadline:.now()+12.5) { [self] in
                                                            trace("expiry -> JS")
                                                            app.web.evaluateJavaScript("document.querySelectorAll('.delete-notice').length") { [self] value,error in
                                                                trace("expiry returned")
                                                                guard error == nil, value as? Int == 0 else { fail("delete notices did not expire") }
                                                                do { let trash=app.storageURL.deletingLastPathComponent().appendingPathComponent("trash");guard (try FileManager.default.contentsOfDirectory(atPath:trash.path)).count>=3 else { fail("expired notes missing from trash") } } catch { fail("cannot inspect trash") }
                                                                trace("expiry and trash verified, create conflict")
                                                                do { try Data("external change".utf8).write(to:NoteFiles.noteURL(app.storageURL.deletingLastPathComponent(),"a"),options:.atomic) } catch { fail("could not create save conflict") }
                                                                key(2,"d","d",.command)
                                                                DispatchQueue.main.asyncAfter(deadline:.now()+0.7) { [self] in
                                                                    trace("save conflict -> JS")
                                                                    app.web.evaluateJavaScript("[JSON.parse(window.exportNotesJSON()).notes.map(n=>n.content),document.querySelectorAll('.delete-notice').length,document.getElementById('save').classList.contains('error')]") { [self] value,error in
                                                                        trace("save conflict returned")
                                                                        guard error == nil,let result=value as? [Any],result[0] as? [String] == ["alpha"],result[1] as? Int == 0,result[2] as? Bool == true else { fail("failed save did not prevent deletion: \(String(describing:value))") }
                                                                        guard (try? String(contentsOf:NoteFiles.noteURL(app.storageURL.deletingLastPathComponent(),"a"),encoding:.utf8)) == "external change" else { fail("delete overwrote externally modified note") }
                                                                        print("PASS rapid delete, sequential shortcut undo, individual restore, original order, last note, 12 second expiry and save conflict")
                                                                        app.restoreInputSource();return NativeBatch.finish(app)
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                }
            }
        }
    }
    static func startVimBoundaries(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testVimBoundaries() }
    }
    private func testVimBoundaries() {
        key(48, "\t"); later { [self] in
            app.web.evaluateJavaScript("[document.getElementById('mode').textContent,document.activeElement.classList.contains('cm-content')]") { [self] value,error in
                guard error == nil, let values=value as? [Any], values.count==2, values[0] as? String == "NORMAL", values[1] as? Bool == true else { fail("Tab changed normal mode or editor focus: \(String(describing:value))") }
                sequence([{ self.key(34,"i") }, { self.key(7,"x") }, { self.key(53,"\u{1b}") }]) { [self] in content { [self] text in
                    expect(text,"xabc","normal mode Tab leaves editor usable")
                    key(32,"u"); later { [self] in content { [self] text in
                        expect(text,"abc","undo after normal mode Tab")
                        testOpenPlainLines()

                    } }
                } }
            }
        }
    }
    private func testOpenPlainLines() {
        sequence([{ self.key(31,"o","o",.command) }, { self.key(7,"x") }, { self.key(53,"\u{1b}") }, { self.key(32,"u") }]) { [self] in content { [self] text in
            expect(text,"abc","undo line opened below plain text")
            key(15,"\u{12}","r",.control); later { [self] in content { [self] text in
                expect(text,"abc\nx","redo line opened below plain text")
                sequence([{ self.key(32,"u") }, { self.key(31,"O","o",[.command,.shift]) }, { self.key(16,"y") }, { self.key(53,"\u{1b}") }, { self.key(32,"u") }]) { [self] in content { [self] text in
                    expect(text,"abc","undo line opened above plain text")
                    key(15,"\u{12}","r",.control); later { [self] in content { [self] text in
                        expect(text,"y\nabc","redo line opened above plain text")
                        sequence([{ self.key(32,"u") }, { self.key(34,"i") }, { self.key(31,"o","o",.command) }, { self.key(8,"c") }, { self.key(53,"\u{1b}") }, { self.key(32,"u") }]) { [self] in content { [self] text in
                            expect(text,"abc","undo plain line opened in insert mode")
                            key(15,"\u{12}","r",.control); later { [self] in content { [self] text in
                                expect(text,"abc\nc","redo plain line opened in insert mode")
                                key(32,"u"); later { [self] in
                                    app.web.evaluateJavaScript("window.setVimEnabled(false)") { [self] _,error in
                                        guard error == nil else { fail("could not disable Vim for plain line test") }
                                        sequence([{ self.key(31,"o","o",.command) }, { self.key(6,"z") }, { self.key(6,"z","z",.command) }]) { [self] in content { [self] text in
                                            expect(text,"abc","undo plain line with Vim disabled")
                                            key(6,"Z","z",[.command,.shift]);later { [self] in content { [self] text in
                                                expect(text,"abc\nz","redo plain line with Vim disabled")
                                                app.web.evaluateJavaScript("window.setVimEnabled(true)") { [self] _,error in
                                                    guard error == nil else { fail("could not restore Vim") }
                                                    key(30,"]","]",.command); later { [self] in testTrailingBlank("list") }
                                                }
                                            } }
                                        } }
                                    }
                                }
                            } }
                        } }
                    } }
                } }
            } }
        } }
    }
    private func testTrailingBlank(_ mode: String) {
        let original=":::inkflit \(mode)\nfirst\n\n:::end", deleted=":::inkflit \(mode)\nfirst\n:::end"
        sequence([{ self.key(38,"j") }, { self.key(2,"d") }, { self.key(2,"d") }]) { [self] in content { [self] text in
            expect(text,deleted,"Vim dd removes trailing empty line in \(mode)")
            key(32,"u"); later { [self] in content { [self] text in
                expect(text,original,"Vim undo trailing empty line in \(mode)")
                key(15,"\u{12}","r",.control); later { [self] in content { [self] text in
                    expect(text,deleted,"Vim redo trailing empty line in \(mode)")
                    if mode == "list" { key(30,"]","]",.command); later { [self] in testTrailingBlank("code json") } }
                    else { print("PASS Vim Tab and block-boundary deletion"); testVimJoinLines() }
                } }
            } }
        } }
    }
    private func testVimJoinLines() {
        NativeBatch.task(.editorTask) { [self] in
            do {
                _ = try await app.web.callAsyncJavaScript(#"""
                    window.inkflitSelectNote('plain', true);
                    const editor = document.querySelector('.cm-content'), view = editor.cmTile.root.view;
                    const key = key => editor.dispatchEvent(new KeyboardEvent('keydown', {key,shiftKey:key === 'J',bubbles:true,cancelable:true}));
                    async function check(name, content, at, expected = content, keys = 'J') {
                      await window.inkflitNotesOperation({action:'replace',id:'plain',content});
                      const anchor = content.indexOf(at);
                      view.dispatch({selection:{anchor}});
                      for (const ch of keys) key(ch);
                      if (view.state.doc.toString() !== expected || view.cm.state.vim.insertMode) throw Error(name);
                      if (expected === content && view.state.selection.main.head !== anchor) throw Error(name + ' moved the cursor');
                      if (/sample-(one|two)/.test(editor.textContent)) throw Error(name + ' exposed an env value');
                      if (expected !== content) {
                        key('u');
                        if (view.state.doc.toString() !== content || /sample-(one|two)/.test(editor.textContent)) throw Error(name + ' undo');
                      }
                    }
                    const a = 'A=sample-one', b = 'B: sample-two';
                    await check('indented continuation', 'env\n' + a + '\n  tail', 'sample-one', 'env\n' + a + ' tail');
                    await check('empty value', 'env\nA=\n  tail', 'A=', 'env\nA= tail');
                    await check('blank row', 'env\n' + a + '\n  \n' + b, 'A=', 'env\n' + a + '\n' + b);
                    await check('counted J', 'env\n' + a + '\n  ' + b + '\nlast', 'A=', 'env\n' + a + ' ' + b + ' last', '3J');
                    await check('EOF', 'env\n' + a, 'sample-one');
                    await check('header', 'env: Test\n' + a, 'env');
                    await check('header before code', 'env\n~~~js\ncode\n~~~\n' + b, 'env');
                    await check('comment before entry', 'env\n# comment\n' + b, '#');
                    await check('block end', ':::inkflit env\n' + a + '\n:::end\noutside', 'A=');
                    await check('fence start', 'before\n~~~env\n' + a + '\n~~~', 'before');
                    await check('inside fence', '~~~env\n' + a + '\n' + b + '\n~~~', 'A=', '~~~env\n' + a + ' ' + b + '\n~~~');
                    await check('fence end', '~~~env\n' + a + '\n~~~\nafter', 'A=');
                    await check('embedded code', 'env\n' + a + '\n~~~js\ncode\n~~~', 'A=');
                    await check('inside code on env page', 'env\n~~~js\nleft\n  right\n~~~\n' + a, 'left', 'env\n~~~js\nleft right\n~~~\n' + a);
                    for (const header of ['', 'list\n', 'math\n', 'sum\n', 'avg\n', 'count\n', 'code js\n']) {
                      await check(header.trim() || 'plain', header + 'left\n  right', 'left', header + 'left right');
                    }
                    const block = '\n:::inkflit env\n' + b + '\n:::end';
                    await check('prose outside env', 'left\nright' + block, 'left', 'left right' + block);
                    """#, contentWorld: .page)
                print("PASS Vim Normal J, env masking, boundaries and undo across note types")
                testNoteNavigationAndLinks()
            } catch { fail("Vim J: \(error)") }
        }
    }
    private func testNoteNavigationAndLinks() {
        NativeBatch.task(.editorTask) { [self] in
            do {
                _ = try await app.web.callAsyncJavaScript(#"""
                    const check = (ok, message) => { if (!ok) throw Error(message); };
                    const attachment = '[report](../attachments/cGxhaW4/4e700609-377e-4204-af43-0cd967670770.txt)';
                    const content = [
                      'abcdefghijklmnopqrstuv', 'x', 'abcdefghijklmnopqrstuv',
                      ':::inkflit code js', 'abcdefghijklmnopqrstuv', ':::end',
                      'left ' + attachment + ' right abcdefghijklmnop', 'abcdefghijklmnopqrstuv',
                      'https://example.invalid/a_(b). shortcuts://run-shortcut?name=Demo',
                      'javascript://example.invalid', ':::inkflit env', 'HIDDEN=https://private.invalid', ':::end',
                    ].join('\n');
                    await window.inkflitNotesOperation({action:'replace',id:'plain',content});
                    window.inkflitSelectNote('plain', true);
                    window.setCodeLineNumbers(true, false);
                    const editor = document.querySelector('.cm-content');
                    const view = editor.cmTile.root.view;
                    const doc = view.state.doc;
                    const move = pos => view.dispatch({selection:{anchor:pos}});
                    const key = value => editor.dispatchEvent(new KeyboardEvent('keydown', {key:value,bubbles:true,cancelable:true}));
                    const current = () => view.state.selection.main.head;
                    const line = () => doc.lineAt(current()).number;
                    const x = pos => view.coordsAtPos(pos, 1).left;
                    const near = expected => Math.abs(x(current()) - expected) <= view.defaultCharacterWidth * .55 + .5;
                    move(doc.line(1).from + 10);
                    const goal = x(current());
                    key('j'); check(line() === 2 && current() === doc.line(2).from, 'short line did not clamp');
                    key('j'); check(line() === 3 && near(goal), 'short line lost the preferred column');
                    key('j'); check(line() === 5 && near(goal), 'code gutter shifted the preferred column');
                    key('k'); check(line() === 3 && near(goal), 'moving out of the code block lost the column');
                    move(doc.line(1).from + 6);
                    const mouseGoal = x(current());
                    key('2'); key('j');
                    check(line() === 3 && near(mouseGoal), 'counted movement reused a column set before the caret moved');

                    const attachmentStart = content.indexOf(attachment);
                    const attachmentEnd = attachmentStart + attachment.length;
                    check(editor.querySelector('.cm-attachment-link'), 'attachment icon did not render');
                    for (const pos of [attachmentStart, attachmentEnd + 4]) {
                      move(pos);
                      const iconLineGoal = x(current());
                      key('j'); check(line() === 8 && near(iconLineGoal), 'leaving an attachment row used source text width');
                      key('k'); check(line() === 7 && near(iconLineGoal) &&
                        (current() <= attachmentStart || current() >= attachmentEnd), 'returning to an attachment row entered its Markdown source');
                    }

                    const links = new Map([...editor.querySelectorAll('.cm-note-url')].map(element => [element.dataset.noteUrl, element]));
                    const https = 'https://example.invalid/a_(b)', scheme = 'shortcuts://run-shortcut?name=Demo';
                    check(links.size === 2 && links.has(https) && links.has(scheme), 'wrong URL markup or a private value was exposed');
                    const link = links.get(https), pointing = () => getComputedStyle(link).cursor === 'pointer';
                    check(!pointing(), 'a plain link used the hand cursor');
                    window.dispatchEvent(new KeyboardEvent('keydown', {key:'Meta',metaKey:true}));
                    check(pointing() && getComputedStyle(editor).cursor !== 'pointer', 'Command did not apply the hand only to links');
                    window.dispatchEvent(new KeyboardEvent('keyup', {key:'Meta'}));
                    check(!pointing(), 'releasing Command kept the hand cursor');
                    link.dispatchEvent(new PointerEvent('pointermove', {bubbles:true,metaKey:true}));
                    check(pointing(), 'entering a link with Command already held did not use the hand');
                    window.dispatchEvent(new Event('blur'));
                    check(!pointing(), 'losing focus kept the hand cursor');
                    const click = (element, metaKey) => element.dispatchEvent(new MouseEvent('click', {button:0,metaKey,bubbles:true,cancelable:true}));
                    click(links.get(https), false);
                    click(links.get(https), true);
                    click(links.get(scheme), true);
                    check(view.state.doc.toString() === content, 'link decoration or activation edited the note');

                    const wrapped = 'ordinary text '.repeat(16) + '\nnext logical line';
                    await window.inkflitNotesOperation({action:'replace',id:'plain',content:wrapped});
                    move(4);
                    const firstRow = view.coordsAtPos(current(), 1).top;
                    key('g'); key('j');
                    check(view.state.doc.lineAt(current()).number === 1 && view.coordsAtPos(current(), 1).top > firstRow,
                          'gj did not stay in the wrapped logical line');
                    key('g'); key('k'); key('j');
                    check(view.state.doc.lineAt(current()).number === 2, 'j did not skip the wrapped continuation');

                    const list = ['list', 'abcdefghijklmnopqrstuv', '    abcdefghijklmnopqrstuv'].join('\n');
                    await window.inkflitNotesOperation({action:'replace',id:'plain',content:list});
                    move(view.state.doc.line(2).from + 9);
                    const listGoal = x(current());
                    key('j');
                    check(view.state.doc.lineAt(current()).number === 3 && near(listGoal), 'list indentation shifted the column');
                    """#, contentWorld: .page)
                for _ in 0..<100 where app.testOpenedNoteURLs.count < 2 { try await Task.sleep(for: .milliseconds(15)) }
                guard app.testOpenedNoteURLs.map(\.absoluteString) == ["https://example.invalid/a_(b)", "shortcuts://run-shortcut?name=Demo"] else {
                    fail("note links did not send exactly the two Command-click targets to AppKit")
                }
                print("PASS Vim visual column with short lines, code gutters and attachments, and Command-click note links")
                app.restoreInputSource(); return NativeBatch.finish(app)
            } catch { fail("Vim columns and note links: \(error)") }
        }
    }
    static func startVimToggle(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor {
            if NativeBatch.environment["INKFLIT_VIM_RESTART_TEST"] == "1" { running?.testVimToggle() }
            else { running?.testInsertHide() }
        }
    }
    private func testInsertHide() {
        key(34, "i")
        waitForJavaScript("document.getElementById('mode').textContent === 'INSERT'") { [self] in
            app.hideWindow()
            later { [self] in
                guard !app.window.isVisible else { fail("window did not hide from Insert mode") }
                focusNoteEditor { [self] in
                    waitForJavaScript("document.getElementById('mode').textContent === 'NORMAL'") { [self] in
                        key(7, "x")
                        later { [self] in content { [self] text in
                            expect(text, "", "reopened editor executes Normal commands instead of inserting")
                            print("PASS hiding from Insert mode returns to Normal on reopen")
                            testVimToggle()
                        } }
                    }
                }
            }
        }
    }
    private func testVimToggle() {
        if NativeBatch.environment["INKFLIT_VIM_RESTART_TEST"] == "1" {
            guard !app.vimEnabled(), !app.vimDoubleEscape() else { fail("Vim preferences were not restored") }
            key(0,"a"); later { [self] in content { [self] text in
                expect(text,"a","direct input after restarting with Vim disabled")
                app.updateVimEnabled(true)
                testSingleEscapeInVim {
                    print("PASS single Escape preference applies after restart")
                    self.app.restoreInputSource(); return NativeBatch.finish(self.app)
                }
            } }
            return
        }
        guard app.vimEnabled(), app.vimDoubleEscape() else { fail("Vim and double Escape must be enabled by default") }
        app.showSettings()
        guard let settings=app.settingsController else { fail("settings missing") }
        settings.testSelectSettingsTab(2)
        guard settings.testVimSwitchState() else { fail("Vim switch initial state") }
        guard settings.testEditingControlsVisible() else { fail("editing settings controls clipped") }
        settings.testToggleVim()
        guard !app.vimEnabled() && !settings.testVimSwitchState() else { fail("Vim preference not saved") }
        settings.window?.orderOut(nil); app.showWindow()
        #if INKFLIT_INTERACTIVE
        let focusCondition = "document.hasFocus()"
        #else
        let focusCondition = "document.activeElement?.matches('.cm-content')"
        #endif
        waitForJavaScript("""
            (() => {
                const created = document.getElementById('created');
                const shortcut = document.getElementById('shortcut');
                const footer = document.querySelector('footer');
                const left = footer.getBoundingClientRect().left + parseFloat(getComputedStyle(footer).paddingLeft);
                const timestamp = created.getBoundingClientRect();
                return \(focusCondition) && !created.hidden && Math.abs(timestamp.left - left) < 1
                    && shortcut.getBoundingClientRect().left > timestamp.right;
            })()
            """) { [self] in
            sequence([{ self.key(0,"a") }, { self.key(11,"b") }]) { [self] in content { [self] text in
                expect(text,"ab","direct typing with Vim disabled")
                key(6,"z","z",.command); later { [self] in content { [self] text in
                    expect(text,"","standard undo with Vim disabled")
                    key(6,"Z","z",[.command,.shift]); later { [self] in content { [self] text in
                        expect(text,"ab","standard redo with Vim disabled")
                        key(30,"]","]",.command); later { [self] in
                            key(7,"x"); later { [self] in content { [self] text in
                                expect(text,"x","Vim setting survives note switch")
                                key(30,"]","]",.command); later { [self] in
                                    key(33,"{","[",.shift); later { [self] in content { [self] text in
                                        expect(text,":::inkflit code json\n{}\n:::end","code pairing with Vim disabled")
                                        key(33,"[","[",.command); later { [self] in
                                            app.showSettings(); settings.testToggleVim()
                                            guard app.vimEnabled() else { fail("Vim preference not enabled") }
                                            settings.window?.orderOut(nil); app.showWindow()
                                            later { [self] in
                                                key(34,"i"); key(8,"c"); key(53,"\u{1b}")
                                                later { [self] in content { [self] text in
                                                    expect(text,"xc","Vim insert mode after enabling")
                                                    key(32,"u"); later { [self] in content { [self] text in
                                                        expect(text,"x","Vim undo after enabling")
                                                        print("PASS native Vim settings toggle, editing and undo")
                                                        testVimEscapeWindow()
                                                    } }
                                                } }
                                            }
                                        }
                                    } }
                                }
                            } }
                        }
                    } }
                } }
            } }
        }
    }
    private func testVimEscapeWindow() {
        key(34, "i")
        later { [self] in
            key(53, "\u{1b}")
            waitForJavaScript("document.getElementById('mode').textContent === 'NORMAL' && document.getElementById('escape-hint').hidden") { [self] in
                key(53, "\u{1b}")
                waitForJavaScript("""
                    (() => {
                        const hint = document.getElementById('escape-hint');
                        const style = getComputedStyle(hint);
                        const surface = getComputedStyle(document.querySelector('.app'));
                        return !hint.hidden && style.color === surface.color && style.backgroundColor !== surface.color
                            && style.backgroundColor === getComputedStyle(document.getElementById('command-toast')).backgroundColor
                            && hint.getBoundingClientRect().bottom < document.querySelector('footer').getBoundingClientRect().top;
                    })()
                    """) { [self] in
                    guard app.window.isVisible else { fail("first Escape hid the Vim window") }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [self] in
                        app.web.evaluateJavaScript("document.getElementById('escape-hint').hidden") { [self] value, error in
                            guard error == nil, value as? Bool == true, app.window.isVisible else { fail("Escape hint did not expire") }
                            confirmVimEscape()
                        }
                    }
                }
            }
        }
    }
    private func confirmVimEscape() {
        key(53, "\u{1b}")
        waitForJavaScript("!document.getElementById('escape-hint').hidden") { [self] in
            guard app.window.isVisible else { fail("an expired Escape counted toward hiding the window") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) { [self] in
                key(53, "\u{1b}")
                later { [self] in
                    guard !app.window.isVisible else { fail("two Escapes inside the revised interval did not hide the Vim window") }
                    print("PASS native Vim Normal Escape confirms before the hint expires")
                    testSingleEscapePreference()
                }
            }
        }
    }
    private func testSingleEscapePreference() {
        app.showSettings()
        guard let settings = app.settingsController else { fail("settings missing") }
        settings.testSelectSettingsTab(2)
        settings.testToggleVimDoubleEscape()
        guard !app.vimDoubleEscape() else { fail("single Escape preference was not saved") }
        settings.window?.orderOut(nil)
        testSingleEscapeInVim { [self] in
            app.updateVimEnabled(false)
            focusNoteEditor { [self] in
                waitForJavaScript("document.getElementById('mode').hidden") { [self] in
                    key(53, "\u{1b}")
                    later { [self] in
                        guard !app.window.isVisible else { fail("Escape did not hide the window with Vim disabled") }
                        print("PASS native single Escape hides the window with Vim off")
                        app.restoreInputSource(); return NativeBatch.finish(app)
                    }
                }
            }
        }
    }
    private func testSingleEscapeInVim(_ completion: @escaping () -> Void) {
        focusNoteEditor { [self] in
            waitForJavaScript("!document.getElementById('mode').hidden && document.getElementById('mode').textContent === 'NORMAL'") { [self] in
                key(34, "i")
                waitForJavaScript("document.getElementById('mode').textContent === 'INSERT'") { [self] in
                    key(53, "\u{1b}")
                    waitForJavaScript("document.getElementById('mode').textContent === 'NORMAL'") { [self] in
                        guard app.window.isVisible else { fail("Escape from Insert also hid the window") }
                        key(53, "\u{1b}")
                        later { [self] in
                            guard !app.window.isVisible else { fail("single Escape in Normal mode did not hide the window") }
                            print("PASS single Escape in Normal mode when double Escape is off")
                            completion()
                        }
                    }
                }
            }
        }
    }
    static func startChecklist(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testListIndentation(alreadySelected: true) }
    }
    static func testCursorColors(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app)
        running?.focusNoteEditor { running?.checkCursorColors() }
    }
    private func checkCursorColors() {
        let script = """
        (() => {
          const host=document.createElement('div'); host.className='cm-editor cm-focused';
          const block=document.createElement('div'); block.className='cm-fat-cursor'; block.style.color='rgb(1, 2, 3)';
          const bar=document.createElement('div'); bar.className='cm-cursor'; host.append(block,bar); document.body.append(host);
          const errors=[];
          const root=getComputedStyle(document.documentElement), probe=document.createElement('span'); document.body.append(probe);
          probe.style.color=root.getPropertyValue('--ui-cursor'); const cursor=getComputedStyle(probe).color;
          probe.style.color=root.getPropertyValue('--ui-paper'); const paper=getComputedStyle(probe).color; probe.remove();
          const b=getComputedStyle(block), c=getComputedStyle(bar);
          if(b.backgroundColor!==cursor || b.color!==paper || c.borderLeftColor!==cursor) errors.push('focused cursor mismatch');
          block.style.color='transparent'; if(getComputedStyle(block).color!=='rgba(0, 0, 0, 0)') errors.push('partial cursor text must stay transparent');
          block.style.color='rgb(1, 2, 3)';
          host.remove(); return errors;
        })()
        """
        app.web.evaluateJavaScript(script) { [self] result, error in
            guard error == nil, let errors = result as? [String], errors.isEmpty else {
                fail("native cursor colors: \(String(describing: error)) \(String(describing: result))")
            }
            print("PASS native cursor colors on the default surface")
            waitForJavaScript("document.querySelector('.cm-editor.cm-focused .cm-fat-cursor')?.textContent === 'h'") { [self] in
                checkCursorReopen()
            }
        }
    }
    private func checkCursorReopen() {
        app.hideWindow()
        let hiddenCursor = "document.querySelector('.cm-editor:not(.cm-focused) .cm-fat-cursor')?.getClientRects().length === 0"
        waitForJavaScript(hiddenCursor) { [self] in
            guard !app.window.isVisible else { fail("note window did not hide") }
            focusNoteEditor { [self] in
                waitForJavaScript("""
                    (() => {
                        const cursor = document.querySelector('.cm-editor.cm-focused .cm-fat-cursor');
                        return !!cursor && cursor.textContent === 'h' && cursor.getBoundingClientRect().width > 0
                            && getComputedStyle(cursor).outlineStyle === 'none'
                            && getComputedStyle(cursor.parentElement).animationName.startsWith('cm-blink');
                    })()
                    """) { [self] in
                    print("PASS reopening restores the blinking Vim cursor without an outline or movement")
                    app.restoreInputSource(); return NativeBatch.finish(app)
                }
            }
        }
    }
    static func testTypography(_ app: AppDelegate) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let script = """
            (() => {
              const errors=[], lines=[...document.querySelectorAll('.cm-content .cm-line')];
              const find=text=>lines.find(line=>line.textContent.trim()===text);
              const body=find('// body note'), inner=find('// list note'), code=find('// code note');
              const item=find('List item'), dash=find('-');
              if(!body?.classList.contains('cm-note-comment-body') || !body.querySelector('.cm-note-comment-marker')) errors.push('body annotation missing');
              if(inner?.classList.contains('cm-note-comment-body') || code?.classList.contains('cm-note-comment-body')) errors.push('block comment styled as body');
              const sizes=[1,2,3,4,5,6].map(n=>parseFloat(getComputedStyle(document.querySelector('.cm-note-heading-'+n)).fontSize));
              if(sizes.some((size,i)=>i && size>=sizes[i-1])) errors.push('heading levels do not descend: '+sizes);
              if(find('# code heading')?.classList.contains('cm-note-heading')) errors.push('code styled as heading');
              if(!item?.querySelector('.list-checkbox') || item.querySelector('.tok-heading') ||
                 dash?.classList.contains('cm-note-heading') || !dash || dash.querySelector('.tok-heading')) errors.push('a dash after the list styled the checklist as a heading');
              for (const line of [item, dash, code]) {
                const style = getComputedStyle(line);
                const ratio = parseFloat(style.lineHeight) / parseFloat(style.fontSize);
                if (Math.abs(ratio - 1.65) > .02) errors.push('unexpected editor line spacing: '+ratio);
              }
              const root=getComputedStyle(document.documentElement), probe=document.createElement('span'); document.body.append(probe);
              probe.style.color=root.getPropertyValue('--ui-accent'); const accent=getComputedStyle(probe).color;
              if(getComputedStyle(body.querySelector('.cm-note-comment-marker')).color!==accent) errors.push('comment marker color');
              const active=body.classList.contains('cm-activeLine');
              for(const selected of [false,true]) {
                body.classList.toggle('cm-activeLine',selected);
                probe.style.backgroundColor=`rgba(${root.getPropertyValue('--ui-bar-rgb')}, ${selected ? .9 : .65})`;
                const style=getComputedStyle(body);
                if(getComputedStyle(body,'::before').backgroundColor!==getComputedStyle(probe).backgroundColor) errors.push('comment background');
                if(style.boxShadow!=='none' || parseFloat(style.paddingTop)<4 || parseFloat(style.paddingBottom)<4) errors.push('comment spacing or stripe');
              }
              body.classList.toggle('cm-activeLine',active); probe.remove();
              return errors;
            })()
            """
            app.web.evaluateJavaScript(script) { result, error in
                guard error == nil, let errors = result as? [String], errors.isEmpty else {
                    fputs("FAIL native typography: \(String(describing: error)) \(String(describing: result))\n", stderr); exit(1)
                }
                print("PASS native headings and body comments on the default palette")
                app.restoreInputSource(); return NativeBatch.finish(app)
            }
        }
    }
    static func startTypographyVim(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testTypographyVim(0) }
    }
    static func startCommentVim(_ app: AppDelegate) {
        let test = NativeCodeEditingTest(app)
        running = test
        test.focusNoteEditor {
            test.later { test.testCommentVim() }
        }
    }
    static func testCommentLayout(_ app: AppDelegate) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let script = """
            (() => {
              const errors=[], lines=[...document.querySelectorAll('.cm-content .cm-line')];
              const find=text=>lines.find(line=>line.textContent.trim()===text);
              const a=find('// first'), b=find('// second'), c=find('// third'), d=find('// after code'), e=find('// next'), f=find('// after list');
              if([a,b,c,d,e,f].some(line=>!line?.classList.contains('cm-note-comment-body'))) return ['missing body comments'];
              const inside=find('// inside list'), source=find('// code comment');
              if(inside?.classList.contains('cm-note-comment-body') || source?.classList.contains('cm-note-comment-body')) errors.push('feature comment styled as body');
              for(const group of [[a,b,c],[d,e]]) {
                group.forEach((line,index)=>{
                  const style=getComputedStyle(line), first=index===0, last=index===group.length-1;
                  if(parseFloat(style.borderTopLeftRadius)!==(first?6:0) || parseFloat(style.borderBottomLeftRadius)!==(last?6:0)) errors.push('incorrect group corners');
                  if(parseFloat(style.paddingTop)!==(first?4:1) || parseFloat(style.paddingBottom)!==(last?4:1)) errors.push('incorrect group padding');
                  if(index && Math.abs(line.getBoundingClientRect().top-group[index-1].getBoundingClientRect().bottom)>0.5) errors.push('comment background gap');
                });
              }
              const single=getComputedStyle(f);
              if(parseFloat(single.borderTopLeftRadius)!==6 || parseFloat(single.borderBottomLeftRadius)!==6) errors.push('isolated comment corners');
              const codeHeader=lines.find(line=>line.querySelector('.block-type')?.textContent.includes('代码') || line.querySelector('.block-type')?.textContent.includes('Code')) || document.querySelector('.cm-block-header-line');
              const headers=[...document.querySelectorAll('.cm-block-header-line')];
              const button=headers[0]?.querySelector('.block-type');
              if(!codeHeader || !button || button.getBoundingClientRect().top-c.getBoundingClientRect().bottom<8) errors.push('comment touches block header');
              const ends=[...document.querySelectorAll('.cm-block-end-line .block-end')];
              if(ends.length!==2 || d.getBoundingClientRect().top-ends[0].getBoundingClientRect().bottom<8 || f.getBoundingClientRect().top-ends[1].getBoundingClientRect().bottom<8) errors.push('comment touches block end');
              return errors;
            })()
            """
            app.web.evaluateJavaScript(script) { result, error in
                guard error == nil, let errors = result as? [String], errors.isEmpty else {
                    fputs("FAIL native comment layout: \(String(describing: error)) \(String(describing: result))\n", stderr); exit(1)
                }
                print("PASS grouped comments, isolated comments and adjacent feature blocks on the default palette")
                app.restoreInputSource(); return NativeBatch.finish(app)
            }
        }
    }
    static func startCommentGroupVim(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testCommentGroupVim() }
    }
    static func startBlockBoundary(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testBlockBoundary() }
    }
    static func startPlainText(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testPlainText() }
    }
    private func testPlainText() {
        key(40, "k", "k", .command); later { [self] in
            app.web.evaluateJavaScript("(() => { const item=[...document.querySelectorAll('.block-menu-item')].find(x=>x.querySelector('kbd')?.textContent==='text'); if(!item)return false; item.click(); return true; })()") { [self] value, error in
                guard error == nil, value as? Bool == true else { fail("convert to text action missing") }
                later { [self] in content { [self] text in
                    expect(text, "12", "convert block to plain text")
                    key(32, "u"); later { [self] in content { [self] text in
                        expect(text, ":::inkflit sum\n12\n:::end", "undo convert to text")
                        key(15, "\u{12}", "r", .control); later { [self] in content { [self] text in
                            expect(text, "12", "redo convert to text")
                            sequence([{ self.key(30, "]", "]", .command) }, { self.key(34, "i") }, { self.key(44, "/") }]) { [self] in
                                app.web.evaluateJavaScript("(() => { const menu=document.querySelector('#block-menu'); return {hidden:menu.hidden, ids:[...menu.querySelectorAll('kbd')].map(x=>x.textContent), text:document.querySelector('.cm-activeLine')?.textContent, mode:document.querySelector('#mode')?.textContent}; })()") { [self] value, error in
                                    guard error == nil, let info = value as? [String:Any], let hidden=info["hidden"] as? Bool, !hidden,
                                          let ids=info["ids"] as? [String], ids.contains("sum"), !ids.contains("text") else { fail("slash menu contents: \(String(describing: value))") }
                                    print("PASS slash menu and undoable block-to-text conversion")
                                    app.restoreInputSource(); return NativeBatch.finish(app)
                                }
                            }
                        } }
                    } }
                } }
            }
        }
    }
    private func activeLine(_ completion: @escaping (String) -> Void) {
        app.web.evaluateJavaScript("(() => { const line=document.querySelector('.cm-activeLine'); return line ? JSON.stringify({text:line.textContent,classes:line.className}) : null; })()") { [self] value, error in
            guard error == nil, let result = value as? String else { fail("could not inspect active line") }
            completion(result)
        }
    }
    private func testBlockBoundary() {
        sequence([{ self.key(5, "G", "g", .shift) }, { self.key(34, "i") }, { self.key(126, "\u{f700}") }]) { [self] in
            activeLine { [self] line in
                guard !line.contains("cm-block-end-line") && !line.contains("calculation-result") else { fail("arrow up selected the result line") }
                key(125, "\u{f701}"); later { [self] in activeLine { [self] next in
                    guard next.contains("plain") && !next.contains("cm-block-header-line") else { fail("arrow down did not reach the next block: \(next)") }
                sequence([{ self.key(53, "\u{1b}") }, { self.key(30, "]", "]", .command) }, { self.key(0, "A", "a", .shift) }, { self.key(36, "\r") }]) { [self] in
                    content { [self] text in
                        let expected = ":::inkflit sum\n12\n\n:::end"
                        expect(text, expected, "Return after nonempty final block line")
                        key(36, "\r"); later { [self] in content { [self] value in
                            expect(value, ":::inkflit sum\n12\n\n\n:::end", "Return on final blank line extends the block")
                            key(18, "1"); later { [self] in content { [self] nextValue in
                                expect(nextValue, ":::inkflit sum\n12\n\n1\n:::end", "Return leaves the cursor on the new line inside the block")
                                print("PASS block boundary navigation and Return")
                                testEmptyBlockAndLiteralTask()
                            } }
                        } }
                    }
                }
                } }
            }
        }
    }
    private func testEmptyBlockAndLiteralTask() {
        sequence([{ self.key(53, "\u{1b}") }, { self.key(30, "]", "]", .command) },
                  { self.key(34, "i") }, { self.key(7, "x") }, { self.key(53, "\u{1b}") }]) { [self] in
            content { [self] text in
                expect(text, ":::inkflit code js\nx\n:::end", "Vim insert opens a content line in an empty block")
                key(30, "]", "]", .command)
                later { [self] in
                    let script = """
                    document.querySelector('.cm-content')?.textContent.includes('[x] literal')
                        && !document.querySelector('.cm-content .task-checkbox')
                    """
                    app.web.evaluateJavaScript(script) { [self] result, error in
                        guard error == nil, result as? Bool == true else { fail("a code note rendered literal [x] as a task") }
                        print("PASS task syntax remains literal in a code note")
                        app.restoreInputSource(); return NativeBatch.finish(app)
                    }
                }
            }
        }
    }
    private func testCommentGroupVim() {
        let original = "// first\n// second\n// third\n:::inkflit code js\n// code comment\nconst x = 3;\n:::end\n// after code\n// next\n:::inkflit list\n// inside list\napple\n:::end\n// after list"
        let changed = original.replacingOccurrences(of: "// second", with: "// secondx")
        sequence([{ self.key(38, "j") }, { self.key(0, "A", "a", .shift) }, { self.key(7, "x") }, { self.key(53, "\u{1b}") }]) { [self] in
            content { [self] text in
                expect(text, changed, "Vim edit inside grouped comments")
                key(32, "u"); later { [self] in content { [self] text in
                    expect(text, original, "Vim undo inside grouped comments")
                    key(15, "\u{12}", "r", .control); later { [self] in content { [self] text in
                        expect(text, changed, "Vim redo inside grouped comments")
                        sequence([{ self.key(38, "j") }, { self.key(38, "j") }]) { [self] in
                            app.web.evaluateJavaScript("document.querySelector('.cm-activeLine')?.textContent.trim()") { [self] value, error in
                                guard error == nil, value as? String == "// code comment" else { fail("Vim movement from comments into feature block: \(String(describing: value))") }
                                print("PASS Vim movement from grouped comments into adjacent code block")
                                app.restoreInputSource(); return NativeBatch.finish(app)
                            }
                        }
                    } }
                } }
            }
        }
    }
    private func checkCommentCursor(_ mode: String, completion: @escaping () -> Void) {
        let script = """
        (() => {
          const root=getComputedStyle(document.documentElement), probe=document.createElement('span'); document.body.append(probe);
          probe.style.color=root.getPropertyValue('--ui-cursor'); const expected=getComputedStyle(probe).color; probe.remove();
          const normal='\(mode)'==='normal', line=document.querySelector('.cm-note-comment-body.cm-activeLine');
          const cursor=document.querySelector(normal ? '.cm-fat-cursor' : '.cm-cursorLayer:not(.cm-vimCursorLayer) .cm-cursor-primary');
          if(!line) return 'the active line is not a body comment';
          if(!cursor) return 'the cursor is missing';
          if(!document.querySelector('.cm-editor.cm-focused')) return 'the editor lacks focus (document.hasFocus: '+document.hasFocus()+')';
          const style=getComputedStyle(cursor), actual=normal ? style.backgroundColor : style.borderLeftColor;
          if(cursor.getBoundingClientRect().height<=0) return 'the cursor has no height';
          return actual===expected ? '' : 'expected '+expected+' but got '+actual;
        })()
        """
        app.web.evaluateJavaScript(script) { [self] result, error in
            guard error == nil, let mismatch = result as? String else {
                fail("could not read the comment cursor in \(mode): \(String(describing: error))")
            }
            if !mismatch.isEmpty {
                fail("comment cursor mismatch in \(mode): \(mismatch) (key window: \(app.window.isKeyWindow))")
            }
            completion()
        }
    }
    private func testCommentVim() {
        checkCommentCursor("normal") { [self] in
            key(0, "A", "a", .shift); later { [self] in
                checkCommentCursor("insert") { [self] in
                    sequence([{ self.key(7, "x") }, { self.key(53, "\u{1b}") }]) { [self] in
                        content { [self] text in
                            expect(text, "// body notex", "comment insert")
                            checkCommentCursor("normal") { [self] in
                                key(32, "u"); later { [self] in content { [self] text in
                                    expect(text, "// body note", "comment undo")
                                    key(15, "\u{12}", "r", .control); later { [self] in content { [self] text in
                                        expect(text, "// body notex", "comment redo")
                                        print("PASS comment Vim cursors, edit, undo and redo")
                                        app.restoreInputSource(); return NativeBatch.finish(app)
                                    } }
                                } }
                            }
                        }
                    }
                }
            }
        }
    }
    static func startFileStorage(_ app: AppDelegate) {
        let test = NativeCodeEditingTest(app)
        running = test
        if NativeBatch.environment["INKFLIT_RECOVERY_CONFLICT_TEST"] == "1" {
            let first = NativeBatch.environment["INKFLIT_RECOVERY_FIRST_LAUNCH"] == "1"
            let ready = "Boolean(window.exportNotesJSON?.())" + (first ? " && document.getElementById('save').classList.contains('error')" : "")
            test.waitForJavaScript(ready) { test.testRecoveryConflict() }
        } else {
            test.focusNoteEditor { test.testFileStorage() }
        }
    }
    static func startAutosave(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testAutosave() }
    }
    static func startOnboarding(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.testOnboarding() }
    }
    static func startReadingNavigation(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor {
            running?.testPageSlides {
                running?.testPageEdgeFeedback { running?.testReadingAndNavigation() }
            }
        }
    }
    private func testReadingAndNavigation() {
        let script = """
        (() => {
          const errors=[], root=document.documentElement, lines=[...document.querySelectorAll('.cm-content .cm-line')];
          const shortcut=lines.find(line=>line.textContent.includes('⌘[ / ⌘]'));
          const formatting=lines.find(line=>line.textContent.includes('**粗體**'));
          const markers=[...(shortcut?.querySelectorAll('.tok-meta')||[]),...(formatting?.querySelectorAll('.tok-meta')||[])];
          const url=formatting?.querySelector('.tok-url');
          if(markers.length<4 || !url) return ['Markdown markers or link missing'];
          const color=value=>{const p=document.createElement('span');p.style.color=value;document.body.append(p);const c=getComputedStyle(p).color;p.remove();return c};
          const luminance=value=>{const v=value.match(/\\d+(?:\\.\\d+)?/g).slice(0,3).map(x=>Number(x)/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4);return v[0]*.2126+v[1]*.7152+v[2]*.0722};
          const style=getComputedStyle(root), fg=color(style.getPropertyValue('--ui-button')), bg=color(style.getPropertyValue('--ui-paper'));
          const a=luminance(fg),b=luminance(bg);if((Math.max(a,b)+.05)/(Math.min(a,b)+.05)<4.5) errors.push('insufficient contrast');
          const muted=color(style.getPropertyValue('--ui-muted'));
          for(const marker of markers) {
            const expected=marker.closest('.cm-activeLine') ? fg : muted;
            if(getComputedStyle(marker).color!==expected) errors.push('Markdown marker chrome '+marker.textContent);
            const m=luminance(getComputedStyle(marker).color);
            if((Math.max(m,b)+.05)/(Math.min(m,b)+.05)<4.5) errors.push('unreadable Markdown marker '+marker.textContent);
          }
          if(getComputedStyle(url).color!==fg) errors.push('unreadable link');
          const token=lines.find(line=>line.textContent.includes('"value"'))?.querySelector('.tok-string');
          if(!token || getComputedStyle(token).color!==color(style.getPropertyValue('--syntax-string'))) errors.push('code string color changed');
          const p=document.getElementById('previous'),n=document.getElementById('next');
          if(!p.disabled || n.disabled || document.getElementById('position').textContent!=='1 / 3')errors.push('initial navigation');
          if(!p.title.includes('⌘[') || !n.title.includes('⌘]'))errors.push('navigation shortcuts');
          return errors;
        })()
        """
        app.web.evaluateJavaScript(script) { [self] value, error in
            guard error == nil, let errors=value as? [String], errors.isEmpty else { fail("Markdown appearance: \(String(describing: error)) \(String(describing: value))") }
            print("PASS Markdown marker contrast and code highlighting on the default palette")
            key(30, "]", "]", .command); later { [self] in checkNavigation("second", "2 / 3", false, false) { [self] in
                key(30, "]", "]", .command); later { [self] in checkNavigation("third", "3 / 3", false, true) { [self] in
                    key(33, "[", "[", .command); later { [self] in checkNavigation("second", "2 / 3", false, false) { [self] in
                        app.web.evaluateJavaScript("document.getElementById('previous').click()") { [self] _, error in
                            guard error == nil else { fail("could not click previous") }
                            later { [self] in checkNavigation("first", "1 / 3", true, false) { [self] in
                                app.web.evaluateJavaScript("document.getElementById('next').click()") { [self] _, error in
                                    guard error == nil else { fail("could not click next") }
                                    later { [self] in checkNavigation("second", "2 / 3", false, false) { [self] in
                                        key(18, "1", "1", .command); later { [self] in checkNavigation("first", "1 / 3", true, false) { [self] in
                                            key(30, "}", "}", [.command, .shift]); later { [self] in checkNavigation("third", "3 / 3", false, true) { [self] in
                                                key(33, "{", "{", [.command, .shift]); later { [self] in checkNavigation("first", "1 / 3", true, false) { [self] in
                                                    print("PASS arrow buttons and Cmd bracket navigation follow page order")
                                                    print("PASS Cmd-Shift brackets jump to the first and last note")
                                                    testNoteScrollCues()
                                                } }
                                            } }
                                        } }
                                    } }
                                }
                            } }
                        }
                    } }
                } }
            } }
        }
    }
    private func testPageSlides(_ completion: @escaping () -> Void) {
        let script = """
        (() => {
          const page = document.getElementById('note-page');
          const outgoing = () => document.querySelector('.note-page-outgoing');
          const errors = [];
          const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
          function turn(button, direction, selected) {
            const previousContent = page.querySelector('.cm-content').textContent;
            document.getElementById(button).click();
            if (JSON.parse(window.exportNotesJSON()).selected !== selected) errors.push('editor did not switch immediately');
            const departing = outgoing();
            if (reducedMotion) {
              if (departing || page.getAnimations().length) errors.push('animation played with reduced motion');
              return;
            }
            const [enter] = page.getAnimations();
            const [exit] = departing?.getAnimations() ?? [];
            if (!enter || !exit) { errors.push(button + ' did not animate both pages'); return; }
            if (!departing.inert || departing.getAttribute('aria-hidden') !== 'true') errors.push('departing page is interactive');
            if (departing.querySelector('.cm-content')?.textContent !== previousContent) errors.push('departing content changed');
            const duration = enter.effect.getTiming().duration;
            enter.pause(); exit.pause();
            enter.currentTime = exit.currentTime = duration * .4;
            const left = page.parentElement.getBoundingClientRect().left;
            const offset = element => direction * (element.getBoundingClientRect().left - left);
            if (offset(page) < 5 || offset(departing) > -5) errors.push(button + ' slides in the wrong direction');
            enter.currentTime = duration * .72;
            if (offset(page) > -4) errors.push(button + ' did not rebound');
          }
          turn('next', 1, 'second');
          const firstDeparture = outgoing();
          turn('previous', -1, 'first');
          if (firstDeparture?.isConnected || document.querySelectorAll('.note-page-outgoing').length > 1) {
            errors.push('rapid navigation retained a stale page');
          }
          for (const animation of page.getAnimations()) animation.finish();
          return errors;
        })()
        """
        app.web.evaluateJavaScript(script) { [self] value, error in
            guard error == nil, let errors = value as? [String], errors.isEmpty else {
                fail("page slide: \(String(describing: error)) \(String(describing: value))")
            }
            waitForJavaScript("!document.querySelector('.note-page-outgoing') && !document.getElementById('note-page').getAnimations().length") {
                print("PASS directional page slides, rebound and rapid navigation cleanup")
                completion()
            }
        }
    }
    private func testPageEdgeFeedback(_ completion: @escaping () -> Void) {
        key(33, "[", "[", .command)
        checkPageNudge("first", offsetSign: 1) { [self] in
            key(30, "}", "}", [.command, .shift])
            waitForJavaScript("""
                (() => {
                  if (JSON.parse(window.exportNotesJSON()).selected !== 'third') return false;
                  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return true;
                  const slide = document.getElementById('note-page').getAnimations()[0];
                  if (!slide || !document.querySelector('.note-page-outgoing')) return false;
                  slide.pause();
                  return true;
                })()
                """) { [self] in
                key(30, "]", "]", .command)
                app.web.evaluateJavaScript("""
                    (() => {
                      if (matchMedia('(prefers-reduced-motion: reduce)').matches) return true;
                      const slides = document.getElementById('note-page').getAnimations();
                      if (slides.length !== 1 || !document.querySelector('.note-page-outgoing')) return false;
                      slides[0].finish();
                      return true;
                    })()
                    """) { [self] value, error in
                    guard error == nil, value as? Bool == true else { fail("boundary shortcut interrupted the slide") }
                    checkPageNudge("third", offsetSign: -1) { [self] in
                        app.web.evaluateJavaScript("window.inkflitSelectNote('first')") { [self] value, error in
                            guard error == nil, value as? Bool == true else { fail("could not restore initial page") }
                            print("PASS first and last page shortcut feedback, including a blocked turn during a slide")
                            completion()
                        }
                    }
                }
            }
        }
    }
    private func checkPageNudge(_ note: String, offsetSign: Int, _ completion: @escaping () -> Void) {
        waitForJavaScript("""
            (() => {
              if (JSON.parse(window.exportNotesJSON()).selected !== '\(note)' || document.querySelector('.note-page-outgoing')) return false;
              const page = document.getElementById('note-page');
              const [nudge, extra] = page.getAnimations();
              if (matchMedia('(prefers-reduced-motion: reduce)').matches) return !nudge;
              if (!nudge || extra) return false;
              nudge.pause();
              nudge.currentTime = nudge.effect.getTiming().duration * .32;
              const delta = page.getBoundingClientRect().left - page.parentElement.getBoundingClientRect().left;
              nudge.finish();
              return delta * \(offsetSign) > 5;
            })()
            """, completion)
    }
    private func testNoteScrollCues() {
        app.window.setContentSize(NSSize(width: 440, height: 530))
        let script = """
        const scroller = document.querySelector('#editor .cm-scroller');
        const editorWidth = () => [scroller.clientWidth, scroller.offsetWidth];
        async function expectCues(above, below, stage) {
          for (let frame = 0; frame < 30; frame++) {
            const up = document.querySelector('.note-scroll-above');
            const down = document.querySelector('.note-scroll-below');
            if (up?.hidden === !above && down?.hidden === !below) return;
            await new Promise(resolve => requestAnimationFrame(resolve));
          }
          throw Error('Incorrect scroll cues ' + stage);
        }
        await expectCues(false, false, 'for a short note');
        const viewport = document.querySelector('main');
        const originalFlex = viewport.style.flex;
        viewport.style.flex = '0 0 80px';
        await expectCues(false, true, 'after reducing the viewport height');
        viewport.style.flex = originalFlex;
        await expectCues(false, false, 'after restoring the viewport height');
        const longNote = Array.from({ length: 160 }, (_, index) => 'Note line ' + (index + 1)).join('\\n');
        await window.inkflitNotesOperation({ action: 'replace', id: 'first', content: longNote });
        scroller.scrollTop = 0;
        await expectCues(false, true, 'at the top');
        const [clientWidth, offsetWidth] = editorWidth();
        if (clientWidth !== offsetWidth) throw Error('The note scroller still reserves a scrollbar gutter');
        scroller.scrollTop = scroller.scrollHeight / 2;
        await expectCues(true, true, 'in the middle');
        scroller.scrollTop = scroller.scrollHeight;
        await expectCues(true, false, 'at the bottom');
        await window.inkflitNotesOperation({ action: 'replace', id: 'first', content: 'Short note again' });
        await expectCues(false, false, 'after shortening the note');
        const resizeNote = Array.from({ length: 15 }, (_, index) => 'Note line ' + (index + 1)).join('\\n');
        await window.inkflitNotesOperation({ action: 'replace', id: 'first', content: resizeNote });
        await expectCues(false, false, 'before resizing the window');
        return true;
        """
        app.web.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("note scroll cues: \(error)") }
            print("PASS note scroll cues track scrolling and content changes without a scrollbar gutter")
            testScrollCuesOnWindowResize()
        }
    }
    private func testScrollCuesOnWindowResize() {
        let below = "document.querySelector('.note-scroll-below').hidden"
        app.window.setContentSize(NSSize(width: 440, height: 330))
        waitForJavaScript("window.innerHeight === 330 && !\(below)") { [self] in
            app.window.setContentSize(NSSize(width: 440, height: 530))
            waitForJavaScript("window.innerHeight === 530 && \(below)") { [self] in
                print("PASS note scroll cues update when the native window resizes")
                testPageScrollRestoration()
            }
        }
    }
    private func testPageScrollRestoration() {
        let script = """
        for (const id of ['first', 'second']) {
          const text = Array.from({ length: 160 }, (_, index) => id + ' line ' + (index + 1)).join('\\n');
          await window.inkflitNotesOperation({ action: 'replace', id, content: text });
        }
        return true;
        """
        app.web.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("could not prepare the page scroll fixture: \(error)") }
            key(5, "G", "g", .shift)
            waitForJavaScript("document.querySelector('#editor .cm-activeLine')?.textContent === 'first line 160' && document.querySelector('#editor .cm-scroller').scrollTop > 100") { [self] in
                checkPageScrollRoundTrip()
            }
        }
    }
    private func checkPageScrollRoundTrip() {
        let script = """
        const scroller = () => document.querySelector('#editor .cm-scroller');
        const previous = document.getElementById('previous');
        const next = document.getElementById('next');
        const nextFrame = () => new Promise(resolve => requestAnimationFrame(resolve));
        async function expectScroll(position, stage) {
          for (let frame = 0; frame < 30; frame++) {
            if (Math.abs(scroller().scrollTop - position) < 2) return;
            await nextFrame();
          }
          throw Error(stage + ' expected scrollTop ' + position + ', got ' + scroller().scrollTop);
        }
        const firstOffset = scroller().scrollTop;
        next.click();
        await nextFrame();
        await nextFrame();
        const secondTarget = Math.floor(scroller().scrollHeight / 3);
        scroller().scrollTop = secondTarget;
        await nextFrame();
        await nextFrame();
        const secondOffset = scroller().scrollTop;
        if (secondOffset < 100) throw Error('The second note did not scroll');
        previous.click();
        await expectScroll(firstOffset, 'returning to the last line of the first note');
        if (document.querySelector('#editor .cm-activeLine')?.textContent !== 'first line 160') {
          throw Error('The first note lost its cursor position');
        }
        next.click();
        await expectScroll(secondOffset, 'restoring the second note');
        previous.click();
        next.click();
        previous.click();
        await expectScroll(firstOffset, 'returning after two immediate page turns');
        await window.inkflitNotesOperation({ action: 'delete', id: 'first' });
        document.querySelector('.delete-notice.is-next .delete-notice-undo').click();
        await expectScroll(firstOffset, 'restoring the deleted note');
        return true;
        """
        app.web.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("page scroll restoration: \(error)") }
            print("PASS cursor and independent scroll positions restore after regular and rapid page turns")
            app.restoreInputSource(); return NativeBatch.finish(app)
        }
    }
    private func checkNavigation(_ selected: String, _ position: String, _ previousDisabled: Bool, _ nextDisabled: Bool, completion: @escaping () -> Void) {
        let script = "(() => { const s=JSON.parse(window.exportNotesJSON()); return [s.selected,document.getElementById('position').textContent,document.getElementById('previous').disabled,document.getElementById('next').disabled]; })()"
        app.web.evaluateJavaScript(script) { [self] value, error in
            guard error == nil, let info=value as? [Any], info.count == 4, info[0] as? String == selected,
                  info[1] as? String == position, info[2] as? Bool == previousDisabled, info[3] as? Bool == nextDisabled else { fail("navigation state: \(String(describing: value))") }
            completion()
        }
    }
    private func testOnboarding() {
        let systemLanguage = NativeBatch.environment["INKFLIT_TEST_SYSTEM_LANGUAGE"] ?? "en"
        let expected = NativeBatch.environment["INKFLIT_TEST_EXPECT_LANGUAGE"] ?? Localization.resolve([systemLanguage])
        do {
            let snapshot = try NoteFiles.read(app.storageURL.deletingLastPathComponent())
            let contents = try Onboarding.contents(language: expected)
            guard snapshot.notes.map(\.content) == [contents[0]], snapshot.selected == snapshot.notes.first?.id else { fail("first run did not create the system-language guides") }
        } catch { fail("could not read first-run guides: \(error)") }
        print("PASS first-run guide language \(expected)")
        if NativeBatch.environment["INKFLIT_ONBOARDING_LOCALE_ONLY"] == "1" { app.restoreInputSource(); return NativeBatch.finish(app) }
        testOnboardingConflictAndCreate()
    }
    private func testOnboardingConflictAndCreate() {
        let directory = app.storageURL.deletingLastPathComponent()
        let snapshot: NoteSnapshot
        do { snapshot = try NoteFiles.read(directory) } catch { fail("could not read guide fixture") }
        let first = NoteFiles.noteURL(directory, snapshot.notes[0].id), original = Data(snapshot.notes[0].content.utf8)
        do { try Data("external change".utf8).write(to: first, options: .atomic) } catch { fail("could not create guide conflict") }
        app.generateOnboarding { [self] error in
            guard error != nil, (try? String(contentsOf: first, encoding: .utf8)) == "external change" else { fail("guide generation overwrote an external change") }
            app.web.evaluateJavaScript("JSON.parse(window.exportNotesJSON()).notes.length") { [self] value, error in
                guard error == nil, (value as? NSNumber)?.intValue == 1 else { fail("failed guide generation changed the editor") }
                do { try original.write(to: first, options: .atomic) } catch { fail("could not restore guide fixture") }
                print("PASS guide regeneration preserves external changes")
                createOnboardingUserNote()
            }
        }
    }
    private var guideCount: Int { (try? Onboarding.contents(language: Localization.current).count) ?? 0 }
    private func createOnboardingUserNote() {
        app.web.evaluateJavaScript("window.confirm=()=>true; document.getElementById('new').click()") { [self] _, error in
            guard error == nil else { fail("could not create user note") }
            later { [self] in
                sequence([{ self.key(34, "i") }, { self.key(32, "u") }, { self.key(53, "\u{1b}") }]) { [self] in
                    app.requestFlush { [self] success, _ in
                        guard success else { fail("could not save user note") }
                        do {
                            let snapshot = try NoteFiles.read(app.storageURL.deletingLastPathComponent())
                            // New notes go last; ⌘1 returns to the first guide before deleting the guides.
                            guard let user = snapshot.notes.last, user.content == "u", snapshot.notes.count == 2 else { fail("user note missing") }
                            key(18, "1", "1", .command)
                            later { [self] in deleteGuideNotes(1, user: user) }
                        } catch { fail("could not read user note: \(error)") }
                    }
                }
            }
        }
    }
    static func testOnboardingCollision(_ app: AppDelegate) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            app.web.evaluateJavaScript("document.querySelector('#save').classList.contains('error')") { value, error in
                let directory = app.storageURL.deletingLastPathComponent()
                let sentinel = directory.appendingPathComponent("notes/existing.md")
                guard error == nil, value as? Bool == true,
                      (try? String(contentsOf: sentinel, encoding: .utf8)) == "existing data",
                      !FileManager.default.fileExists(atPath: NoteFiles.index(directory).path) else {
                    fputs("FAIL onboarding initialization overwrote or hid an existing-data conflict\n", stderr); exit(1)
                }
                print("PASS onboarding refuses to overwrite existing data")
                app.restoreInputSource(); return NativeBatch.finish(app)
            }
        }
    }
    private func waitForNoteCount(_ expected: Int, attempts: Int = 20, completion: @escaping () -> Void) {
        app.web.evaluateJavaScript("JSON.parse(window.exportNotesJSON()).notes.length") { [self] value, error in
            guard error == nil else { fail("could not inspect note count") }
            if (value as? NSNumber)?.intValue == expected { completion(); return }
            guard attempts > 0 else { fail("note count did not reach \(expected)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in waitForNoteCount(expected, attempts: attempts-1, completion: completion) }
        }
    }
    private func deleteGuideNotes(_ remaining: Int, user: StoredNote) {
        if remaining == 0 {
            do {
                let snapshot = try NoteFiles.read(app.storageURL.deletingLastPathComponent())
                guard snapshot.notes == [user], snapshot.selected == user.id else { fail("deleting guides changed the user note") }
            } catch { fail("could not inspect remaining note: \(error)") }
            app.web.evaluateJavaScript("document.getElementById('new').click()") { [self] _, error in
                guard error == nil else { fail("could not create a second user note") }
                later { [self] in
                    sequence([{ self.key(34, "i") }, { self.key(9, "v") }, { self.key(53, "\u{1b}") }]) { [self] in
                        app.requestFlush { [self] success, _ in
                            guard success else { fail("could not save second user note") }
                            do {
                                let users = try NoteFiles.read(app.storageURL.deletingLastPathComponent()).notes
                                guard users.count == 2, users[0] == user, users[1].content == "v" else { fail("second user note missing") }
                                regenerateGuides(before: users)
                            } catch { fail("could not inspect existing notes: \(error)") }
                        }
                    }
                }
            }
            return
        }
        app.web.evaluateJavaScript("document.getElementById('delete').click()") { [self] _, error in
            guard error == nil else { fail("could not delete guide") }
            waitForNoteCount(remaining) { [self] in
                app.requestFlush { [self] success, _ in
                    guard success else { fail("could not save guide deletion") }
                    deleteGuideNotes(remaining-1, user: user)
                }
            }
        }
    }
    private func regenerateGuides(before users: [StoredNote]) {
        app.showSettings()
        guard let settings = app.settingsController, settings.testGenerateOnboarding() else { fail("guide settings button missing or clipped") }
        waitForNoteCount(guideCount + users.count) { [self] in
            app.requestFlush { [self] success, _ in
                    guard success else { fail("regenerated guides were not saved") }
                    do {
                        let snapshot = try NoteFiles.read(app.storageURL.deletingLastPathComponent())
                        let guides = try Onboarding.contents(language: Localization.current)
                        guard snapshot.notes.count == guides.count + users.count, Array(snapshot.notes.prefix(guides.count)).map(\.content) == guides,
                              Array(snapshot.notes.suffix(users.count)) == users, snapshot.selected == snapshot.notes.first?.id else { fail("regenerated guides were not placed before existing user notes") }
                    } catch { fail("could not inspect regenerated guides: \(error)") }
                    print("PASS guide deletion and regeneration before existing notes")
                    app.restoreInputSource(); return NativeBatch.finish(app)
            }
        }
    }
    static func startAutosaveStream(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app); app.showWindow()
        running?.focusNoteEditor { running?.key(34, "i"); running?.streamStartedAt = ProcessInfo.processInfo.systemUptime; running?.testAutosaveStream(0) }
    }
    private func testAutosaveStream(_ index: Int) {
        if index == 15 {
            guard let first = app.testSaveTimes.first, first - streamStartedAt <= 2.35 else { fail("continuous typing exceeded the maximum save delay") }
            app.requestFlush { [self] success, _ in
                guard success else { fail("continuous typing final flush failed") }
                do { guard try NoteFiles.read(app.storageURL.deletingLastPathComponent()).notes[0].content == String(repeating:"x",count:15) + "one" else { fail("continuous typing content lost") } }
                catch { fail("could not read continuous typing save: \(error)") }
                print("PASS continuous typing is saved within the maximum delay")
                app.restoreInputSource(); return NativeBatch.finish(app)
            }
            return
        }
        key(7, "x")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [self] in testAutosaveStream(index + 1) }
    }
    private func testAutosave() {
        let directory = app.storageURL.deletingLastPathComponent()
        sequence([{ self.key(34, "i") }, { self.key(0, "a") }, { self.key(11, "b") }, { self.key(8, "c") }]) { [self] in
            guard app.testSuccessfulSaves == 0 else { fail("burst wrote before the debounce interval") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
                do { guard app.testSuccessfulSaves == 1, try NoteFiles.read(directory).notes[0].content == "abcone" else { fail("burst was not coalesced into one save") } }
                catch { fail("could not read burst save: \(error)") }
                app.web.evaluateJavaScript("document.querySelector('#save').textContent") { [self] value, error in
                    guard error == nil, value as? String == "" else { fail("successful save status should be hidden") }
                    sequence([{ self.key(2, "d") }, { self.key(30, "]", "]", .command) }]) { [self] in
                        do { let saved=try NoteFiles.read(directory); guard app.testSuccessfulSaves == 2, saved.notes[0].content == "abcdone", saved.selected == "second" else { fail("switch did not flush the previous note") } }
                        catch { fail("could not read switch save: \(error)") }
                        sequence([{ self.key(34, "i") }, { self.key(7, "x") }]) { [self] in
                            app.hideWindow()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in
                                do { guard !app.window.isVisible, try NoteFiles.read(directory).notes[1].content == "xtwo" else { fail("hide did not flush the current note") } }
                                catch { fail("could not read hide save: \(error)") }
                                focusNoteEditor { [self] in testAutosaveFailureAndExit(directory) }
                            }
                        }
                    }
                }
            }
        }
    }
    private func testAutosaveFailureAndExit(_ directory: URL) {
        let first = NoteFiles.noteURL(directory, "first")
        let unavailable = first.appendingPathExtension("unavailable")
        do { try FileManager.default.moveItem(at: first, to: unavailable) } catch { fail("could not simulate missing file") }
        sequence([{ self.key(0, "a") }, { self.key(16, "y") }]) { [self] in
            app.requestFlush { [self] success, _ in
                guard !success, !FileManager.default.fileExists(atPath: first.path) else { fail("missing file was recreated") }
                app.web.evaluateJavaScript("window.confirm=()=>true; document.getElementById('delete').click()") { [self] _, error in
                guard error == nil else { fail("could not request delete during failed save") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                    content { [self] text in
                    expect(text, "xytwo", "failed save prevents deletion")
                    app.web.evaluateJavaScript("document.querySelector('#save').classList.contains('error')") { [self] result, error in
                        guard error == nil, result as? Bool == true else { fail("save failure not visible") }
                        NSApp.terminate(nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
                            guard app.window.isVisible else { fail("failed quit did not keep the note visible") }
                            guard app.testSaveRetryScheduled else { fail("failed save scheduled no automatic retry") }
                            do { try FileManager.default.moveItem(at: unavailable, to: first) } catch { fail("could not restore missing file") }
                            app.requestFlush { [self] success, _ in
                                guard success else { fail("failed save did not retry") }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                                    app.web.evaluateJavaScript("document.querySelector('#save').textContent") { [self] value, error in
                                        guard error == nil, value as? String == "" else { fail("error did not clear after successful retry") }
                                        print("PASS debounce, switch, hide, missing file and failed-quit recovery")
                                        key(6, "z")
                                        NativeBatch.expectQuit(app); NSApp.terminate(nil)
                                    }
                                }
                            }
                        }
                    }
                    }
                }
                }
            }
        }
    }
    private func testRecoveryConflict() {
        let root = app.storageURL.deletingLastPathComponent()
        do {
            let backups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("inkflit-save-conflict-") }
            guard backups.count == 1, !FileManager.default.fileExists(atPath: root.appendingPathComponent(".inkflit-save.json").path) else { fail("recovery record was not quarantined exactly once") }
            let backup = backups[0]
            let attributes = try FileManager.default.attributesOfItem(atPath: backup.path)
            guard (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600 else { fail("recovery backup lost private permissions") }
            app.web.evaluateJavaScript("[JSON.parse(window.exportNotesJSON()).notes[0].content, document.getElementById('save').title, document.getElementById('save').classList.contains('error')]") { [self] value, error in
                let firstLaunch = NativeBatch.environment["INKFLIT_RECOVERY_FIRST_LAUNCH"] == "1"
                guard error == nil, let result = value as? [Any], result[0] as? String == "current external body",
                      let message = result[1] as? String, result[2] as? Bool == firstLaunch,
                      firstLaunch ? URL(fileURLWithPath: message.components(separatedBy: "\n").last ?? "").resolvingSymlinksInPath() == backup.resolvingSymlinksInPath() : message.isEmpty else { fail("recovery notes or visible backup path (expected \(backup.path), first launch \(firstLaunch)): \(String(describing: value))") }
                print("PASS native recovery opens notes, preserves private backup and reports its path only once")
                app.restoreInputSource(); return NativeBatch.finish(app)
            }
        } catch { fail("recovery readback: \(error)") }
    }
    private func testFileStorage() {
        let directory = app.storageURL.deletingLastPathComponent()
        sequence([{ self.key(0, "A", "a", .shift) }, { self.key(7, "x") }, { self.key(53, "\u{1b}") }]) { [self] in
            content { [self] text in
                expect(text, "firstx", "native per-note edit")
                guard app.testSuccessfulSaves == 0 else { fail("delete test missed the pending-save window") }
                app.web.evaluateJavaScript("window.confirm=()=>true; document.getElementById('delete').click()") { [self] _, error in
                    if let error { fail("native delete: \(error)") }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in
                        do {
                            let folder = directory.appendingPathComponent("trash").appendingPathComponent(String(NoteFiles.filename("first").dropLast(3)))
                            let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                            guard items.count == 1, let value = try? Data(contentsOf: items[0]), String(data: value, encoding: .utf8) == "firstx" else { fail("deleted note missing from trash") }
                            app.web.evaluateJavaScript("window.restoreNoteBase64('\(value.base64EncodedString())')") { [self] _, error in
                                if let error { fail("native restore: \(error)") }
                                later { [self] in content { [self] text in
                                    expect(text, "firstx", "native trash restore")
                                    do { guard try NoteFiles.read(directory).notes.last?.content == "firstx", FileManager.default.fileExists(atPath: items[0].path) else { fail("restore not saved or removed trash") } }
                                    catch { fail("restored storage: \(error)") }
                                    testStorageLocation(directory)
                                } }
                            }
                        } catch { fail("native trash: \(error)") }
                    }
                }
            }
        }
    }
    private func testStorageLocation(_ source: URL) {
        let files = FileManager.default, parent = source.deletingLastPathComponent()
        let destination = parent.appendingPathComponent("moved"), conflict = parent.appendingPathComponent("conflict")
        do {
            try files.createDirectory(at: conflict, withIntermediateDirectories: true)
            try Data("do not overwrite".utf8).write(to: NoteFiles.index(conflict))
        } catch { fail("could not create conflict fixture: \(error)") }
        app.changeStorageDirectory(conflict) { [self] error in
            guard error != nil, app.storageURL.deletingLastPathComponent() == source,
                  (try? Data(contentsOf: NoteFiles.index(conflict))) == Data("do not overwrite".utf8) else { fail("conflicting location was overwritten or selected") }
            let index = NoteFiles.index(source), missing = source.appendingPathComponent("index.temporarily-removed")
            do { try files.moveItem(at: index, to: missing) } catch { fail("could not simulate unavailable index") }
            app.changeStorageDirectory(destination) { [self] error in
                do { try files.moveItem(at: missing, to: index) } catch { fail("could not restore test index") }
                guard error != nil, app.storageURL.deletingLastPathComponent() == source,
                      !files.fileExists(atPath: NoteFiles.index(destination).path) else { fail("missing source index accepted") }
                app.changeStorageDirectory(destination) { [self] error in
                    guard error == nil, app.storageURL.deletingLastPathComponent().standardizedFileURL.path == destination.standardizedFileURL.path else { fail("could not move storage: \(String(describing: error))") }
                    do {
                        let old = try NoteFiles.read(source), new = try NoteFiles.read(destination)
                        guard old == new,
                              try files.contentsOfDirectory(atPath: destination.appendingPathComponent("backups").path).count > 0,
                              try files.contentsOfDirectory(atPath: destination.appendingPathComponent("trash").path).count > 0 else { fail("location copy lost notes, backups or trash") }
                    } catch { fail("location verification: \(error)") }
                    sequence([{ self.key(0, "A", "a", .shift) }, { self.key(7, "x") }, { self.key(53, "\u{1b}") }]) { [self] in
                        content { [self] text in
                            expect(text, "firstxx", "native edit after changing location")
                            app.requestFlush { [self] success, _ in
                            guard success else { fail("could not flush changed location") }
                            do {
                                // The restored note is the last one and still selected.
                                guard try NoteFiles.read(source).notes.last?.content == "firstx",
                                      try NoteFiles.read(destination).notes.last?.content == "firstxx" else { fail("edit went to wrong location") }
                            } catch { fail("could not read moved notes: \(error)") }
                            app.showSettings()
                            guard let settings = app.settingsController, settings.testBackupControls() else { fail("backup settings or recovery controls") }
                            print("PASS native location switch, conflict and missing source protection")
                            print("PASS native backup settings and recovery control layout")
                            print("PASS native edit, delete and restore")
                            testReloadedEditorSnapshot()
                            }
                        }
                    }
                }
            }
        }
    }
    private func testReloadedEditorSnapshot() {
        let before = NoteSnapshot(notes: [StoredNote(id: "first", content: "Old body", updated: "1")], selected: "first")
        let after = NoteSnapshot(notes: [StoredNote(id: "first", content: "Rebuilt body", updated: "2")], selected: "first")
        guard let previous = try? JSONEncoder().encode(before), let rebuilt = try? JSONEncoder().encode(after) else {
            fail("could not encode note reload fixtures")
        }
        app.web.callAsyncJavaScript("""
            const body = () => document.querySelector('.cm-content .cm-line')?.textContent;
            window.loadNotesBase64(previous);
            const oldBody = body();
            window.loadNotesBase64(rebuilt);
            return [oldBody, body()];
            """, arguments: ["previous": previous.base64EncodedString(), "rebuilt": rebuilt.base64EncodedString()], in: nil, in: .page) { [self] result in
            guard case .success(let value) = result, value as? [String] == ["Old body", "Rebuilt body"] else {
                fail("reloaded snapshot did not replace the editor content: \(result)")
            }
            print("PASS native snapshot reload replaces cached editor content")
            app.restoreInputSource(); return NativeBatch.finish(app)
        }
    }
    private func testTypographyVim(_ index: Int) {
        let lines = ["// body note", "# One", "## Two", "### Three", "#### Four", "##### Five", "###### Six"]
        if index == lines.count { print("PASS native Vim edits and undo/redo on comments and all heading levels"); app.restoreInputSource(); return NativeBatch.finish(app) }
        let original = lines.joined(separator: "\n")
        let changed = lines.enumerated().map { $0.offset == index ? $0.element + "x" : $0.element }.joined(separator: "\n")
        sequence([{ self.key(0, "A", "a", .shift) }, { self.key(7, "x") }, { self.key(53, "\u{1b}") }]) { [self] in
            content { [self] text in
                expect(text, changed, "Vim edit line \(index)")
                let selector = index == 0 ? ".cm-note-comment-body .cm-note-comment-marker" : ".cm-note-heading-\(index)"
                app.web.evaluateJavaScript("!!document.querySelector('\(selector)')") { [self] result, error in
                    guard error == nil, result as? Bool == true else { fail("typography disappeared while editing line \(index)") }
                    key(32, "u"); later { [self] in content { [self] text in
                        expect(text, original, "Vim undo line \(index)")
                        key(15, "\u{12}", "r", .control); later { [self] in content { [self] text in
                            expect(text, changed, "Vim redo line \(index)")
                            key(32, "u"); later { [self] in content { [self] text in
                                expect(text, original, "Vim restore line \(index)")
                                if index < lines.count - 1 { key(38, "j") }
                                later { [self] in testTypographyVim(index + 1) }
                            } }
                        } }
                    } }
                }
            }
        }
    }
    private func fail(_ message: String) -> Never {
        app.restoreInputSource()
        #if !INKFLIT_INTERACTIVE
        // WebKit errors and DOM input failures can include the source or page values.
        let message = NativeBatch.environment["INKFLIT_PROTECTION_TEST"] == "1" ? "note protection" : message
        #endif
        fputs("FAIL: \(message)\n", stderr)
        fflush(stderr)
        exit(1)
    }
    private func key(_ code: UInt16, _ text: String, _ unmodified: String? = nil, _ flags: NSEvent.ModifierFlags = []) {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        let input = NativeDesktop.keyInput(code, text, unmodified ?? text, flags)
        app.web.callAsyncJavaScript("return window.nativeTestKey(input)", arguments: ["input": input],
                                   in: nil, in: .page) { [self] result in
            guard case .success(let value) = result, value as? Bool == true else {
                fail("DOM input rejected for key \(code): \(result)")
            }
        }
        #else
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: unmodified ?? text, isARepeat: false, keyCode: code) else { fail("could not create keyboard event") }
            app.window.sendEvent(event)
        }
        #endif
    }
    private func later(_ block: @escaping () -> Void) { schedule(.delayedStep, after: 0.15, block) }
    private func waitForJavaScript(_ condition: String, timeout: TimeInterval = 3, _ completion: @escaping () -> Void) {
        pollJavaScript(condition, until: ProcessInfo.processInfo.systemUptime + timeout, NativeBatch.track(.javaScriptPoll, completion))
    }
    private func pollJavaScript(_ condition: String, until deadline: TimeInterval, _ completion: @escaping () -> Void) {
        app.web.evaluateJavaScript(condition) { [self] value, error in
            if value as? Bool == true { completion() }
            else if ProcessInfo.processInfo.systemUptime >= deadline { fail("timed out waiting for \(condition): \(String(describing: error))") }
            else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in pollJavaScript(condition, until: deadline, completion) }
            }
        }
    }
    private func focusNoteEditor(_ completion: @escaping () -> Void) {
        #if INKFLIT_INTERACTIVE
        app.showWindow()
        #else
        if !app.window.isVisible { app.showWindow() }
        #endif
        app.web.evaluateJavaScript("window.focusEditor(); true") { [self, completion = NativeBatch.track(.editorFocus, completion)] result, error in
            guard error == nil, result as? Bool == true else { fail("editor focus request: \(String(describing: error))") }
            waitForEditorFocus(until: ProcessInfo.processInfo.systemUptime + 2, completion)
        }
    }
    private func waitForEditorFocus(until deadline: TimeInterval, _ completion: @escaping () -> Void) {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        let focused = "document.activeElement?.matches('.cm-content') && document.activeElement.cmTile.root.view.hasFocus"
        #else
        let focused = "document.hasFocus() && document.activeElement?.matches('.cm-content')"
        #endif
        app.web.evaluateJavaScript(focused) { [self] value, error in
            if let error { fail("editor focus query: \(error)") }
            #if INKFLIT_INTERACTIVE
            let validWindow = app.window.isKeyWindow
            #else
            let validWindow = !app.window.isKeyWindow && !NSApp.isActive
            #endif
            if validWindow, value as? Bool == true {
                completion()
            } else if ProcessInfo.processInfo.systemUptime >= deadline {
                fail("note editor did not regain keyboard focus (key window: \(app.window.isKeyWindow), WebKit: \(String(describing: value)), error: \(String(describing: error)))")
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in
                    waitForEditorFocus(until: deadline, completion)
                }
            }
        }
    }
    private func sequence(_ actions: [() -> Void], _ completion: @escaping () -> Void) {
        guard let first = actions.first else { later(completion); return }
        first()
        schedule(.sequenceStep, after: 0.08) { [self] in sequence(Array(actions.dropFirst()), completion) }
    }
    private func content(_ block: @escaping (String) -> Void) {
        app.web.evaluateJavaScript("window.exportNotesJSON?.()") { [self] result, error in
            guard error == nil, let json = result as? String, let data = json.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let notes = object["notes"] as? [[String: Any]], let selected = object["selected"] as? String,
                  let note = notes.first(where: { ($0["id"] as? String) == selected }),
                  let text = note["content"] as? String else { fail("could not read isolated note") }
            block(text)
        }
    }
    private func expect(_ actual: String, _ expected: String, _ label: String) {
        if actual != expected { fail("\(label): expected \(String(reflecting: expected)), got \(String(reflecting: actual))") }
        print("PASS \(label)")
    }
    private func run() {
        app.showWindow()
        guard app.web.underPageBackgroundColor == EditorColorTheme.current.paper else { fail("editor backing color") }
        if abs(app.window.frame.width * 3 - app.window.frame.height * 2) > 2 { fail("default window is not 2:3") }
        print("PASS native default window aspect ratio")
        guard let root = app.window.contentView,
              root.hitTest(NSPoint(x: root.bounds.midX, y: root.bounds.maxY - 5)) is WindowDragView,
              root.hitTest(NSPoint(x: root.bounds.midX, y: root.bounds.maxY - 28)) is WindowDragView,
              !(root.hitTest(NSPoint(x: 30, y: root.bounds.maxY - 28)) is WindowDragView),
              !(root.hitTest(NSPoint(x: root.bounds.maxX - 30, y: root.bounds.maxY - 28)) is WindowDragView) else { fail("drag areas or toolbar hit testing incorrect") }
        print("PASS native drag and toolbar hit testing")
        app.web.evaluateJavaScript("window.focusEditor?.()") { [self] _, _ in
            later { [self] in
                sequence([{ self.key(34, "i") }, { self.key(33, "{", "[", .shift) }]) { [self] in content { [self] text in
                    expect(text, ":::inkflit code json\n{}\n:::end", "native brace pair")
                    key(36, "\r")
                    later { [self] in content { [self] text in
                        expect(text, ":::inkflit code json\n{\n\(unit)\n}\n:::end", "native indentation")
                        sequence([{ self.key(39, "\"", "'", .shift) }, { self.key(40, "k") }, { self.key(14, "e") }, { self.key(16, "y") }, { self.key(39, "\"", "'", .shift) }, { self.key(41, ":", ";", .shift) }, { self.key(49, " ") }, { self.key(18, "1") }]) { [self] in content { [self] text in
                            completedText = ":::inkflit code json\n{\n\(unit)\"key\": 1\n}\n:::end"
                            expect(text, completedText, "native quote pair and closer")
                            sequence([{ self.key(53, "\u{1b}") }, { self.key(32, "u") }]) { [self] in content { [self] undone in
                                if undone == completedText { fail("Vim undo did not change the note") }
                                print("PASS native Vim undo")
                                key(15, "\u{12}", "r", .control)
                                later { [self] in content { [self] redone in
                                    expect(redone, completedText, "native Vim redo")
                                    testPairDeletionAndTab()
                                } }
                            } }
                        } }
                    } }
                } }
            }
        }
    }
    private func testPairDeletionAndTab() {
        sequence([{ self.key(30, "]", "]", .command) }, { self.key(34, "i") }, { self.key(33, "[") }, { self.key(51, "\u{7f}") }]) { [self] in content { [self] text in
            expect(text, ":::inkflit code json\n\n:::end", "native paired backspace")
            key(48, "\t")
            later { [self] in content { [self] text in
                expect(text, ":::inkflit code json\n\(unit)\n:::end", "native Tab indentation")
                key(48, "\u{19}", "\t", .shift)
                later { [self] in content { [self] text in
                    expect(text, ":::inkflit code json\n\n:::end", "native Shift-Tab outdent")
                    sequence([{ self.key(25, "(", "9", .shift) }, { self.key(29, ")", "0", .shift) }]) { [self] in content { [self] text in
                        expect(text, ":::inkflit code json\n()\n:::end", "native bracket closer skips existing character")
                        sequence([{ self.key(53, "\u{1b}") }, { self.key(30, "]", "]", .command) }, { self.key(34, "i") }, { self.key(33, "{", "[", .shift) }]) { [self] in content { [self] text in
                            expect(text, "{", "ordinary text does not auto-pair")
                            sequence([{ self.key(53, "\u{1b}") }, { self.key(33, "[", "[", .command) }, { self.key(33, "[", "[", .command) }]) { [self] in
                                testCursorAppearance()
                            }
                        } }
                    } }
                } }
            } }
        } }
    }
    private func testCursorAppearance() {
        app.showWindow()
        later { [self] in
            let script = """
            (() => {
              const root = getComputedStyle(document.documentElement), probe = document.createElement('span');
              probe.style.color = root.getPropertyValue('--ui-cursor'); document.body.append(probe);
              const expected = getComputedStyle(probe).color;
              probe.style.color = root.getPropertyValue('--ui-paper'); const text = getComputedStyle(probe).color; probe.remove();
              const cursor = document.querySelector('.cm-fat-cursor');
              return cursor ? [expected,text,getComputedStyle(cursor).backgroundColor,getComputedStyle(cursor).color] : null;
            })()
            """
            app.web.evaluateJavaScript(script) { [self] value, error in
                guard error == nil, let colors = value as? [String], colors.count == 4 else { fail("Vim block cursor was not rendered") }
                expect(colors[2], colors[0], "Vim block cursor theme color")
                expect(colors[3], colors[1], "Vim block cursor text contrast")
                key(34, "i")
                later { [self] in
                    app.web.evaluateJavaScript("(() => { const cursor=document.querySelector('.cm-cursorLayer:not(.cm-vimCursorLayer) .cm-cursor-primary'); return cursor ? getComputedStyle(cursor).borderLeftColor : null; })()") { [self] value, error in
                        guard error == nil, let color = value as? String else { fail("insert cursor was not rendered") }
                        expect(color, colors[0], "insert cursor theme color")
                        key(53, "\u{1b}")
                        testSearchAppearance()
                    }
                }
            }
        }
    }
    private func testSearchAppearance() {
        sequence([{ self.key(44, "/") }, { self.key(40, "k") }]) { [self] in
            let script = """
            (() => {
              const root=getComputedStyle(document.documentElement), panel=document.querySelector('.cm-panels-bottom'), input=document.querySelector('.cm-vim-panel input'), hint=document.querySelector('.cm-vim-panel span[style*="color"]'), match=document.querySelector('.cm-searchMatch');
              if(!panel || !input || !hint || !match)return null;
              const probe=document.createElement('span'); document.body.append(probe);
              const color = value => { probe.style.color=value; return getComputedStyle(probe).color; };
              const expected=[color(root.getPropertyValue('--ui-ink')), color(root.getPropertyValue('--ui-cursor')), color(root.getPropertyValue('--ui-muted')), color(root.getPropertyValue('--ui-selection'))];
              probe.style.backgroundColor=`rgba(${root.getPropertyValue('--ui-bar-rgb')}, 1)`; const expectedBg=getComputedStyle(probe).backgroundColor;
              probe.remove();
              const bg=getComputedStyle(panel).backgroundColor;
              return [getComputedStyle(input).color,getComputedStyle(input).caretColor,getComputedStyle(hint).color,getComputedStyle(match).backgroundColor,...expected,bg,input.value,expectedBg];
            })()
            """
            app.web.evaluateJavaScript(script) { [self] value, error in
                guard error == nil, let colors = value as? [String], colors.count == 11 else { fail("Vim search panel or match was not rendered") }
                expect(colors[0], colors[4], "search input text color")
                expect(colors[1], colors[5], "search input caret color")
                expect(colors[2], colors[6], "search hint color")
                expect(colors[3], colors[7], "search match color")
                expect(colors[8], colors[10], "search panel background color")
                expect(colors[9], "k", "search input remains editable")
                key(53, "\u{1b}"); later { [self] in app.showSettings(); testLanguages(0) }
            }
        }
    }
    private func testLanguages(_ index: Int) {
        let cases = [("en", "New note"), ("zh-Hans", "新建笔记"), ("zh-Hant", "新增筆記"), ("ja", "新規ノート")]
        if index == cases.count {
            content { [self] text in
                expect(text, completedText, "language changes preserve note content")
                // The language tests reopen Settings. Finish that fixture
                // before sending keys to the note's WKWebView.
                app.settingsController?.window?.close()
                focusNoteEditor { [self] in
                    testDeleteBeforeBlock()
                }
            }
            return
        }
        let (language, label) = cases[index]
        guard let settings = app.settingsController, settings.testSelectLanguage(language) else { fail("could not select language \(language)") }
        later { [self] in
            app.web.evaluateJavaScript("[document.documentElement.lang, document.getElementById('new').getAttribute('aria-label')]") { [self] value, error in
                guard error == nil, let values = value as? [String], values.count == 2 else { fail("could not read language") }
                expect(values[0], language, "native language preference")
                expect(values[1], label, "native translated editor")
                guard Localization.preference == language, self.app.settingsController != nil else { fail("language did not persist or settings did not reopen") }
                testLanguages(index + 1)
            }
        }
    }
    private func testDeleteBeforeBlock() {
        sequence([{ self.key(30, "]", "]", .command) }, { self.key(30, "]", "]", .command) }, { self.key(30, "]", "]", .command) }]) { [self] in
            content { [self] text in
                let original = "// comment\n\n:::inkflit code json\n{}\n:::end"
                expect(text, original, "native block spacing fixture")
                sequence([{ self.key(5, "g") }, { self.key(5, "g") }, { self.key(2, "d") }, { self.key(2, "d") }]) { [self] in content { [self] text in
                    expect(text, "\n:::inkflit code json\n{}\n:::end", "Vim delete preceding text line")
                    sequence([{ self.key(2, "d") }, { self.key(2, "d") }]) { [self] in content { [self] text in
                        expect(text, ":::inkflit code json\n{}\n:::end", "Vim delete blank line before block")
                        sequence([{ self.key(32, "u") }, { self.key(32, "u") }]) { [self] in content { [self] text in
                            expect(text, original, "Vim undo deleted lines before block")
                            testOpenAroundBlock()
                        } }
                    } }
                } }
            }
        }
    }
    private func testOpenAroundBlock() {
        let original = ":::inkflit code json\n{}\n:::end"
        sequence([{ self.key(30, "]", "]", .command) }, { self.key(31, "O", "o", [.command,.shift]) }, { self.key(0, "a") }]) { [self] in content { [self] text in
            expect(text, "a\n" + original, "Cmd Shift O opens editable text above first block")
            sequence([{ self.key(53, "\u{1b}") }, { self.key(32, "u") }]) { [self] in content { [self] text in
                expect(text, original, "undo opened line above block")
                key(15, "\u{12}", "r", .control)
                later { [self] in content { [self] text in
                expect(text, "a\n" + original, "redo opened line above block")
                sequence([{ self.key(32, "u") }, { self.key(5, "g") }, { self.key(5, "g") }, { self.key(31, "o", "o", .command) }, { self.key(11, "b") }]) { [self] in content { [self] text in
                    expect(text, original + "\nb", "Cmd O opens editable text below last block")
                    sequence([{ self.key(53, "\u{1b}") }, { self.key(32, "u") }]) { [self] in content { [self] text in
                        expect(text, original, "undo opened line below block")
                        key(15, "\u{12}", "r", .control)
                        later { [self] in content { [self] text in
                        expect(text, original + "\nb", "redo opened line below block")
                        sequence([{ self.key(32, "u") }, { self.key(5, "g") }, { self.key(5, "g") }, { self.key(34, "i") }, { self.key(31, "O", "o", [.command,.shift]) }, { self.key(8, "c") }]) { [self] in content { [self] text in
                            expect(text, "c\n" + original, "Cmd Shift O works from insert mode")
                            sequence([{ self.key(53, "\u{1b}") }, { self.key(32, "u") }, { self.key(5, "g") }, { self.key(5, "g") }, { self.key(34, "i") }, { self.key(31, "o", "o", .command) }, { self.key(2, "d") }]) { [self] in content { [self] text in
                                expect(text, original + "\nd", "Cmd O works from insert mode")
                                testListIndentation()
                            } }
                        } }
                        } }
                    } }
                } }
                } }
            } }
        } }
    }
    private func testListIndentation(alreadySelected: Bool = false) {
        let original = ":::inkflit list\nroot\n  parent\napple\n[x] done\n- [ ] task\n:::end"
        let indented = ":::inkflit list\nroot\n  parent\n  apple\n[x] done\n- [ ] task\n:::end"
        let start: [() -> Void] = alreadySelected ? [{ self.key(48, "\t") }] : [{ self.key(53, "\u{1b}") }, { self.key(30, "]", "]", .command) }, { self.key(48, "\t") }]
        sequence(start) { [self] in content { [self] text in
            expect(text, original, "root item cannot indent")
            sequence([{ self.key(38, "j") }, { self.key(38, "j") }, { self.key(48, "\t") }]) { [self] in content { [self] text in
                expect(text, indented, "normal mode Tab indents checklist item")
                sequence([{ self.key(32, "u") }]) { [self] in content { [self] text in
                    expect(text, original, "undo checklist indentation")
                    sequence([{ self.key(15, "\u{12}", "r", .control) }]) { [self] in content { [self] text in
                        expect(text, indented, "redo checklist indentation")
                        sequence([{ self.key(48, "\u{19}", "\t", .shift) }]) { [self] in content { [self] text in
                            expect(text, original, "normal mode Shift Tab outdents checklist item")
                            sequence([{ self.key(34, "i") }, { self.key(48, "\t") }, { self.key(48, "\t") }, { self.key(48, "\t") }]) { [self] in content { [self] text in
                                expect(text, ":::inkflit list\nroot\n  parent\n    apple\n[x] done\n- [ ] task\n:::end", "nested indentation stops one level below previous item")
                                app.web.evaluateJavaScript("[...document.querySelectorAll('.task-checkbox')].map(item => item.getBoundingClientRect().left)") { [self] value, error in
                                    guard error == nil, let positions = value as? [Double], positions.count == 5, positions[2] > positions[1] + 5 else { fail("nested checklist checkbox was not rendered at its indentation") }
                                    print("PASS nested checklist checkbox indentation")
                                    sequence([{ self.key(48, "\u{19}", "\t", .shift) }]) { [self] in content { [self] text in
                                        expect(text, indented, "insert mode Shift Tab outdents checklist item")
                                        print("PASS native configuration \(app.codeIndentation())")
                                        testChecklistToggleShortcut()
                                    } }
                                }
                            } }
                        } }
                    } }
                } }
            } }
        } }
    }
    private func testChecklistToggleShortcut() {
        let original = ":::inkflit list\nalpha beta\n:::end\n\n- [ ] ordinary task\n  continued body"
        let listChecked = original.replacingOccurrences(of: "alpha beta", with: "[x] alpha beta")
        let bothChecked = listChecked.replacingOccurrences(of: "- [ ] ordinary task", with: "- [x] ordinary task")
        let script = """
        const result = await window.inkflitNotesOperation({ action: 'create', content: original });
        return window.inkflitSelectNote(result.note.id);
        """
        app.web.callAsyncJavaScript(script, arguments: ["original": original], in: nil, in: .page) { [self] result in
            guard case .success(let value) = result, value as? Bool == true else { fail("select checklist shortcut fixture: \(result)") }
            focusNoteEditor { [self] in
                sequence([{ self.key(37, "l") }, { self.key(36, "\r", "\r", .command) }]) { [self] in content { [self] text in
                    expect(text, listChecked, "Command Return in the middle of a list block item")
                    sequence([
                        { self.key(5, "G", "g", .shift) }, { self.key(37, "l") }, { self.key(34, "i") },
                        { self.key(36, "\r", "\r", .command) },
                    ]) { [self] in content { [self] text in
                        expect(text, bothChecked, "Command Return on a Markdown task continuation in insert mode")
                        sequence([{ self.key(36, "\r", "\r", .command) }]) { [self] in content { [self] text in
                            expect(text, listChecked, "Command Return toggles the Markdown task back")
                            testCompletedChecklistText()
                        } }
                    } }
                } }
            }
        }
    }
    private func testCompletedChecklistText() {
        let script = """
        const marks = () => [...document.querySelectorAll('#editor .cm-completed-task-text')];
        const checkText = expected => {
          const parts = marks();
          if (parts.map(part => part.textContent).join('') !== expected) throw Error('wrong text marked as complete');
          for (const part of parts) {
            const style = getComputedStyle(part);
            if (style.textDecorationLine !== 'line-through' || +style.opacity !== 1
                || part.querySelector('.task-checkbox')) throw Error('completed task appearance');
          }
        };
        checkText('alpha beta');
        document.querySelector('#editor .task-checkbox[aria-checked="true"]').click();
        checkText('');
        const note = await window.inkflitNotesOperation({action:'create', content:fixture});
        window.inkflitSelectNote(note.note.id);
        checkText('parent');
        return true;
        """
        let fixture = "list: Today\n[X] parent\n  child\n:::inkflit code js\n[x] literal\n:::end"
        app.web.callAsyncJavaScript(script, arguments: ["fixture": fixture], in: nil, in: .page) { [self] result in
            if case .failure(let error) = result { fail("completed checklist text: \(error)") }
            print("PASS completed checklist text, click to reopen, nested and literal items")
            app.restoreInputSource(); return NativeBatch.finish(app)
        }
    }
    static func startChecklistPrefix(_ app: AppDelegate) {
        running = NativeCodeEditingTest(app)
        running?.focusNoteEditor { running?.testChecklistPrefix() }
    }
    private func testChecklistPrefix() {
        let original = "list: Today\n\n[ ] First item\n  Child item\nLast item"
        let spaces = Array(repeating: { self.key(49, " ") }, count: 10)
        sequence([
            { self.key(19, "2") }, { self.key(38, "j") }, { self.key(29, "0") }, { self.key(4, "h") },
            { self.key(34, "i") }, { self.key(51, "\u{7f}") }
        ] + spaces + [{ self.key(7, "x") }, { self.key(53, "\u{1b}") }]) { [self] in content { [self] text in
            expect(text, original.replacingOccurrences(of: "First item", with: "xFirst item"), "Vim 0, h, Backspace and Space preserve the root checkbox")
            sequence([
                { self.key(7, "X", "x", .shift) }, { self.key(7, "x") }, { self.key(38, "j") }, { self.key(29, "0") },
                { self.key(4, "h") }, { self.key(4, "h") }, { self.key(34, "i") }, { self.key(51, "\u{7f}") }
            ] + spaces + [{ self.key(16, "y") }, { self.key(49, " ") }]) { [self] in content { [self] text in
                expect(text, original.replacingOccurrences(of: "Child item", with: "y Child item"), "Space cannot deepen a checklist child and still works inside its text")
                testDeleteChecklistDash()
            } }
        } }
    }
    private func testDeleteChecklistDash() {
        let original = "list: Today\n\n- hello\n  - child\n- last"
        let rootFixed = "list: Today\n\nhello\n  - child\n- last"
        let bothFixed = "list: Today\n\nhello\n  child\n- last"
        let script = """
        const result = await window.inkflitNotesOperation({ action: 'create', content: original });
        return window.inkflitSelectNote(result.note.id);
        """
        app.web.callAsyncJavaScript(script, arguments: ["original": original], in: nil, in: .page) { [self] result in
            guard case .success(let value) = result, value as? Bool == true else { fail("select checklist deletion fixture: \(result)") }
            focusNoteEditor { [self] in
                sequence([{ self.key(19, "2") }, { self.key(38, "j") }, { self.key(29, "0") }, { self.key(7, "x") }]) { [self] in content { [self] text in
                    expect(text, rootFixed, "Vim x on a leading dash keeps the item at the root")
                    sequence([{ self.key(38, "j") }, { self.key(29, "0") }, { self.key(7, "x") }]) { [self] in content { [self] text in
                        expect(text, bothFixed, "Vim x on a child dash preserves indentation")
                        sequence([{ self.key(32, "u") }]) { [self] in content { [self] text in
                            expect(text, rootFixed, "Vim undo restores the dash and original spacing together")
                            testVimAutoIndentChecklist()
                        } }
                    } }
                } }
            }
        }
    }
    private func createVimIndentNote(_ content: String, _ completion: @escaping () -> Void) {
        let script = """
        const result = await window.inkflitNotesOperation({ action: 'create', content });
        return window.inkflitSelectNote(result.note.id);
        """
        app.web.callAsyncJavaScript(script, arguments: ["content": content], in: nil, in: .page) { [self] result in
            guard case .success(let value) = result, value as? Bool == true else { fail("select Vim auto-indent fixture: \(result)") }
            focusNoteEditor(completion)
        }
    }
    private func testVimAutoIndentChecklist() {
        let original = "list: Today\n\nroot\n      parent\n        child\n    sibling\n# Another list\n    unchanged"
        let expected = "list: Today\n\nroot\n  parent\n    child\n  sibling\n# Another list\n    unchanged"
        createVimIndentNote(original) { [self] in
            sequence([{ self.key(20, "3") }, { self.key(38, "j") }, { self.key(24, "=") }, { self.key(24, "=") }]) { [self] in content { [self] text in
                expect(text, expected, "Vim == repairs the current checklist section and preserves its tree")
                sequence([{ self.key(32, "u") }]) { [self] in content { [self] text in
                    expect(text, original, "Vim undo restores checklist auto-indent in one step")
                    testVimAutoIndentCode()
                } }
            } }
        }
    }
    private func testVimAutoIndentCode() {
        let original = "code js\nif (ok) {\nif (ready) {\nwork();\n}\n}"
        let expected = "code js\nif (ok) {\n    if (ready) {\n        work();\n    }\n}"
        app.updateCodeIndentation("spaces4")
        createVimIndentNote(original) { [self] in
            sequence([{ self.key(38, "j") }, { self.key(21, "4") }, { self.key(24, "=") }, { self.key(24, "=") }]) { [self] in
                let ready = "JSON.parse(window.exportNotesJSON()).notes.some(note => note.content.includes('        work();'))"
                waitForJavaScript(ready) { [self] in
                    content { [self] text in
                        expect(text, expected, "Vim 4== uses JavaScript syntax and the four-space preference")
                        sequence([{ self.key(32, "u") }]) { [self] in content { [self] text in
                            expect(text, original, "Vim undo restores code auto-indent in one step")
                            testVimChecklistShift()
                        } }
                    }
                }
            }
        }
    }
    private func shiftVimChecklist(right: Bool, includingNextLine: Bool = false, _ completion: @escaping () -> Void) {
        let shift = { self.key(right ? 47 : 43, right ? ">" : "<", right ? "." : ",", .shift) }
        var keys: [() -> Void] = []
        if includingNextLine { keys.append { self.key(19, "2") } }
        sequence(keys + [shift, shift], completion)
    }
    private func testVimChecklistShift() {
        let original = "list: Today\nhello\n  asdf\n    asdfasdfasdf"
        let outdented = "list: Today\nhello\nasdf\n  asdfasdfasdf"
        createVimIndentNote(original) { [self] in
            sequence([{ self.key(19, "2") }, { self.key(38, "j") }]) { [self] in
                shiftVimChecklist(right: true) { [self] in content { [self] text in
                    expect(text, original, "Vim >> blocks a parent at the limit and preserves its child")
                    shiftVimChecklist(right: false) { [self] in content { [self] text in
                        expect(text, outdented, "Vim << outdents the whole checklist subtree")
                        shiftVimChecklist(right: true) { [self] in content { [self] text in
                            expect(text, original, "Vim >> shifts the parent and child together")
                            shiftVimChecklist(right: false, includingNextLine: true) { [self] in content { [self] text in
                                expect(text, outdented, "Vim 2<< shifts each selected descendant once")
                                sequence([{ self.key(32, "u") }]) { [self] in content { [self] text in
                                    expect(text, original, "Vim u restores the shifted subtree in one step")
                                    app.restoreInputSource(); return NativeBatch.finish(app)
                                } }
                            } }
                        } }
                    } }
                } }
            }
        }
    }

    // Resolve the reference colors from the UI palette, independent of the
    // notice CSS. Keep the original assertion sites in the isolation ledger.
    private static let noticeAppearance = """
        (card, toast) => {
          const reference = document.createElement('span');
          reference.style.position = 'absolute';
          reference.style.backgroundColor = card === toast
            ? 'color-mix(in srgb, var(--ui-accent) 8%, var(--ui-paper))'
            : 'color-mix(in srgb, var(--ui-bar) 65%, var(--ui-paper))';
          reference.style.color = card === toast
            ? 'color-mix(in srgb, var(--ui-accent) 30%, var(--ui-border))'
            : card.classList.contains('is-next')
              ? 'color-mix(in srgb, var(--ui-accent) 34%, var(--ui-border))'
              : 'var(--ui-border)';
          document.body.append(reference);
          const { backgroundColor, color } = getComputedStyle(reference);
          reference.remove();
          const style = getComputedStyle(card);
          const borderMatches = ['Top', 'Bottom', 'Left', 'Right'].every(side => {
            const edge = 'border' + side;
            return style[edge+'Width'] === '1px' && style[edge+'Style'] === 'solid' && style[edge+'Color'] === color;
          });
          return { backgroundColor, borderMatches };
        }
        """
    private func schedule(_ role: SceneLifetimes.Role, after delay: TimeInterval, _ block: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: NativeBatch.track(role, block))
    }

    private var app: AppDelegate {
        guard let owner else { NativeDesktop.fail("editor callback after retirement") }
        return owner
    }

    #if !INKFLIT_INTERACTIVE
    static func reset(_ lifetimes: SceneLifetimes) {
        // A pending WebKit completion may still retain the driver after
        // clearing the static slot. Detach its owner and wait for both.
        lifetimes.watch(.editingDriver, running)
        running?.owner = nil
        running = nil
    }
    #endif
}

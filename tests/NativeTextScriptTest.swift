import AppKit
import UserNotifications
import WebKit

/// Real WKWebView + runner + note store. Only the system notification endpoint
/// and general pasteboard are replaced. Never post system-wide keyboard events.
@MainActor
final class NativeTextScriptTest {
    let app: AppDelegate
    let root: URL
    let board = NSPasteboard.withUniqueName()
    var stage = "start"
    init(_ app: AppDelegate) {
        self.app = app
        root = app.storageURL.deletingLastPathComponent()
    }

    static func start(_ app: AppDelegate) {
        let test = NativeTextScriptTest(app)
        Task {
            app.testCodePasteboard = test.board
            do {
                try await test.run()
                print("PASS native text scripts")
                test.board.releaseGlobally()
                app.restoreInputSource()
                NativeBatch.expectQuit(app); NSApp.terminate(nil)
            } catch {
                let state = try? await app.web.evaluateJavaScript(#"""
                    [fixture.view.state.selection.ranges.length, fixture.doc === '😀ABC',
                     !!document.querySelector('.script-copy'), fixture.toast.includes('changed'),
                     fixture.toast.includes('failed'), fixture.toast.includes('finished')]
                    """#)
                fputs("Ranges, whole, copy, conflict, failure, finished flags: \(String(describing: state))\n", stderr)
                fputs("FAIL text scripts at \(test.stage)\n", stderr)
                test.board.releaseGlobally()
                app.restoreInputSource()
                exit(1)
            }
        }
    }

    struct Failure: Error {}
    func check(_ value: Bool) throws { if !value { throw Failure() } }
    func pause(_ ms: UInt64 = 60) async throws { try await Task.sleep(nanoseconds: ms * 1_000_000) }
    func js(_ code: String) async throws { _ = try await app.web.evaluateJavaScript("(()=>{ \(code) })()") }
    func expect(_ name: String, _ condition: String) async throws {
        stage = name
        for _ in 0..<70 {
            if try await app.web.evaluateJavaScript("!!(\(condition))") as? Bool == true { return }
            try await pause()
        }
        throw Failure()
    }
    func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [.command, .shift]) async throws {
        #if !INKFLIT_INTERACTIVE
        let input = NativeDesktop.keyInput(code, text, text.lowercased(), flags)
        let delivered = try await app.web.callAsyncJavaScript("return window.nativeTestKey(input)",
                                                             arguments: ["input": input], contentWorld: .page)
        try check(delivered as? Bool == true)
        #else
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window.windowNumber,
                                        context: nil, characters: text, charactersIgnoringModifiers: text.lowercased(),
                                        isARepeat: false, keyCode: code)!
            app.window.sendEvent(event)
        }
        #endif
        try await pause()
    }
    func findScript(_ label: String, source: String = "User") async throws {
        try await key(11, "B")
        // The list mounts only a window of rows in large catalogs.
        try await js("fixture.filter('\(label)', '#script-input')")
        try await expect("listing \(label)", "fixture.row('\(label)')")
        try await expect("source \(label)", "fixture.row('\(label)').nextElementSibling.textContent === '\(source)'")
    }
    func runScript(_ label: String) async throws {
        try await findScript(label)
        try await js("fixture.row('\(label)').click()")
        try await pause()
    }
    func shot(_ name: String) async throws {
        #if INKFLIT_INTERACTIVE
        guard let path = NativeBatch.environment["INKFLIT_SCRIPT_SHOTS"] else { return }
        try await pause(150)
        let image = try await app.web.takeSnapshot(configuration: nil)
        guard let data = image.tiffRepresentation, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { throw Failure() }
        try png.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        #endif
    }
    func disk(_ id: String) throws -> String {
        try String(contentsOf: NoteFiles.noteURL(root, id), encoding: .utf8)
    }
    func multipleSelections() async throws {
        stage = "multi-caret gestures"
        // Dispatch pointer events only inside the test page. Do not move the
        // system pointer or let the OS handle a clipboard shortcut.
        try await js(#"""
            fixture.set('abc\ndef')
            fixture.view.focus()
            fixture.mouse = function(type, pos, modifiers) {
              const r = this.view.coordsAtPos(pos)
              this.view.contentDOM.dispatchEvent(new MouseEvent(type, {
                view:window, bubbles:true, cancelable:true, detail:1, button:0, buttons:type==='mouseup'?0:1,
                clientX:r.left, clientY:(r.top+r.bottom)/2, ...modifiers
              }))
            }
            fixture.mouse('mousedown',5,{metaKey:true})
            fixture.mouse('mouseup',5,{metaKey:true})
            """#)
        try await expect("Command-click", "fixture.view.state.selection.ranges.map(r=>r.head).join()==='0,5'")
        try await js(#"""
            fixture.mouse('mousedown',0,{altKey:true})
            fixture.mouse('mousemove',6,{altKey:true})
            fixture.mouse('mouseup',6,{altKey:true})
            """#)
        try await expect("Option-drag", "fixture.view.state.selection.ranges.map(r=>fixture.doc.slice(r.from,r.to)).join()==='ab,de'")
        try await shot("multiple")
        try await key(11, "b", .command)
        try await expect("multiple bold", #"fixture.doc==='**ab**c\n**de**f'"#)
        try await key(6, "z", .command)
        try await expect("multiple bold undo", #"fixture.doc==='abc\ndef'"#)
        try await js(#"""
            fixture.set(':::inkflit code js\nabc\ndef\n:::end')
            const s = fixture.view.state.selection.constructor
            fixture.view.dispatch({selection:s.create([s.range(19,21),s.cursor(24)],1)})
            const copy = new KeyboardEvent('keydown',{bubbles:true,cancelable:true,key:'c',code:'KeyC',metaKey:true})
            fixture.view.contentDOM.dispatchEvent(copy)
            if (copy.defaultPrevented) throw Error('mixed copy intercepted')
            const event = new Event('copy',{bubbles:true,cancelable:true})
            Object.defineProperty(event,'clipboardData',{value:new DataTransfer()})
            fixture.view.contentDOM.dispatchEvent(event)
            if (event.clipboardData.getData('text/plain') !== 'ab') throw Error('incorrect clipboard selection')
            """#)
        try await key(2, "D")
        try await expect("multi delete block refused", #"fixture.doc===':::inkflit code js\nabc\ndef\n:::end' && fixture.view.state.selection.mainIndex===1"#)
        try check(board.string(forType: .string) == nil)
        try await key(48, "\t", [])
        try await expect("code Tab", #"fixture.doc.includes('\n  abc\n  def\n')"#)
        try await key(6, "z", .command)
        try await key(44, "/", .command)
        try await expect("code comment", #"fixture.doc.includes('\n// abc\n// def\n')"#)
        try await js(#"fixture.set('list\nroot\none\ntwo'); fixture.select([11],[15])"#)
        try await key(36, "\r", .command)
        try await expect("multiple tasks", #"fixture.doc==='list\nroot\n[x] one\n[x] two'"#)
        try await key(48, "\t", [])
        try await expect("list Tab", #"fixture.doc==='list\nroot\n  [x] one\n  [x] two'"#)
        try await js(#"fixture.set('@dat\n@dat'); fixture.select([4],[9])"#)
        try await key(14, "e", [])
        try await expect("multi typing", #"fixture.doc==='@date\n@date' && !document.querySelector('.cm-tooltip-autocomplete')"#)
        try await key(36, "\r", [])
        try await expect("multi snippet refused", #"fixture.doc==='@date\n\n@date\n'"#)
        try await js(#"fixture.set('abc\ndef'); fixture.select([1],[5]); window.setVimEnabled(true)"#)
        try await expect("toggle Vim keeps both", "fixture.view.state.selection.ranges.length===2")
        try await key(34, "i", [])
        try await key(7, "x", [])
        try await expect("Vim Insert", #"fixture.doc==='axbc\ndxef' && fixture.view.state.selection.ranges.length===2"#)
        try await key(53, "\u{1b}", [])
        try await key(32, "u", [])
        try await expect("Vim Insert undo", #"fixture.doc==='abc\ndef'"#)
        try await js(#"""
            const s = fixture.view.state.selection.constructor
            fixture.view.dispatch({selection:s.create([s.cursor(1),s.cursor(5)],1)})
            """#)
        try await key(7, "x", [])
        try await expect("Vim Normal primary", #"fixture.doc==='abc\ndf' && fixture.view.state.selection.ranges.length===1"#)
        try await js("fixture.select([1],[5]); window.setVimEnabled(false)")
        try await expect("disable Vim keeps both", "fixture.view.state.selection.ranges.length===2")
        try await js("fixture.set('😀abc')")
        print("PASS WKWebView Command-click, Option-drag, bold, mixed copy, block refusal, indent, tasks, comments, snippets and Vim modes")
    }
    func run() async throws {
        stage = "native range and marker validation"
        func transform(_ source: String, _ ranges: [(Int, Int)], _ results: [String]) throws -> String? {
            let request = ScriptRequest(notesDirectory: root, script: .user("fixture.js"), fullText: TextScriptEdit.normalize(source),
                                        ranges: ranges.map { ScriptRange(from: $0.0, to: $0.1) })
            try request.validate()
            return TextScriptEdit(request: request, result: ScriptResult(results: results, infos: [], errors: []), source: source)?.content
        }
        try check(try transform("a::Xnd\nabc", [(0, 1), (3, 4)], [":", "e"]) == nil)
        try check(try transform("a\n:::end", [(1, 3)], [":"]) == nil)
        try check(try transform("abc", [(0, 0)], [NoteCipher.prefix + "x"]) == nil)
        try check(try transform("😀a\r\nb\nc", [(5, 5), (2, 3)], ["!", "A"]) == "😀A\r\nb!\nc")
        try check(try transform("a\n:::inkflit sum\n2\n:::end", [(0, 0)], ["A\n:::inkflit sum\n3\n:::end"]) != nil)
        app.showWindow()
        try await expect("editor", "document.querySelector('.cm-content')?.cmTile?.root.view")
        try await js(#"""
            window.fixture = {
              get view() { return document.querySelector('.cm-content').cmTile.root.view },
              get doc() { return this.view.state.doc.toString() },
              get toast() { return document.querySelector('#command-toast').textContent },
              get selected() { return JSON.parse(window.exportNotesJSON()).selected },
              row(label) { return [...document.querySelectorAll('#script-results .palette-row-title')].find(x=>x.textContent===label) },
              set(text) { this.view.dispatch({changes:{from:0,to:this.doc.length,insert:text},selection:{anchor:0},filter:false}) },
              select(...ranges) {
                const s = this.view.state.selection.constructor;
                this.view.dispatch({selection:s.create(ranges.map(([a,b=a])=>s.range(a,b)))})
              },
              filter(q, selector = '#command-input') {
                const input = document.querySelector(selector);
                input.value=q; input.dispatchEvent(new Event('input'));
              }
            };
            window.setVimEnabled(false);
            """#)
        try await key(15, "R")
        try await expect("no recent", "fixture.toast.includes('first')")
        let userOnly = root.appendingPathComponent(ScriptManager.userOnlyFixture)
        try FileManager.default.createDirectory(at: userOnly, withIntermediateDirectories: false)
        try await key(11, "B")
        try await expect("empty catalog", "document.querySelector('#script-results').textContent.includes('No scripts')")
        try await js("document.querySelector('#command-toast').replaceChildren()")
        try await shot("empty")
        try await key(53, "\u{1b}", [])
        try FileManager.default.removeItem(at: userOnly)
        try await findScript("Uppercase", source: "Built-in")
        try await shot("builtins")
        try await key(53, "\u{1b}", [])
        let folder = root.appendingPathComponent("scripts")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let slow = "const t=Date.now(); while(Date.now()-t<550){};"
        for (name, body) in [
            ("Uppercase", "s.text = s.text.toUpperCase() || 'X'"),
            ("Insert", "s.insert('!')"),
            ("Append", slow + "s.text += '!'; s.postInfo('PRIVATE ' + s.text)"),
            ("Marker", slow + "s.text=s.text.replace('sum','avg')"),
            ("Inspect", "s.postError('<svg onload=bad()>'.repeat(30))"),
            ("Exception", "throw Error('PRIVATE <script>bad</script>')"),
            ("Timeout", "while(true){}")
        ] {
            let code = "/** {\"name\":\"\(name)\", \"description\":\"Local test fixture\"} **/\nfunction main(s){ \(body) }"
            try code.write(to: folder.appendingPathComponent(name + ".js"), atomically: true, encoding: .utf8)
        }
        try await key(35, "P")
        stage = "bridge rejects paths, code, wrong targets, empty ranges and unknown IDs"
        let invalid = try await app.web.callAsyncJavaScript(#"""
            const bridge = window.webkit.messageHandlers.inkflitTextScripts
            const rows = await bridge.postMessage({action:'list'})
            const request = {action:'runTextScript', noteId:'a', scriptId:rows[0].id, ranges:[{from:0,to:0}], fullText:fixture.doc, revision:0}
            const denied = await Promise.all([{path:'../x.js'}, {source:'arbitrary'}, {target:'b'}, {ranges:[]}, {noteId:'b'}, {scriptId:'../x.js'}]
              .map(extra=>bridge.postMessage({...request,...extra})))
            const upper = rows.filter(row => row.label === 'Uppercase')
            return upper.length === 1 && upper[0].source === 'user'
              && !JSON.stringify(rows).includes('function main') && denied.every(status=>status!=='ok')
            """#, contentWorld: .page)
        try check(invalid as? Bool == true)
        try await js("fixture.filter('Text Tools')")
        try await expect("command group", "document.querySelectorAll('#command-results .command-row kbd').length===2")
        try await shot("commands")
        try await key(53, "\u{1b}", [])
        try await multipleSelections()

        for vim in [false, true] {
            try await js("window.setVimEnabled(\(vim)); fixture.select([2,3],[4,5])")
            try await expect("selections \(vim)", "fixture.view.state.selection.ranges.length===2")
            try await runScript("Uppercase")
            try await expect("multi \(vim)", "fixture.doc==='😀AbC'")
            try check(try disk("a") == "😀AbC")
            if vim { try await key(32, "u", []) } else { try await key(6, "z", .command) }
            try await expect("undo \(vim)", "fixture.doc==='😀abc'")
            try await js("fixture.select([2],[4])")
            try await runScript("Insert")
            try await expect("caret \(vim)", "fixture.doc==='😀!abc'")
            try await js("fixture.select([2])")
            try await key(15, "R")
            try await expect("repeat \(vim)", "fixture.doc==='😀!!abc'")
            try await js("fixture.set('😀abc')")
        }
        print("PASS native script shortcuts, multiple cursors, ⌘Z and Vim u")
        try await js("window.setVimEnabled(false); fixture.select([2,3],[4])")
        try await runScript("Uppercase")
        try await expect("mixed", "fixture.doc==='😀AbXc'")
        try await key(11, "B")
        try await expect("recent first", "document.querySelector('#script-results .palette-row-title')?.textContent==='Uppercase'")
        try await expect("recent user script", "document.querySelector('#script-input').value === '' && fixture.row('Uppercase').nextElementSibling.textContent === 'User'")
        try await js("document.querySelector('#command-toast').replaceChildren()")
        try await shot("scripts")
        try await key(53, "\u{1b}", [])
        for repeatKey in [false, true] {
            try await js("fixture.set('abcd'); fixture.select([1,2])")
            try await findScript("Uppercase")
            try await expect("open before change", "fixture.row('Uppercase')")
            try await js(#"""
                const stamp = JSON.parse(exportNotesJSON()).notes[0].updated
                const original = Date.prototype.toISOString
                try {
                  Date.prototype.toISOString = () => stamp
                  fixture.set('wxyz')
                } finally { Date.prototype.toISOString = original }
                if (JSON.parse(exportNotesJSON()).notes[0].updated !== stamp) throw Error('clock fixture')
                document.querySelector('#command-toast').replaceChildren()
                """#)
            if repeatKey { try await key(15, "R") }
            else { try await js("fixture.row('Uppercase').click()") }
            try await expect("stale palette range", "fixture.toast.includes('not applied') && fixture.doc==='wxyz'")
            try check(!app.scriptJobs.running("a"))
        }
        print("PASS same-timestamp edit rejects stale palette confirmation and rerun")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Uppercase.js"))
        try await key(15, "R")
        try await expect("missing", "fixture.toast.includes('no longer')")
        try await expect("rerun did not switch to built-in", "fixture.doc==='wxyz'")
        try await findScript("Uppercase", source: "Built-in")
        try await key(53, "\u{1b}", [])
        try await js("fixture.select([2])")
        try await runScript("Inspect")
        try await expect("untrusted", "fixture.toast.includes('…') && !document.querySelector('#command-toast svg')")
        try check(board.string(forType: .string) == nil)
        try await shot("message")
        stage = "explicit diagnostic copy"
        try await js("document.querySelector('.script-copy').click()")
        try await expect("diagnostic pasteboard acknowledgement", "!document.querySelector('.script-copy')")
        stage = "untruncated diagnostic"
        try check(board.string(forType: .string) == String(repeating: "<svg onload=bad()>", count: 30))
        try await runScript("Exception")
        try await expect("diagnostic", "fixture.toast.includes('PRIVATE <script>') && !document.querySelector('#command-toast script')")
        try await js("window.inkflitSelectNote('b')")
        try await expect("clear diagnostics", "!fixture.toast.includes('PRIVATE')")
        try await js("window.inkflitSelectNote('a'); fixture.set('alpha')")
        try await runScript("Append")
        try await key(15, "R")
        try await expect("busy", "fixture.toast.includes('already running')")
        try await js("window.inkflitSelectNote('b'); fixture.set('newer')")
        try await expect("background", "JSON.parse(exportNotesJSON()).notes[0].content==='alpha!'")
        try check(try disk("a") == "alpha!" && disk("b") == "newer")
        try await expect("private", "fixture.selected==='b' && fixture.doc==='newer' && !fixture.toast.includes('PRIVATE')")
        let center = app.scriptNotifications
        guard let request = center.testRequests.last else { throw Failure() }
        try check(request.content.body == L("script.done") && request.content.userInfo.count == 2)
        center.reveal(request.content.userInfo)
        try await expect("notification click", "fixture.selected==='a' && fixture.doc==='alpha!' && fixture.toast.includes('PRIVATE')")
        try check(app.window.isVisible)
        print("PASS native background write, pending edits, busy, private message and simulated notification click")
        center.testGranted = false
        try await runScript("Append")
        app.hideWindow()
        try await pause(1000)
        stage = "hidden write"
        try check(!app.window.isVisible && (try disk("a")) == "alpha!!")
        app.showWindow()
        try await expect("denied fallback", "fixture.toast.includes('Script finished') && fixture.doc==='alpha!!'")
        try await runScript("Append")
        try await js("window.inkflitSelectNote('b'); window.inkflitSelectNote('a'); fixture.set('later')")
        try await expect("unsaved conflict", "fixture.toast.includes('not applied') && fixture.doc==='later'")
        try await shot("conflict")
        try await js("document.querySelector('.script-copy').click()")
        try await expect("conflict pasteboard acknowledgement", "!document.querySelector('.script-copy')")
        try check(board.string(forType: .string) == "alpha!!!" && (try disk("a")) == "later")
        try await js(#"fixture.set(':::inkflit sum\n1\n:::end')"#)
        try await runScript("Marker")
        try await expect("front marker", "fixture.toast.includes('markers') && fixture.doc.includes('sum')")
        center.testGranted = true
        try await runScript("Marker")
        try await js("window.inkflitSelectNote('b')")
        try await pause(850)
        stage = "background marker"
        try check(center.testRequests.last?.content.body == L("script.markers") && (try disk("a")).contains("sum"))
        print("PASS native hidden write, simulated denied fallback, conflict copy, foreground and background marker rejection")

        try await runScript("Timeout")
        try await expect("timeout", "fixture.toast.includes('timing out')")
        try await runScript("Append")
        try await js("window.inkflitSelectNote('a')")
        try await pause(100)
        let b = NoteFiles.noteURL(root, "b")
        try "external".write(to: b, atomically: true, encoding: .utf8)
        try await pause(750)
        stage = "external change"
        try check(try disk("b") == "external" && center.testRequests.last?.content.body == L("script.conflict"))
        try await js("window.inkflitSelectNote('b')")
        try await expect("background conflict copy", "fixture.toast.includes('not applied') && document.querySelector('.script-copy')")
        try "newer".write(to: b, atomically: true, encoding: .utf8)
        try await pause(120)
        #if !INKFLIT_INTERACTIVE
        app.testProtectionFocus = true
        defer { app.testProtectionFocus = false }
        #endif
        try await key(35, "P")
        try await js("fixture.filter('set note password'); document.querySelector('#command-results button').click()")
        try await js(#"""
            document.querySelector('#note-password').value = document.querySelector('#confirm-password').value = 'fixture';
            document.querySelector('#note-password-form').requestSubmit()
            """#)
        try await expect("protected", "document.querySelector('#note-lock').dataset.locked==='true'")
        let sealed = try disk("b")
        try check(sealed.hasPrefix(NoteCipher.prefix))
        try check(app.scriptCipher("b") == nil)
        try await key(15, "R")
        try await expect("locked refused", "fixture.toast.includes('locked')")
        try await js("document.querySelector('#note-password').value='fixture'; document.querySelector('#note-password-form').requestSubmit()")
        try await expect("unlock", "fixture.doc==='newer'")
        try await runScript("Append")
        try await js("document.querySelector('#note-lock').click()")
        try await pause(800)
        stage = "relock"
        try check(app.scriptCipher("b") == nil)
        try check(try disk("b") == sealed && center.testRequests.last?.content.body == L("script.locked"))
        try await expect("no leak", "!fixture.toast.includes('PRIVATE') && !document.querySelector('.script-copy')")
        print("PASS native timeout, external conflict, encrypted note lock, unlock and relock")
        try await js("document.querySelector('#note-password').value='fixture'; document.querySelector('#note-password-form').requestSubmit()")
        try await expect("unlock again", "fixture.doc==='newer'")
        #if !INKFLIT_INTERACTIVE
        try check(app.scriptCipher("b") != nil)
        app.testProtectionFocus = false
        try check(app.scriptCipher("b") == nil)
        app.testProtectionFocus = true
        #endif
        try await runScript("Append")
        try await expect("sealed foreground", "fixture.doc==='newer!' && !exportNotesJSON().includes('newer!')")
        try check(try NoteCipher.unlock(disk("b"), password: "fixture").1 == "newer!")
        try await runScript("Append")
        try await js("window.inkflitSelectNote('a')")
        try await pause(900)
        stage = "sealed background"
        try check(try NoteCipher.unlock(disk("b"), password: "fixture").1 == "newer!!")
        try await expect("private sealed", "!fixture.toast.includes('PRIVATE') && !exportNotesJSON().includes('newer!!')")
        try await js("window.inkflitSelectNote('b')")
        try await expect("resume", "fixture.doc==='newer!!'")
        try await js("window.inkflitSelectNote('a'); fixture.set('remove')")
        try await runScript("Append")
        try await key(2, "d", .command)
        try await expect("deleted", "fixture.selected==='b' && !JSON.parse(exportNotesJSON()).notes.some(n=>n.id==='a')")
        try await pause(750)
        try check(!FileManager.default.fileExists(atPath: NoteFiles.noteURL(root, "a").path))
        try await key(32, "u", .command)
        try await expect("restored", "fixture.selected==='a' && fixture.doc==='remove'")
        try await js("fixture.set('original')")
        try await runScript("Append")
        stage = "storage folder"
        let moved = root.deletingLastPathComponent().appendingPathComponent("moved", isDirectory: true)
        let error: String? = await withCheckedContinuation { continuation in
            app.changeStorageDirectory(moved) { continuation.resume(returning: $0) }
        }
        try check(error == nil)
        try await pause(800)
        try check(try disk("a") == "original" && NoteFiles.read(moved).notes.first?.content == "original")
        try await expect("unchanged after move", "fixture.doc==='original'")
        try await key(15, "R")
        try await expect("stale across stores", "fixture.toast.includes('no longer')")
        print("PASS encrypted foreground and background, deletion and storage move")
        try FileManager.default.copyItem(at: folder, to: moved.appendingPathComponent("scripts"))
        try await runScript("Append")
        stage = "quit while running"
        try check(app.scriptJobs.running("a"))
    }
}

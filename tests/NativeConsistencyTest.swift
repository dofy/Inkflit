import AppKit
import WebKit

@MainActor
enum NativeConsistencyTest {
    enum Failure: Error { case check(String) }
    static func start(_ app: AppDelegate, mode: String) {
        NativeBatch.task(.consistencyTask) {
            do {
                if mode == "rebuild" { try await rebuild(app) }
                else if mode == "reopen" { try await reopen(app) }
                else if mode == "quit" || mode == "quit-merge" { try await quit(app, conflicting: mode == "quit"); return }
                else if mode == "restart" { try await restart(app) }
                else { try await palettes(app) }
                print("PASS \(mode) consistency")
                return NativeBatch.finish(app)
            } catch {
                fputs("FAIL \(mode): \(error)\n", stderr)
                exit(1)
            }
        }
    }

    private static func edit(_ app: AppDelegate) async throws {
        _ = try await app.web.callAsyncJavaScript("""
            const view = document.querySelector('.cm-content').cmTile.root.view;
            view.dispatch({changes:{from:0, insert:'local-'}});
            """, contentWorld: .page)
    }

    private static func reopen(_ app: AppDelegate) async throws {
        let root = app.storageURL.deletingLastPathComponent()
        func hide() async throws {
            app.hideWindow()
            for _ in 0..<100 where app.window.isVisible { try await Task.sleep(for: .milliseconds(20)) }
            guard !app.window.isVisible else { throw Failure.check("window did not hide") }
        }
        func checkEditor(_ contents: [String]) async throws {
            let json = try await app.web.evaluateJavaScript("window.exportNotesJSON()") as? String
            let disk = try NoteFiles.read(root)
            guard let json, try NoteFiles.decode(Data(json.utf8)) == disk, disk == app.loadedSnapshot,
                  disk.notes.map(\.content) == contents, !app.testSaveRetryScheduled else {
                throw Failure.check("editor and store diverged after reopen")
            }
        }
        try await hide()
        try Data("outside".utf8).write(to: NoteFiles.noteURL(root, "a"), options: .atomic)
        app.toggleWindow()
        try await checkEditor(["outside", "bravo"])
        _ = try await app.web.evaluateJavaScript("window.previousEditor = document.querySelector('.cm-content'); true")
        app.showWindow()
        guard try await app.web.evaluateJavaScript("window.previousEditor === document.querySelector('.cm-content')") as? Bool == true else {
            throw Failure.check("unchanged files reset editor history")
        }
        try await edit(app)
        try Data("separate".utf8).write(to: NoteFiles.noteURL(root, "b"), options: .atomic)
        try await hide()
        guard app.testSaveRetryScheduled else { throw Failure.check("expected divergent files on hide") }
        app.showWindow()
        try await checkEditor(["local-outside", "separate"])
        try await hide()
        var changed = try NoteFiles.read(root)
        changed.selected = "c"
        changed.notes.append(.init(id: "c", content: "new", updated: "3"))
        try NoteFiles.save(changed, directory: root, backupLimit: 0)
        _ = app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        try await checkEditor(["local-outside", "separate", "new"])
        try await edit(app)
        let ok = await withCheckedContinuation { c in app.requestFlush { saved, _ in c.resume(returning: saved) } }
        guard ok else { throw Failure.check("could not save after refresh") }
        try await checkEditor(["local-outside", "separate", "local-new"])
    }

    private static func quit(_ app: AppDelegate, conflicting: Bool) async throws {
        let file = NoteFiles.noteURL(app.storageURL.deletingLastPathComponent(), conflicting ? "a" : "b")
        try Data("external".utf8).write(to: file, options: .atomic)
        try await edit(app)
        if !conflicting {
            app.hideWindow()
            for _ in 0..<100 where app.window.isVisible { try await Task.sleep(for: .milliseconds(20)) }
            guard !app.window.isVisible, app.testSaveRetryScheduled else { throw Failure.check("save conflict while hidden") }
            try Data().write(to: app.storageURL.deletingLastPathComponent().appendingPathComponent("ready-to-quit"))
            #if !INKFLIT_INTERACTIVE
            let request = app.storageURL.deletingLastPathComponent().appendingPathComponent("request-quit")
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: request.path) {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard FileManager.default.fileExists(atPath: request.path) else { throw Failure.check("missing quit request") }
            NativeBatch.expectQuit(app)
            NSApp.terminate(nil)
            #endif
            return
        }
        NativeBatch.expectQuit(app)
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.window.windowNumber,
                                           context: nil, characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12),
              NSApp.mainMenu?.performKeyEquivalent(with: event) == true else { throw Failure.check("Cmd-Q was not handled") }
    }

    private static func restart(_ app: AppDelegate) async throws {
        let root = app.storageURL.deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("inkflit-save-conflict-") }
        for _ in 0..<100 {
            let title = try await app.web.evaluateJavaScript("document.getElementById('save').title") as? String
            if files.count == 1, title?.contains(files[0]) == true, app.loadedSnapshot?.notes.first?.content == "external" { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure.check("missing conflict notice after restarting")
    }

    private static func rebuild(_ app: AppDelegate) async throws {
        let root = app.storageURL.deletingLastPathComponent()
        let file = NoteFiles.noteURL(root, "b")
        try Data("external".utf8).write(to: file, options: .atomic)
        try await edit(app)
        let ok = await withCheckedContinuation { c in app.requestFlush { saved, _ in c.resume(returning: saved) } }
        guard !ok, app.testSaveRetryScheduled else { throw Failure.check("expected conflict and scheduled retry") }
        app.makeSettingsController()
        guard let rebuild = app.settingsController?.rebuildIndex else { throw Failure.check("missing rebuild") }
        let error = await withCheckedContinuation { c in rebuild { c.resume(returning: $0) } }
        guard error == nil else { throw Failure.check("rebuild failed") }
        guard !app.testSaveRetryScheduled else { throw Failure.check("old save pending after rebuild") }
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        guard let recovery = files.first(where: { $0.lastPathComponent.hasPrefix("inkflit-save-conflict-") }),
              try String(contentsOf: recovery, encoding: .utf8).contains("local-alpha") else {
            throw Failure.check("missing unsaved draft recovery copy")
        }
        let permissions = try FileManager.default.attributesOfItem(atPath: recovery.path)[.posixPermissions] as? NSNumber
        guard permissions?.intValue == 0o600 else { throw Failure.check("recovery copy permissions") }
        try await Task.sleep(for: .seconds(5.5))
        let disk = try NoteFiles.read(root)
        let json = try await app.web.evaluateJavaScript("window.exportNotesJSON()") as? String
        guard let json, try NoteFiles.decode(Data(json.utf8)) == disk,
              disk.notes.first(where: { $0.id == "b" })?.content == "external" else {
            throw Failure.check("old retry overwrote rebuilt notes")
        }
        let message = try await app.web.evaluateJavaScript("document.getElementById('save').title") as? String
        guard message?.contains(recovery.lastPathComponent) == true else {
            throw Failure.check("rebuild did not identify the recovery copy")
        }
        _ = try await app.web.callAsyncJavaScript("""
            await window.inkflitNotesOperation({action:'replace', id:'a', content:'after rebuild'});
            """, contentWorld: .page)
        let edited = try NoteFiles.read(root)
        guard edited.notes.first(where: { $0.id == "a" })?.content == "after rebuild",
              edited.notes.first(where: { $0.id == "b" })?.content == "external" else {
            throw Failure.check("could not save a new edit after rebuilding")
        }
    }

    private static func palettes(_ app: AppDelegate) async throws {
        _ = try await app.web.callAsyncJavaScript("""
            const check = (ok, label) => { if (!ok) throw Error(label); };
            window.setVimEnabled(false);
            const press = (key, shiftKey=false) => document.activeElement.dispatchEvent(
              new KeyboardEvent('keydown', {key, shiftKey, bubbles:true, cancelable:true}));
            window.openNoteSearch('unmatched');
            const input = document.querySelector('#search-input');
            check(!press('Tab') && !press('Tab',true) && document.activeElement===input, 'Tab escaped search');
            window.inkflitSelectNote('b');
            check(document.activeElement===input && input.value==='unmatched', 'selection stole focus');
            window.openNoteSearch();
            const selected = () => document.querySelector('#search-results [aria-selected=true]')?.dataset.id;
            check(selected()==='b','wrong initial row');
            await window.inkflitNotesOperation({action:'create',content:'first',position:'first'});
            check(selected()==='b','row moved after insertion');
            await window.inkflitNotesOperation({action:'delete',id:'b'});
            check(document.activeElement===input && selected()!=='b','deletion stole focus');
            window.openCommands();
            check(!press('Tab') && document.activeElement.id==='command-input','Tab escaped commands');
            press('Escape');
            check(document.activeElement.classList.contains('cm-content'), 'focus after closing');
            const notes = Array.from({length:1000}, (_,i) => ({id:'n'+i,content:'Project '+i,updated:'1'}));
            window.loadNotesBase64(btoa(JSON.stringify({notes,selected:'n500'})));
            window.openNoteSearch();
            const list = document.getElementById('search-results');
            check(list.querySelectorAll('.search-result').length < 64 && selected()==='n500', 'long list window');
            for(let i=0; i<70; i++) press('ArrowDown');
            check(selected()==='n570', 'keyboard selection crossed window');
            list.scrollTop = list.scrollHeight;
            list.dispatchEvent(new Event('scroll'));
            check(list.querySelector('[data-id=n999]') && selected()==='n570', 'scroll lost active option');
            input.value='project 99'; input.dispatchEvent(new Event('input'));
            check(list.querySelectorAll('.search-result').length===11 && selected()==='n99', 'filtered rows');
            input.value=''; input.dispatchEvent(new Event('input'));
            check(selected()==='n500', 'clear restores selection');
            press('Escape');
            check(!list.childElementCount, 'unmounted long list');
            """, contentWorld: .page)
    }
}

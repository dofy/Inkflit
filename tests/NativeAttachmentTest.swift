import AppKit
import WebKit

@MainActor
enum NativeAttachmentTest {
    private enum Failure: Error { case check(String) }

    static func start(_ app: AppDelegate) {
        NativeBatch.task(.attachmentTask) {
            let clipboardOnly = NativeBatch.environment["INKFLIT_VIM_CLIPBOARD_TEST"] == "1"
            do {
                if !clipboardOnly {
                    try await run(app)
                    print("PASS note-local attachments, trash recovery, hover thumbnails, cursor boundaries, commands and list, and hiding after a failed save")
                }
                try await testVimClipboard(app)
                app.restoreInputSource()
                return NativeBatch.finish(app)
            } catch {
                fputs("FAIL native editor: \(error)\n", stderr)
                app.restoreInputSource()
                exit(1)
            }
        }
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure.check(message) }
    }

    private static func run(_ app: AppDelegate) async throws {
        fputs("Testing attachment paste and drop\n", stderr)
        let editorResult = try await app.web.callAsyncJavaScript(#"""
            const assert = (ok, message) => { if (!ok) throw Error(message); };
            const waitFor = async (find, message) => {
              const deadline = performance.now() + 3000;
              while (performance.now() < deadline) {
                const found = find();
                if (found) return found;
                await new Promise(resolve => setTimeout(resolve, 20));
              }
              throw Error(message);
            };
            const content = () => JSON.parse(window.exportNotesJSON()).notes[0].content;
            const canvas = document.createElement('canvas');
            canvas.width = 900; canvas.height = 600;
            canvas.getContext('2d').fillRect(20, 20, 860, 560);
            const png = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
            const file = new File([png], 'shot [1].png', { type: 'image/png' });
            const transfer = new DataTransfer();
            transfer.items.add(file);
            const editor = await waitFor(() => document.querySelector('.cm-content'), 'editor');
            const view = editor.cmTile.root.view;
            window.setVimEnabled(false);
            const paste = new ClipboardEvent('paste', { clipboardData: transfer, bubbles: true, cancelable: true });
            assert(!editor.dispatchEvent(paste), 'image paste intercepted');
            await waitFor(() => content().startsWith('![shot \\[1\\].png](../attachments/dGVzdA/'), 'image pasted as an escaped note-local Markdown reference');
            const links = () => [...editor.querySelectorAll('.cm-attachment-link')];
            await waitFor(() => links()[0]?.getAttribute('aria-label') === file.name, 'accessible image filename');
            assert(links()[0].querySelector('.attachment-image') && !editor.textContent.includes(file.name), 'only an icon is displayed');
            assert(links()[0].getBoundingClientRect().width > 1.5 * view.defaultCharacterWidth, 'image has a larger icon and hit area');
            const attachmentLine = links()[0].closest('.cm-line');
            // CodeMirror can split text into several DOM nodes when it repaints
            // the active line. Check the entire text, then measure a body glyph.
            const firstLine = view.state.doc.line(1);
            assert(firstLine.text.endsWith('First line') && attachmentLine.textContent.includes('First line'),
              'pasting an attachment preserves the text on its line');
            const bodyText = view.domAtPos(firstLine.to - 1).node;
            assert(attachmentLine.contains(bodyText) && bodyText.nodeType === Node.TEXT_NODE, 'body text is rendered');
            const labelText = links()[0].firstChild;
            const boundsOf = node => {
              const range = document.createRange();
              range.selectNodeContents(node);
              return range.getBoundingClientRect();
            };
            assert(Math.abs(boundsOf(labelText).top - boundsOf(bodyText).top) < .5, 'attachment text shares body baseline');
            const line = editor.querySelector('.cm-line:nth-child(2)');
            assert(Math.abs(attachmentLine.getBoundingClientRect().height - line.getBoundingClientRect().height) < .5, 'attachment preserves line height');
            const saved = content(), iconWidth = links()[0].getBoundingClientRect().width;
            window.setEditorTypography('', 14, {attachmentNames:true});
            assert(links()[0].dataset.filename === file.name && links()[0].getBoundingClientRect().width > iconWidth &&
              content() === saved, 'the optional attachment name is visible without changing the Markdown');
            window.setEditorTypography('', 14, {attachmentNames:false});
            assert(links()[0].getBoundingClientRect().width === iconWidth, 'hiding names restores icon layout');
            assert(document.getElementById('attachment-count').textContent === '1', 'attachment count after paste');
            view.coordsAtPos(0);
            const pointer = type => links()[0].dispatchEvent(new PointerEvent(type, { pointerType: 'mouse' }));
            pointer('pointerenter');
            const thumbnail = await waitFor(() => document.querySelector('.attachment-hover-preview'), 'hover thumbnail');
            const card = thumbnail.getBoundingClientRect();
            assert(thumbnail.naturalWidth === 480 && thumbnail.naturalHeight === 320 &&
              card.left >= 0 && card.right <= window.innerWidth && card.top >= 0 && card.bottom <= window.innerHeight,
              'thumbnail is downsampled, keeps the aspect ratio and fits inside the window');
            assert(content() === saved, 'hover does not edit the note');
            pointer('pointerleave');
            assert(!thumbnail.isConnected, 'the thumbnail closes when the pointer leaves');
            pointer('pointerenter'); pointer('pointerleave');
            await new Promise(resolve => setTimeout(resolve, 400));
            assert(!document.querySelector('.attachment-hover-preview'), 'a quick pass over the icon does not show a late thumbnail');
            const range = document.createRange();
            range.setStart(line.firstChild, 5);
            range.collapse(true);
            const point = range.getBoundingClientRect();
            const drag = type => line.dispatchEvent(new DragEvent(type, {
              bubbles: true, cancelable: true, dataTransfer: transfer, clientX: point.x, clientY: point.y + point.height / 2
            }));
            assert(!drag('dragover'), 'image drag accepted');
            view.coordsAtPos(0); // Flush the layer measurement even when WebKit suspends animation frames.
            const marker = await waitFor(() => editor.parentElement.querySelector('.cm-attachment-drop'), 'visible drop marker');
            assert(Math.abs(point.x - marker.getBoundingClientRect().x) <= 4, 'marker at drop position');
            drag('dragleave');
            view.coordsAtPos(0);
            await waitFor(() => !editor.parentElement.querySelector('.cm-attachment-drop'), 'clear marker after drag leaves');
            assert(!drag('drop'), 'image drop accepted');
            await waitFor(() => content().includes('\nDrop ![shot \\[1\\].png](../attachments/dGVzdA/') && links().length === 2, 'insert into the same note at the marker');
            document.querySelector('#attachments').click();
            document.querySelector('#attachment-input').dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }));
            return true;
            """#, contentWorld: .page)
        try check(editorResult as? Bool == true, "editor did not finish testing paste and drop")

        var preview: ImagePreviewPanel?
        for _ in 0..<100 {
            preview = NSApp.windows.compactMap { $0 as? ImagePreviewPanel }.first(where: \.isVisible)
            if preview != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let preview else { throw Failure.check("image preview did not open") }
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        try check(preview.parent == nil && preview.frame.size == NSScreen.main?.frame.size &&
                  !preview.isKeyWindow && preview.title == "shot [1].png", "offscreen preview size or title")
        #else
        try check(preview.parent == nil && preview.frame == app.window.screen?.frame &&
                  preview.title == "shot [1].png", "preview window frame or title")
        #endif
        try check(preview.isOpaque && preview.backgroundColor == EditorColorTheme.current.paper,
                  "image preview should use the selected theme’s solid background")
        try testPreviewZoom(preview)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: preview.windowNumber, context: nil, characters: "\u{1b}",
                                      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        preview.keyDown(with: escape)
        #else
        preview.sendEvent(escape)
        #endif
        try check(!preview.isVisible, "Escape did not close preview")

        fputs("Testing the attachment picker and storage\n", stderr)
        _ = try await app.web.callAsyncJavaScript(#"""
            window.inkflitSelectNote('picker');
            document.execCommand('insertText', false, '@');
            for (let attempt = 0; attempt < 100; attempt++) {
              const row = [...document.querySelectorAll('.cm-tooltip-autocomplete li')].find(row => row.textContent.includes('@attach'));
              if (row) {
                row.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
                return true;
              }
              await new Promise(resolve => setTimeout(resolve, 20));
            }
            throw Error('@attach missing');
            """#, contentWorld: .page)
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        for _ in 0..<100 where app.testPickerCancellations == 0 { try await Task.sleep(for: .milliseconds(20)) }
        try check(app.testPickerCancellations == 1, "@attach did not request a picker")
        #else
        var picker: NSOpenPanel?
        for _ in 0..<100 {
            picker = app.window.attachedSheet as? NSOpenPanel
            if picker != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let picker else { throw Failure.check("@attach did not open the file picker") }
        try check(picker.canChooseFiles && picker.allowsMultipleSelection && !picker.canChooseDirectories, "file picker options")
        #endif
        let frameLayer = app.window.contentView?.superview?.layer
        let radius = try await app.web.evaluateJavaScript("parseFloat(getComputedStyle(document.querySelector('.app')).borderTopLeftRadius)") as? NSNumber
        let editorRadius = CGFloat(radius?.doubleValue ?? 0)
        try check(app.window.hasShadow && app.window.backgroundColor.alphaComponent == 0, "transparent window with system shadow")
        try check(frameLayer?.masksToBounds == true && editorRadius > 0 &&
                  frameLayer?.cornerRadius == editorRadius, "sheet dimmer must share the editor corners")
        #if INKFLIT_INTERACTIVE
        picker.cancel(nil)
        #endif
        _ = try await app.web.callAsyncJavaScript("""
            document.querySelector('.cm-content').dispatchEvent(new KeyboardEvent('keydown', {
              key: 'Dead', code: 'KeyA', altKey: true, metaKey: true, bubbles: true, cancelable: true
            }));
            """, contentWorld: .page)
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        for _ in 0..<100 where app.testPickerCancellations == 1 { try await Task.sleep(for: .milliseconds(20)) }
        try check(app.testPickerCancellations == 2, "Command-Option-A did not request a picker")
        #else
        var shortcutPicker: NSOpenPanel?
        for _ in 0..<100 {
            shortcutPicker = app.window.attachedSheet as? NSOpenPanel
            if shortcutPicker != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let shortcutPicker else { throw Failure.check("Command-Option-A did not open the file picker") }
        shortcutPicker.cancel(nil)
        #endif

        let root = app.storageURL.deletingLastPathComponent()
        let snapshot = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<NoteSnapshot, Error>) in
            app.requestFlush { success, message in
                do {
                    try check(success, message ?? "flush failed")
                    continuation.resume(returning: try NoteFiles.read(root))
                } catch { continuation.resume(throwing: error) }
            }
        }
        try check(snapshot.notes[0].content.contains("\nDrop ![") && snapshot.notes[1].content == "@", "saved references or picker cancellation")

        let files = FileManager.default
        let ordinary = root.appendingPathComponent("meeting notes.txt")
        try Data("notes".utf8).write(to: ordinary)
        let attachment = try NoteAttachments.importFile(ordinary, noteID: "test", in: root)
        try check(!attachment.isImage && attachment.name == "meeting notes.txt", "regular file metadata")

        let migrated = root.deletingLastPathComponent().appendingPathComponent("migrated")
        try NoteFiles.copy(snapshot, from: root, to: migrated)
        let copied = try NoteAttachments.file(attachment.path, in: migrated)
        try check(try Data(contentsOf: copied) == Data("notes".utf8), "attachment bytes changed")
        let stored = try files.contentsOfDirectory(atPath: NoteFiles.attachmentFolder(migrated, key: attachment.key).path)
        try check(stored.count == 3, "image or other attachment missing after migration")

        fputs("Testing attachment cursor positions\n", stderr)
        app.showWindow()
        let imageReference = String(snapshot.notes[0].content.prefix(while: { $0 != "\n" }).dropLast("First line".count))
        let fileReference = "[meeting notes.txt](../attachments/\(attachment.path))"
        _ = try await app.web.callAsyncJavaScript(#"""
            const content = 'list: Cursor test\n\n  [x] left ' + 'wrapped text '.repeat(12) + image + ' ' + file +
              ' right\nPunctuation.' + file + ' tail\n:::inkflit sum\n7\n:::end\nTrailing ' + image;
            await window.inkflitNotesOperation({ action: 'replace', id: 'test', content });
            window.inkflitSelectNote('test');
            window.setVimEnabled(true);
            window.focusEditor();
            let editor = document.querySelector('.cm-content'), view = editor.cmTile.root.view;
            const assert = (ok, message) => { if (!ok) throw Error(message); };
            const move = anchor => view.dispatch({ selection: { anchor } });
            const head = () => view.state.selection.main.head;
            const key = (key, modifiers) => (document.activeElement || editor).dispatchEvent(new KeyboardEvent('keydown', {
              key, bubbles: true, cancelable: true, ...modifiers
            }));
            const from = content.indexOf(image), to = from + image.length, fileStart = content.indexOf(file);
            const fileEnd = fileStart + file.length;
            assert(editor.querySelectorAll('.cm-attachment-link').length === 4 && !editor.textContent.includes('../attachments/'), 'links replace their entire source text');
            const toolbar = document.querySelector('#attachments'), panel = document.querySelector('#attachment-panel');
            const rows = () => [...panel.querySelectorAll('.attachment-row')];
            const input = document.querySelector('#attachment-input');
            assert(!toolbar.hidden, 'note with attachments shows its toolbar button');
            toolbar.click();
            assert(!panel.hidden && rows().length === 2 && rows()[0].title === 'shot [1].png' &&
              rows()[1].title === 'meeting notes.txt', 'list shows unique attachments in document order');
            assert(rows()[0].querySelector('.attachment-image') && rows()[1].querySelector('.attachment-document'),
              'images and text documents use distinct icons');
            input.value = 'meeting';
            input.dispatchEvent(new Event('input'));
            assert(rows().length === 1 && rows()[0].title === 'meeting notes.txt', 'attachment list filters by filename');
            key('Escape');
            assert(panel.hidden, 'Escape closes the attachment list');
            key('a', { metaKey: true, shiftKey: true });
            assert(!panel.hidden && rows().length === 2, 'Command-Shift-A opens and resets the list');
            key('p', { metaKey: true, shiftKey: true });
            assert(panel.hidden && !document.querySelector('#command-panel').hidden, 'command palette replaces the attachment list');
            const command = document.querySelector('#command-input');
            command.value = 'list note attachments';
            command.dispatchEvent(new Event('input'));
            const commandRows = document.querySelectorAll('#command-results .command-row');
            assert(commandRows.length === 1 && commandRows[0].querySelector('kbd').textContent === '⌘⇧A', 'command palette lists attachment shortcut');
            key('Enter');
            assert(!panel.hidden, 'the command palette opens the attachment list');
            window.inkflitSelectNote('picker');
            assert(panel.hidden && toolbar.hidden, 'switching notes closes the list and hides the toolbar button');
            window.inkflitSelectNote('test');
            assert(!toolbar.hidden && panel.hidden, 'returning to the original note restores only its toolbar button');
            editor = document.querySelector('.cm-content');
            view = editor.cmTile.root.view;
            view.focus();
            const imageLink = editor.querySelector('.cm-attachment-link');
            const wrappedLine = imageLink.closest('.cm-line');
            const wrapsAtIcon = () => imageLink.getBoundingClientRect().top - view.coordsForChar(from - 2).top > view.defaultLineHeight / 2;
            for (let width = 120; width <= 380 && !wrapsAtIcon(); width++) {
              wrappedLine.style.maxWidth = width + 'px';
            }
            assert(wrapsAtIcon(), 'fixture puts the image icon on the next visual row');
            // A locked desktop hides the unfocused cursor layer. Measure its geometry independently of window focus.
            const cursorLayer = view.dom.querySelector('.cm-vimCursorLayer');
            const hiddenCursorLayer = getComputedStyle(cursorLayer).display === 'none';
            if (hiddenCursorLayer) cursorLayer.style.display = 'block';
            move(from - 1);
            view.coordsAtPos(head());
            const textCursor = view.dom.querySelector('.cm-fat-cursor')?.getBoundingClientRect();
            key('l');
            assert(head() === from, 'l lands at the image boundary');
            view.coordsAtPos(head());
            const cursor = view.dom.querySelector('.cm-fat-cursor');
            assert(cursor && getComputedStyle(cursor).color === 'rgba(0, 0, 0, 0)', 'Vim cursor does not paint the hidden character');
            assert(getComputedStyle(cursor, '::after').webkitMaskImage.includes('svg'), 'Vim cursor displays the icon on top of the block');
            const cursorRect = cursor.getBoundingClientRect(), iconRect = imageLink.getBoundingClientRect();
            assert(textCursor?.width > 2 && Math.abs(cursorRect.width - iconRect.width) < 1 &&
              Math.abs(cursorRect.height - textCursor.height) < 1 &&
              Math.abs(cursorRect.left - iconRect.left) < 1 && cursorRect.top >= iconRect.top && cursorRect.bottom <= iconRect.bottom,
              'Vim cursor has normal height and covers the enlarged attachment: ' + JSON.stringify({ textCursor, cursorRect, iconRect }));
            if (hiddenCursorLayer) cursorLayer.style.removeProperty('display');
            wrappedLine.style.removeProperty('max-width');
            key('l');
            assert(head() === to, 'l crosses the image in one step');
            key('h');
            assert(head() === from, 'h crosses the image in one step');
            key('a');
            assert(head() === to, 'Vim append enters insert mode after the image');
            key('Escape');
            assert(head() === from, 'escaping insert mode lands at the image boundary');
            key('w');
            assert(head() === fileStart, 'w jumps from the image to the next attachment');
            key('b');
            assert(head() === from, 'b jumps back to the image');
            const punctuation = content.indexOf('Punctuation.') + 'Punctuation'.length;
            move(punctuation);
            key('w');
            assert(head() === punctuation + 1, 'a file icon is a separate word when it follows punctuation');
            key('w');
            assert(head() === content.indexOf('tail'), 'w moves from an adjacent file icon to the next word');
            move(fileStart - 1);
            key('2'); key('l');
            assert(head() === fileEnd, 'counted motion treats the file as one position');
            key('h');
            assert(head() === fileStart, 'file reference is atomic backwards');
            key('x');
            assert(view.state.doc.toString() === content.replace(file, ''), 'x removes the whole file reference');
            key('u');
            assert(view.state.doc.toString() === content, 'undo restores the reference');
            move(from);
            key('v'); key('d');
            assert(view.state.doc.toString() === content.replace(image, ''), 'visual delete removes the entire attachment');
            key('u');
            view.dispatch({ changes: { from: from + 1, to: from + 2 } });
            assert(view.state.doc.toString() === content, 'partial edits cannot reveal the markdown');
            move(content.indexOf('[x]') + 1);
            assert(head() === content.indexOf('left'), 'checklist prefix still skips hidden marker');
            move(content.indexOf(':::inkflit') + 2);
            assert(head() === content.indexOf('\n7') + 1, 'feature block still skips hidden header');
            move(content.indexOf('Trailing'));
            key('$');
            assert(head() === content.lastIndexOf(image), 'line end lands on the final attachment rather than its Markdown delimiter');
            key('l');
            assert(head() === content.length, 'l crosses an attachment at the very end');
            key('l');
            assert(head() === content.length, 'l at the end stays after the attachment');
            key('h');
            assert(head() === content.lastIndexOf(image), 'h returns across the final attachment');
            key('w');
            assert(head() === content.length, 'w skips the final attachment rather than its Markdown words');
            move(fileStart);
            key('w');
            assert(view.state.sliceDoc(head(), head() + 5) === 'right', 'w reaches the first word after the file');
            move(content.indexOf('right'));
            key('v'); key('l');
            assert(view.state.sliceDoc(view.state.selection.main.from, view.state.selection.main.to) === 'ri', 'text after the attachment can be selected');
            key('Escape');

            const link = [...editor.querySelectorAll('.cm-attachment-link')].find(link => link.title === 'meeting notes.txt');
            const labelRect = link.getBoundingClientRect();
            const after = view.coordsAtPos(content.indexOf('right') + 3);
            const mouse = (target, type, x, y, buttons) => target.dispatchEvent(new MouseEvent(type, {
              clientX: x, clientY: y, bubbles: true, cancelable: true, button: 0, buttons
            }));
            mouse(link, 'mousedown', labelRect.left + 2, labelRect.top + labelRect.height / 2, 1);
            mouse(document, 'mousemove', after.left, (after.top + after.bottom) / 2, 1);
            mouse(document, 'mouseup', after.left, (after.top + after.bottom) / 2, 0);
            assert(view.state.selection.main.to > content.indexOf('right'), 'mouse selection crosses the attachment into following text');
            move(from);
            key('Enter', { metaKey: true, shiftKey: true });
            return true;
            """#, arguments: ["image": imageReference, "file": fileReference], contentWorld: .page)
        var shortcutPreview: ImagePreviewPanel?
        for _ in 0..<100 {
            shortcutPreview = NSApp.windows.compactMap { $0 as? ImagePreviewPanel }.first(where: \.isVisible)
            if shortcutPreview != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let shortcutPreview else { throw Failure.check("Command-Shift-Return did not open the attachment at the cursor") }
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        shortcutPreview.keyDown(with: escape)
        #else
        shortcutPreview.sendEvent(escape)
        #endif
        try await testHideAfterSaveFailure(app, root: root)
        try await testAttachmentRecovery(app, root: root, attachment: attachment, otherFile: ordinary)
        try await testFileIcons(app)
        let initialTheme = EditorColorTheme.current.id
        for theme in EditorColorTheme.all {
            app.selectEditorTheme(theme.id)
            try await testSelectionVisibility(app, theme: theme.id)
        }
        app.selectEditorTheme(initialTheme)
        try await testMarkdownFormatting(app)
        try await testCodeLanguagePicker(app)
        try await testVersionBrowser(app, root: root)
    }

    private static func testVimClipboard(_ app: AppDelegate) async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        app.testVimPasteboard = pasteboard
        defer {
            app.testVimPasteboard = nil
            pasteboard.releaseGlobally()
        }
        let original = "first\nsecond\nthird"
        func prepare() async throws {
            _ = try await app.web.callAsyncJavaScript(#"""
                await window.inkflitNotesOperation({ action: 'replace', id: 'picker', content });
                window.inkflitSelectNote('picker', true);
                window.setVimEnabled(true);
                window.focusEditor();
                const view = document.querySelector('.cm-content').cmTile.root.view;
                view.dispatch({ selection: { anchor: 0 } });
                """#, arguments: ["content": original], contentWorld: .page)
        }
        @discardableResult func press(_ keys: String) async throws -> String {
            let result = try await app.web.callAsyncJavaScript(#"""
                const view = document.querySelector('.cm-content').cmTile.root.view;
                for (const key of keys) view.contentDOM.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
                return view.state.doc.toString();
                """#, arguments: ["keys": keys.map(String.init)], contentWorld: .page)
            return result as? String ?? ""
        }
        func externalCopy(_ text: String) throws {
            pasteboard.clearContents()
            try check(pasteboard.setString(text, forType: .string), "could not write external clipboard fixture")
        }
        func expectClipboard(_ value: String) throws {
            let actual = pasteboard.string(forType: .string)
            try check(actual == value, "expected clipboard \(value.debugDescription), got \(String(describing: actual))")
        }

        try check(!app.vimClipboardSync(), "Vim clipboard sync defaults to off")
        try externalCopy("outside")
        try await prepare()
        try await press("yy")
        try expectClipboard("outside")
        let internalPut = try await press("p")
        try check(internalPut == "first\nfirst\nsecond\nthird", "regular put uses the Vim register with sync off")
        try await press("dd")
        try expectClipboard("outside")

        try await prepare()
        try await press("\"+yy")
        try expectClipboard("first\n")
        try await press("j\"+dd")
        try expectClipboard("second\n")
        let explicitPut = try await press("\"+P")
        try check(explicitPut == original, "explicit system put preserves the deleted line's shape")
        try externalCopy("outside")
        try await prepare()
        let explicitExternalPut = try await press("\"+p")
        try check(explicitExternalPut == "foutsideirst\nsecond\nthird", "explicit system put reads external text with sync off")

        app.showSettings()
        guard let settings = app.settingsController else { throw Failure.check("Settings unavailable") }
        settings.select(.edit)
        settings.testToggleVimClipboard()
        try check(app.vimClipboardSync(), "the Edit setting enables clipboard syncing")
        settings.close()
        app.showWindow()
        try await prepare()
        try await press("yy")
        try expectClipboard("first\n")
        try await press("jdd")
        try expectClipboard("second\n")
        let syncedPut = try await press("P")
        try check(syncedPut == original, "system put restores a linewise deletion")

        try await press("Gdd")
        try expectClipboard("third\n")
        let finalLinePut = try await press("p")
        try check(finalLinePut == original, "deleting the final line copies it without the preceding separator")

        try externalCopy("keep this")
        try await prepare()
        try await press("\"ayy\"_dd")
        try expectClipboard("keep this")
        let namedPut = try await press("\"aP")
        try check(namedPut == original, "named registers and the black-hole register remain independent")

        try await prepare()
        app.hideWindow()
        for _ in 0..<100 where app.window.isVisible { try await Task.sleep(for: .milliseconds(20)) }
        try check(!app.window.isVisible, "the note hides before the external copy")
        try externalCopy("latest\r\nlast\r\n")
        app.showWindow()
        let freshPut = try await press("p")
        try check(freshPut == "first\nlatest\nlast\nsecond\nthird", "reopening and pressing p reads the latest external text")
        let undone = try await press("u")
        try check(undone == original, "a system paste is one Vim undo step")

        app.showSettings()
        settings.testToggleVimClipboard()
        try check(!app.vimClipboardSync(), "the Edit setting turns syncing off again")
        settings.close()
        print("PASS Vim clipboard preferences, explicit registers, linewise paste, and latest external text after reopening")
    }

    private static func testSelectionVisibility(_ app: AppDelegate, theme: String) async throws {
        fputs("Testing selection theme=\(theme)\n", stderr)
        fflush(stderr)
        _ = try await app.web.callAsyncJavaScript(#"""
            if (document.documentElement.dataset.editorTheme !== theme) throw Error('unexpected editor theme');
            const content = 'test      tail\n// test      tail\n:::inkflit code\ntest      tail\n:::end';
            await window.inkflitNotesOperation({ action: 'replace', id: 'picker', content });
            window.inkflitSelectNote('picker', true);
            """#, arguments: ["theme": theme], contentWorld: .page)
        for (line, label) in [(1, "body"), (2, "comment"), (4, "code")] {
            fputs("Testing selection theme=\(theme) line=\(label)\n", stderr)
            fflush(stderr)
            let result = try await app.web.callAsyncJavaScript(#"""
                const view = document.querySelector('.cm-content').cmTile.root.view;
                const source = view.state.doc.line(line);
                const from = source.from + source.text.indexOf('test');
                view.dispatch({ selection: { anchor: from, head: from + 7 }, scrollIntoView: true });
                // Reading CodeMirror geometry flushes its pending layer measurements
                // even when the offscreen host is not receiving animation frames.
                const start = view.coordsAtPos(from, 1);
                const selection = view.dom.querySelector('.cm-selectionBackground');
                const bounds = selection?.getBoundingClientRect();
                const active = view.contentDOM.querySelector('.cm-activeLine');
                const activeHasTest = !!active?.textContent.includes('test');
                const activeOnLine = !!active && view.posAtDOM(active) === source.from;
                const selectionOnLine = !!bounds && !!start && bounds.top < start.bottom && bounds.bottom > start.top;
                if (!bounds?.width || !selectionOnLine || !activeHasTest || !activeOnLine) {
                  throw Error(`selection probe theme=${theme} line=${label} width=${bounds?.width ?? 'missing'} ` +
                    `selectionOnLine=${selectionOnLine} activeHasTest=${activeHasTest} activeOnLine=${activeOnLine} focused=${view.hasFocus}`);
                }
                const probe = document.querySelector('#selection-color-probe') ?? document.createElement('div');
                probe.id = 'selection-color-probe';
                probe.style.cssText = 'position:fixed;left:12px;bottom:48px;width:12px;height:12px;z-index:100;pointer-events:none';
                probe.style.backgroundColor = getComputedStyle(selection).backgroundColor;
                if (!probe.parentNode) document.body.append(probe);
                const reference = probe.getBoundingClientRect();
                const center = bounds.top + bounds.height / 2;
                const width = view.defaultCharacterWidth;
                return [[bounds.right - width * 2.5, center], [bounds.right + width * 1.5, center],
                        [reference.left + reference.width / 2, reference.top + reference.height / 2]];
                """#, arguments: ["line": line, "label": label, "theme": theme], contentWorld: .page)
            guard let points = result as? [[CGFloat]], points.count == 3, points.allSatisfy({ $0.count == 2 }) else {
                throw Failure.check("invalid selection sample")
            }
            let snapshot: NSImage = try await withCheckedThrowingContinuation { continuation in
                app.web.takeSnapshot(with: nil) { image, error in
                    if let image { continuation.resume(returning: image) }
                    else { continuation.resume(throwing: error ?? Failure.check("missing editor snapshot")) }
                }
            }
            guard let tiff = snapshot.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else {
                throw Failure.check("invalid editor snapshot")
            }
            let size = app.web.bounds.size
            let samples = points.compactMap { point in
                let x = Int(point[0] * CGFloat(bitmap.pixelsWide) / size.width)
                let y = Int(point[1] * CGFloat(bitmap.pixelsHigh) / size.height)
                return bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
            }
            func matches(_ first: NSColor, _ second: NSColor) -> Bool {
                abs(first.redComponent - second.redComponent) < 0.02
                    && abs(first.greenComponent - second.greenComponent) < 0.02
                    && abs(first.blueComponent - second.blueComponent) < 0.02
            }
            try check(samples.count == 3 && matches(samples[0], samples[2]) && !matches(samples[1], samples[2]),
                      "theme=\(theme) line=\(label) expected selection color only on selected pixels (\(samples))")
        }
        _ = try await app.web.callAsyncJavaScript("document.querySelector('#selection-color-probe')?.remove();", contentWorld: .page)
        print("PASS selection is visible over active body, comment and code lines in \(theme)")
    }

    private static func testMarkdownFormatting(_ app: AppDelegate) async throws {
        _ = try await app.web.callAsyncJavaScript(#"""
            const code = ':::inkflit code js\nconst value = "~~literal~~";\n:::end';
            const content = 'sentence\n\nfirst\nsecond\n\n' + code;
            await window.inkflitNotesOperation({ action: 'replace', id: 'picker', content });
            window.inkflitSelectNote('picker', true);
            const view = document.querySelector('.cm-content').cmTile.root.view;
            const assert = (ok, message) => { if (!ok) throw Error(message); };
            const select = (anchor, head = anchor) => view.dispatch({ selection: { anchor, head } });
            const key = (key, modifiers = {}) => document.activeElement.dispatchEvent(
              new KeyboardEvent('keydown', { key, metaKey: true, bubbles: true, cancelable: true, ...modifiers }));
            select(0, 8);
            key('b');
            key('i');
            assert(view.state.doc.line(1).text === '***sentence***', 'bold and italic compose');
            key('i'); key('b');
            assert(view.state.doc.line(1).text === 'sentence', 'bold and italic toggle off independently');
            key('X', { shiftKey: true });
            assert(view.state.doc.line(1).text === '~~sentence~~', 'strikethrough shortcut updates the source');
            const struck = [...document.querySelector('.cm-line').querySelectorAll('span')].find(el => el.textContent === 'sentence');
            assert(struck && getComputedStyle(struck).textDecorationLine.includes('line-through'), 'strikethrough displays in note text');
            select(4);
            key('ˆ', { altKey: true, code: 'KeyI' });
            assert(view.state.selection.main.empty, 'the Option shortcut no longer expands selection');
            key('I', { shiftKey: true, code: 'KeyI' });
            assert(!view.state.selection.main.empty && view.state.doc.line(1).text === '~~sentence~~', 'syntax selection uses its own shortcut');

            select(view.state.doc.line(3).from, view.state.doc.line(4).to);
            key('&', { shiftKey: true, code: 'Digit7' });
            assert(view.state.doc.line(3).text === '1. first' && view.state.doc.line(4).text === '2. second', 'numbered list shortcut updates selected lines');
            key('*', { shiftKey: true, code: 'Digit8' });
            assert(view.state.doc.line(3).text === '- first' && view.state.doc.line(4).text === '- second', 'bulleted list shortcut changes list type');
            key('P', { shiftKey: true });
            const panel = document.querySelector('#command-panel'), input = document.querySelector('#command-input');
            assert(!panel.hidden, 'the command palette opens over the selection');
            input.value = 'h2'; input.dispatchEvent(new Event('input'));
            assert(panel.querySelectorAll('.command-row').length === 1, 'heading level is searchable');
            key('Enter', { metaKey: false });
            assert(view.state.doc.line(3).text === '## first' && view.state.doc.line(4).text === '## second', 'heading command updates selected lines');

            const codeLine = view.state.doc.line(7);
            select(codeLine.from, codeLine.to);
            key('b'); key('i'); key('X', { shiftKey: true });
            assert(view.state.doc.toString().endsWith(code), 'formatting shortcuts leave JavaScript unchanged');
            return true;
            """#, contentWorld: .page)
    }

    private static func testCodeLanguagePicker(_ app: AppDelegate) async throws {
        _ = try await app.web.callAsyncJavaScript(#"""
            const body = ['# Topic', '', '2. item', '   - child', '',
              '**bold** and _italic_ and `code` and [link](https://example.test)', '', '~~removed~~'];
            const content = [':::inkflit code', ...body, ':::end'].join('\n');
            await window.inkflitNotesOperation({ action: 'replace', id: 'picker', content });
            window.inkflitSelectNote('picker', true);
            const view = document.querySelector('.cm-content').cmTile.root.view;
            const assert = (ok, message) => { if (!ok) throw Error(message); };
            const menu = document.querySelector('#language-menu');
            const input = menu.querySelector('input');
            const open = () => document.querySelector('.block-language').click();
            const options = () => [...menu.querySelectorAll('[role="option"]')];
            const key = (key, modifiers = {}) => document.activeElement.dispatchEvent(
              new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...modifiers }));
            const enterQuery = text => {
              input.select();
              assert(document.execCommand('insertText', false, text), 'the focused search field accepts typing');
            };
            const token = selector => document.querySelector('.cm-code-line .cm-markdown-code-token' + selector);

            assert(!token(''), 'plain code has no Markdown tokens');
            open();
            assert(!menu.hidden && document.activeElement === input, 'opening the picker focuses search');
            enterQuery('not-a-language');
            assert(!options().length && menu.querySelector('[role="status"]').textContent, 'no matches has visible feedback');
            key('Enter');
            assert(!menu.hidden && view.state.doc.toString() === content, 'Enter with no matches leaves the note alone');
            key('Escape');
            assert(menu.hidden && view.hasFocus, 'Escape restores editor focus');

            view.dispatch({ selection: { anchor: view.state.doc.line(2).from } });
            key('l', { metaKey: true });
            assert(menu.hidden, 'the old shortcut no longer opens the picker');
            key('¬', { metaKey: true, altKey: true, code: 'KeyL' });
            assert(menu.hidden, 'the Option shortcut no longer opens the picker');
            key('L', { metaKey: true, shiftKey: true, code: 'KeyL' });
            assert(!menu.hidden && document.activeElement === input, 'the keyboard shortcut also focuses search');
            key('ArrowDown');
            assert(options()[1].getAttribute('aria-selected') === 'true', 'arrow keys move the selection');
            enterQuery('MD');
            assert(options().length === 1 && options()[0].textContent === 'Markdown', 'search matches the md alias case-insensitively');
            key('Enter');
            assert(menu.hidden && view.hasFocus, 'Enter applies the language and restores focus');
            assert(view.state.doc.toString() === content.replace(':::inkflit code', ':::inkflit code markdown'), 'only the language marker changes');

            for (const marker of ['2.', '-']) {
              const item = [...document.querySelectorAll('.cm-markdown-code-token.tok-meta')].find(el => el.textContent === marker);
              assert(item && getComputedStyle(item).color !== getComputedStyle(item.closest('.cm-code-line')).color,
                'Markdown list marker has a distinct color: ' + marker);
            }
            assert(Number(getComputedStyle(token('.tok-heading')).fontWeight) >= 600, 'headings are bold');
            assert(Number(getComputedStyle(token('.tok-strong')).fontWeight) >= 600, 'strong emphasis is bold');
            assert(getComputedStyle(token('.tok-emphasis')).fontStyle === 'italic', 'emphasis is italic');
            const code = token('.tok-monospace');
            assert(getComputedStyle(code).color !== getComputedStyle(code.closest('.cm-code-line')).color, 'inline code has a distinct color');
            assert(getComputedStyle(token('.tok-url')).textDecorationLine.includes('underline'), 'links show an underlined URL');
            assert(getComputedStyle(token('.tok-strikethrough')).textDecorationLine.includes('line-through'), 'GFM strikethrough is visible');
            return true;
            """#, contentWorld: .page)
    }

    private static func testFileIcons(_ app: AppDelegate) async throws {
        _ = try await app.web.callAsyncJavaScript(#"""
            const samples = [
              ['Cover.svg', '.svg', 'image'], ['Report.PDF', '.pdf', 'pdf'],
              ['Notes.docx', '.docx', 'document'], ['Budget.xlsx', '.xlsx', 'spreadsheet'],
              ['Slides.key', '.key', 'presentation'], ['Backup.tar.gz', '.gz', 'archive'],
              ['Song.mp3', '.mp3', 'audio'], ['Recording.mov', '.mov', 'video'],
              ['Script.swift', '.swift', 'code'], ['README', '', 'file'],
              ['Legacy.PDF', '', 'pdf'], ['Unknown.xyz', '.xyz', 'file']
            ];
            const content = samples.map(([name, suffix], index) => {
              const id = '00000000-0000-0000-0000-' + String(index).padStart(12, '0');
              return 'before[' + name + '](../attachments/cGlja2Vy/' + id + suffix + ')after';
            }).join('\n');
            await window.inkflitNotesOperation({ action: 'replace', id: 'picker', content });
            window.inkflitSelectNote('picker');
            const assert = (ok, message) => { if (!ok) throw Error(message); };
            const links = [...document.querySelectorAll('.cm-content .cm-attachment-link')];
            assert(links.length === samples.length, 'each fixture has an inline attachment');
            document.querySelector('#attachments').click();
            const rows = [...document.querySelectorAll('#attachment-panel .attachment-row')];
            assert(rows.length === samples.length, 'each fixture has an attachment list row');
            const masks = samples.map(([name, , type], index) => {
              const selector = '.attachment-icon.attachment-' + type;
              const icon = links[index].querySelector(selector), rowIcon = rows[index].querySelector(selector);
              assert(icon && rowIcon, 'inline and list icons agree for ' + name);
              const outer = links[index].getBoundingClientRect(), glyph = icon.getBoundingClientRect();
              const before = glyph.left - outer.left, after = outer.right - glyph.right;
              assert(before > 1.5 && Math.abs(before - after) < .5, 'balanced inline padding for ' + name);
              const mask = getComputedStyle(icon).webkitMaskImage;
              assert(mask.startsWith('url(') && mask === getComputedStyle(rowIcon).webkitMaskImage, 'icons are visible for ' + name);
              return mask;
            });
            assert(new Set(masks).size === new Set(samples.map(([, , type]) => type)).size, 'all file types have distinct icons');
            return true;
            """#, contentWorld: .page)
    }

    private static func testAttachmentRecovery(_ app: AppDelegate, root: URL, attachment: NoteAttachment, otherFile: URL) async throws {
        fputs("Testing per-note attachment folders and trash restore\n", stderr)
        let files = FileManager.default
        let second = try NoteAttachments.importFile(otherFile, noteID: "picker", in: root)
        _ = try await app.web.callAsyncJavaScript(#"""
            await window.inkflitNotesOperation({ action: 'append', id: 'test', content: '[from another note](../attachments/' + otherPath + ')' });
            await window.inkflitNotesOperation({ action: 'delete', id: 'test' });
            """#, arguments: ["otherPath": second.path], contentWorld: .page)
        let live = NoteFiles.attachmentFolder(root, key: attachment.key)
        try check(!files.fileExists(atPath: live.path), "deleting the note removes its active attachment folder")
        let archived = try NoteAttachments.file(attachment.path, in: root)
        try check(archived.deletingLastPathComponent().pathExtension == "attachments", "references resolve to the archived attachment")
        try check(try NoteAttachments.file(second.path, in: root).deletingLastPathComponent() == NoteFiles.attachmentFolder(root, key: second.key),
                  "deleting one note does not move another note's attachments")
        _ = try await app.web.callAsyncJavaScript("document.querySelector('.delete-notice-undo').click();", contentWorld: .page)
        let undone = await withCheckedContinuation { continuation in
            app.requestFlush { success, _ in continuation.resume(returning: success) }
        }
        try check(undone && (try NoteAttachments.file(attachment.path, in: root)).deletingLastPathComponent() == live,
                  "undo restores the original note's attachment folder")
        _ = try await app.web.callAsyncJavaScript("await window.inkflitNotesOperation({ action: 'delete', id: 'test' });", contentWorld: .page)
        let archive = try NoteAttachments.file(attachment.path, in: root).deletingLastPathComponent()
            .deletingPathExtension().appendingPathExtension("md")
        let legacy = root.appendingPathComponent("trash/\(NoteFiles.noteKey("legacy-empty"))")
        try files.createDirectory(at: legacy, withIntermediateDirectories: true)
        let blankArchives = try ["", " \n\t\u{3000}", String(repeating: " ", count: 9_000)].map { content in
            let url = legacy.appendingPathComponent(NoteFiles.uniqueName())
            try Data(content.utf8).write(to: url)
            return url
        }
        let withAttachment = legacy.appendingPathComponent(NoteFiles.uniqueName(Date(timeIntervalSince1970: 1_700_000_000)))
        try Data().write(to: withAttachment)
        let attachmentArchive = NoteFiles.archivedAttachmentFolder(withAttachment)
        try files.createDirectory(at: attachmentArchive, withIntermediateDirectories: false)
        try Data("retain".utf8).write(to: attachmentArchive.appendingPathComponent("attachment.bin"))
        app.showSettings()
        guard let settings = app.settingsController else { throw Failure.check("missing Settings window") }
        settings.restorePressed()
        guard let browser = settings.testRecoveryBrowser else { throw Failure.check("missing Trash browser") }
        try await waitForPreview(browser)
        try check(browser.testRows.first?.url.resolvingSymlinksInPath() == archive.resolvingSymlinksInPath(), "newest Trash entry is selected")
        let rows = browser.testRows.map { $0.url.lastPathComponent }
        try check(blankArchives.allSatisfy { !rows.contains($0.lastPathComponent) && files.fileExists(atPath: $0.path) },
                  "legacy empty Trash entries without attachments are hidden on screen and retained on disk")
        try check(rows.contains(withAttachment.lastPathComponent), "empty Trash entries with attachments remain recoverable")
        try check(browser.testPreview.contains("before conflict") && browser.testPreview.contains("meeting notes.txt"),
                  "Trash preview includes archived content and attachment names")
        try check(browser.testPreviewWidth >= 350, "the preview fills the right pane")
        browser.testSearch("no-such-trash-note")
        try check(browser.testRows.isEmpty && !browser.testRestoreButton.isEnabled, "an empty search cannot restore")
        browser.testSearch("Cursor test")
        try await waitForPreview(browser)
        browser.testRestoreButton.performClick(nil)
        for _ in 0..<100 {
            let snapshot = try NoteFiles.read(root)
            if let restored = snapshot.notes.first(where: { $0.id == snapshot.selected }),
               restored.id != "test", restored.id != "picker" {
                let key = NoteFiles.noteKey(restored.id)
                try check(restored.content.contains("../attachments/\(key)/\(attachment.filename)") &&
                          restored.content.contains("../attachments/\(key)/\(second.filename)"), "restore rewrites references owned by both notes")
                try check(try Data(contentsOf: NoteAttachments.file("\(key)/\(attachment.filename)", in: root)) == Data("notes".utf8),
                          "restored note owns a copy of its archived file")
                try check(try Data(contentsOf: NoteAttachments.file("\(key)/\(second.filename)", in: root)) == Data("notes".utf8),
                          "restored note owns a copy of the file referenced from another note")
                try check(files.fileExists(atPath: NoteFiles.archivedAttachmentFolder(archive).path), "restore preserves the trash copy")
                let backup = root.appendingPathComponent("backups/\(attachment.key)/previous.md")
                let backupRestored = try NoteAttachments.restore(restored.content, from: backup, noteID: "backup-test", in: root)
                let backupKey = NoteFiles.noteKey("backup-test")
                try check(backupRestored.contains("../attachments/\(backupKey)/\(attachment.filename)"), "backup restore moves its references into the copy")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure.check("Settings restore did not save the restored note")
    }

    private static func waitForPreview(_ browser: RecoveryBrowser) async throws {
        for _ in 0..<100 {
            if browser.testRestoreButton.isEnabled { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure.check("archive preview did not become available")
    }

    private static func testVersionBrowser(_ app: AppDelegate, root: URL) async throws {
        fputs("Testing visual version recovery\n", stderr)
        let file = root.appendingPathComponent("backups/cGlja2Vy/\(NoteFiles.uniqueName())")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = "# Earlier picker note\nLost paragraph\n[Missing.pdf](../attachments/cGlja2Vy/00000000-0000-0000-0000-000000000000.pdf)"
        try Data(old.utf8).write(to: file)
        let before = try NoteFiles.read(root)
        try check(app.settingsController?.window?.isVisible != true, "earlier restore closed Settings")
        app.settingsController = nil
        let trash = try await openRecoveryCommand("restore deleted note from trash", in: app)
        try await waitForPreview(trash)
        try check(trash.testRows.allSatisfy { $0.url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "trash" },
                  "the Trash command opens the appropriate tab")
        trash.window?.performClose(nil)
        try check(app.testRecoveryBrowser == nil, "closing the recovery window releases it")

        let browser = try await openRecoveryCommand("restore previous backup history version", in: app)
        try await waitForPreview(browser)
        try check(browser.testRows.first?.title == "Earlier picker note" && browser.testRows.allSatisfy { $0.noteKey == "cGlja2Vy" },
                  "version browser filters to the current note and shows a readable title")
        try check(browser.testPreview.contains("Lost paragraph") && browser.testPreview.contains(L("recovery.missingAttachment")),
                  "preview shows the archived body and reports missing files")
        browser.testShowAllNotes()
        try check(browser.testRows.contains { $0.noteKey != "cGlja2Vy" }, "history can show versions from other notes")
        browser.testSearch("Lost paragraph")
        try await waitForPreview(browser)
        try check(browser.testRows.count == 1 && (try NoteFiles.read(root)).notes.count == before.notes.count,
                  "search matches archived text and preview has not created a note")
        browser.testRestoreButton.performClick(nil)
        try check(app.testRecoveryBrowser == nil && app.settingsController == nil,
                  "restoring closes the standalone window without opening Settings")
        for _ in 0..<100 {
            let after = try NoteFiles.read(root)
            if after.notes.count > before.notes.count {
                try check(after.notes.first { $0.id == after.selected }?.content == old, "the selected archive was restored as a copy")
                try check(try Data(contentsOf: file) == Data(old.utf8), "restoring preserves the source version")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure.check("version recovery did not save a copy")
    }

    private static func openRecoveryCommand(_ query: String, in app: AppDelegate) async throws -> RecoveryBrowser {
        _ = try await app.web.callAsyncJavaScript(#"""
            window.inkflitSelectNote('picker', true);
            window.focusEditor();
            document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {
              key: 'p', metaKey: true, shiftKey: true, bubbles: true, cancelable: true
            }));
            const panel = document.querySelector('#command-panel'), input = document.querySelector('#command-input');
            if (panel.hidden) throw Error('command palette did not open');
            input.value = query;
            input.dispatchEvent(new Event('input'));
            if (panel.querySelectorAll('.command-row').length !== 1) throw Error('expected a single recovery command');
            input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }));
            return true;
            """#, arguments: ["query": query], contentWorld: .page)
        for _ in 0..<100 {
            if let browser = app.testRecoveryBrowser, let window = browser.window, window.isVisible {
                try check(window.sheetParent == nil && window.styleMask.contains(.closable) && app.settingsController == nil,
                          "recovery opens a standalone window without creating Settings")
                return browser
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure.check("recovery command did not open a window")
    }

    private static func testPreviewZoom(_ preview: ImagePreviewPanel) throws {
        try check(preview.isOpaque && preview.backgroundColor == EditorColorTheme.current.paper,
                  "image preview uses the opaque note background")
        guard let screen = preview.screen ?? NSScreen.main else { throw Failure.check("preview screen unavailable") }
        let image = NSImage(size: NSSize(width: 960, height: 1440), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            return true
        }
        let tall = ImagePreviewPanel(image: image, name: "Portrait fixture", screen: screen)
        let canvas = tall.canvas, fitted = canvas.imageRect
        guard let toolbar = tall.contentView?.subviews.compactMap({ $0 as? NSBox }).first,
              let controls = toolbar.contentView?.subviews.first as? NSStackView else {
            throw Failure.check("preview controls need a dedicated background")
        }
        let buttons = controls.arrangedSubviews.compactMap { $0 as? NSButton }
        try check(toolbar.fillColor == .controlBackgroundColor &&
                  buttons.count == 4 && buttons.allSatisfy { $0.contentTintColor == .labelColor && !$0.frame.isEmpty },
                  "all preview buttons are visible on the light toolbar")
        try check(tall.contentView?.bounds.contains(canvas.frame) == true &&
                  !fitted.isEmpty && canvas.bounds.insetBy(dx: -0.5, dy: -0.5).contains(fitted) &&
                  abs(fitted.width / fitted.height - 2.0 / 3.0) < 0.001, "portrait preview's full extent fits at its original aspect ratio")
        func send(_ key: String, code: UInt16) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: tall.windowNumber, context: nil, characters: key,
                                         charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
            tall.keyDown(with: event)
        }
        send("+", code: 24)
        try check(canvas.imageRect.height > fitted.height, "plus zooms in")
        send("-", code: 27)
        send("-", code: 27)
        try check(canvas.imageRect.height < fitted.height, "minus zooms out")
        canvas.zoomBy(3)
        let zoomed = canvas.imageRect
        func mouse(_ type: NSEvent.EventType, y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: 260, y: y), modifierFlags: [], timestamp: 0,
                               windowNumber: tall.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        canvas.mouseDown(with: mouse(.leftMouseDown, y: 260))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, y: 292))
        canvas.mouseUp(with: mouse(.leftMouseUp, y: 292))
        try check(abs(canvas.imageRect.midY - zoomed.midY - 32) < 0.5, "dragging moves the zoomed image")
        send("0", code: 29)
        try check(canvas.imageRect == fitted, "fit resets zoom and pan")
    }

    private static func testHideAfterSaveFailure(_ app: AppDelegate, root: URL) async throws {
        fputs("Testing hiding while a save fails\n", stderr)
        _ = try await app.web.callAsyncJavaScript(
            "await window.inkflitNotesOperation({ action: 'append', id: 'test', content: 'before conflict' });",
            contentWorld: .page
        )
        let file = NoteFiles.noteURL(root, "test")
        let saved = try Data(contentsOf: file), external = Data("external change".utf8)
        try external.write(to: file, options: .atomic)
        _ = try await app.web.callAsyncJavaScript(#"""
            const view = document.querySelector('.cm-content').cmTile.root.view;
            view.dispatch({ changes: { from: view.state.doc.length, insert: '\nunsaved draft' } });
            """#, contentWorld: .page)
        app.hideWindow()
        for _ in 0..<100 {
            if !app.window.isVisible { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try check(!app.window.isVisible && app.testSaveRetryScheduled, "save failure must allow hiding and retain the retry")
        try check(try Data(contentsOf: file) == external, "hiding must preserve the external change")
        app.showWindow()
        let stillEditing = try await app.web.callAsyncJavaScript(#"""
            const note = JSON.parse(window.exportNotesJSON()).notes.find(note => note.id === 'test');
            return note.content.endsWith('\nunsaved draft') && document.getElementById('save').classList.contains('error');
            """#, contentWorld: .page)
        try check(stillEditing as? Bool == true, "reopening must keep edits and the error visible")
        try saved.write(to: file, options: .atomic)
        let flushed = await withCheckedContinuation { continuation in
            app.requestFlush { success, _ in continuation.resume(returning: success) }
        }
        try check(flushed && (try String(contentsOf: file, encoding: .utf8)).hasSuffix("\nunsaved draft"),
                  "retry must save the retained draft after the conflict is cleared")
    }
}

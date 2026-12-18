import Cocoa

enum RecoverySource: String, CaseIterable {
    case trash, backups

    var title: String { L(self == .trash ? "settings.trash" : "settings.previousVersions") }
    var empty: String { L(self == .trash ? "recovery.emptyTrash" : "recovery.emptyHistory") }
}

struct RecoveryEntry {
    static let fileManager = FileManager.default
    private static let fileKeys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]

    let url: URL
    let noteKey: String
    let date: Date
    let title: String
    let summary: String

    static func list(in root: URL, source: RecoverySource) throws -> [RecoveryEntry] {
        let folder = root.appendingPathComponent(source.rawValue, isDirectory: true)
        guard try NoteFiles.directoryExists(folder) else { return [] }
        var entries: [RecoveryEntry] = []
        let groups = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                         options: .skipsHiddenFiles)
        for group in groups {
            let values = try? group.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            let archives = try fileManager.contentsOfDirectory(at: group, includingPropertiesForKeys: Array(fileKeys),
                                                               options: .skipsHiddenFiles)
            entries += archives.compactMap { entry($0, source: source) }
        }
        return entries.sorted {
            $0.date == $1.date ? $0.url.path > $1.url.path : $0.date > $1.date
        }
    }

    private static func entry(_ fileURL: URL, source: RecoverySource) -> RecoveryEntry? {
        let url = fileURL.standardizedFileURL
        guard url.pathExtension.lowercased() == "md", let values = try? url.resourceValues(forKeys: fileKeys),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        let data = try? excerpt(at: url)
        if source == .trash, let data, let prefix = String(data: data, encoding: .utf8), NoteFiles.isBlank(prefix),
           (data.count == values.fileSize || (try? String(contentsOf: url, encoding: .utf8)).map(NoteFiles.isBlank) == true),
           (try? NoteFiles.hasAttachmentFiles(at: NoteFiles.archivedAttachmentFolder(url))) == false {
            return nil
        }
        let basename = url.deletingPathExtension().lastPathComponent
        let timestamp = basename.split(separator: "-", maxSplits: 1).first.flatMap { Int64($0) }
        let date = timestamp.map { Date(timeIntervalSince1970: Double($0) / 1_000_000) }
            ?? values.contentModificationDate ?? .distantPast
        let sample = data.map { readableContent(maskEnvironmentValues(String(decoding: $0, as: UTF8.self))) } ?? ""
        let lines = sample.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix(":::inkflit ") && $0 != ":::end" }
        let title = lines.first?.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
        return RecoveryEntry(url: url, noteKey: url.deletingLastPathComponent().lastPathComponent,
                             date: date, title: title ?? L("recovery.untitled"),
                             summary: String(lines.dropFirst().joined(separator: " ").prefix(180)))
    }

    private static func excerpt(at url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: 8_192) ?? Data()
    }

    // Recovery reads Markdown directly, before an editor exists. Follow the same
    // page, feature block and Markdown fence boundaries as the editor.
    static func maskEnvironmentValues(_ content: String) -> String {
        if content.hasPrefix(NoteCipher.prefix) { return L("protection.locked") }
        guard content.range(of: "env", options: .caseInsensitive) != nil else { return content }
        var lines = content.components(separatedBy: "\n")
        let header = lines[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let page = header.range(of: #"(?i)^env(?:\s*:.*)?$"#, options: .regularExpression) != nil
        if header.range(of: #"(?i)^code(?:\s+[A-Za-z0-9_+.\-]+)?(?:\s*:.*)?$"#, options: .regularExpression) != nil { return content }
        var masked = page ? IndexSet(integersIn: 1..<lines.count) : IndexSet()
        var closing: String?, environment = false, bodyStart = 0
        for (index, line) in lines.enumerated() {
            if let end = closing {
                if line.range(of: end, options: .regularExpression) != nil {
                    if page && !environment { masked.remove(integersIn: bodyStart..<index) }
                    closing = nil
                } else if environment {
                    masked.insert(index)
                }
            } else if line.range(of: #"^:::inkflit (?:env|code|list|math|sum|avg|count)(?: [A-Za-z0-9_+.\-]+)?\s*$"#, options: .regularExpression) != nil {
                closing = #"^:::end\s*$"#
                environment = line.split(whereSeparator: \.isWhitespace)[1] == "env"
                bodyStart = index + 1
            } else if let marker = line.range(of: #"^\s*(?:`{3,}|~{3,})(?=[^`]*$)"#, options: .regularExpression) {
                let fence = line[marker].trimmingCharacters(in: .whitespaces)
                let info = line[marker.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                closing = #"^\s*"# + String(fence.first!) + "{\(fence.count),}\\s*$"
                environment = info == "env"
                bodyStart = index + 1
            }
        }
        for index in masked {
            let line = lines[index]
            if let prefix = line.range(of: #"^[ \t]*(?:export[ \t]+)?[A-Za-z_][A-Za-z0-9_.\-]*[ \t]*[:=][ \t]*"#, options: .regularExpression),
               prefix.upperBound < line.endIndex {
                lines[index] = String(line[prefix]) + "******"
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func readableContent(_ content: String, references: [NoteAttachments.Reference]? = nil) -> String {
        let result = NSMutableString(string: content)
        for reference in (references ?? NoteAttachments.references(in: content)).reversed() {
            result.replaceCharacters(in: reference.range, with: reference.name)
        }
        return result as String
    }

    func load(in root: URL) throws -> Data {
        // Recheck paths before reading a selection in case files changed while the panel was open.
        let values = try url.resourceValues(forKeys: Self.fileKeys)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard values.isRegularFile == true, values.isSymbolicLink != true, resolved == url.standardizedFileURL,
              resolved.path.hasPrefix(root.path + "/") else { throw CocoaError(.fileReadInvalidFileName) }
        return try Data(contentsOf: resolved)
    }

    func preview(in root: URL) throws -> RecoveryPreview {
        let data = try load(in: root)
        guard let content = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        let display = Self.maskEnvironmentValues(content)
        let references = NoteAttachments.references(in: display)
        var seen = Set<String>()
        let attachments = references.compactMap { reference -> RecoveryPreview.Attachment? in
            guard seen.insert(reference.path).inserted else { return nil }
            let file = try? NoteAttachments.recoveryFile(reference.path, from: url, in: root)
            let image = reference.isImage ? file.flatMap { NoteAttachments.preview($0, maxPixels: 144) } : nil
            return .init(name: reference.name, available: file != nil, thumbnail: image)
        }
        return RecoveryPreview(data: data, content: Self.readableContent(display, references: references), attachments: attachments)
    }
}

struct RecoveryPreview {
    struct Attachment {
        let name: String
        let available: Bool
        let thumbnail: NSImage?
    }

    let data: Data
    let content: String
    let attachments: [Attachment]

    func formatted() -> NSAttributedString {
        let bodyFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let result = NSMutableAttributedString(string: NoteFiles.isBlank(content) ? L("recovery.emptyNote") : content,
                                               attributes: [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
        guard !attachments.isEmpty else { return result }
        result.append(NSAttributedString(string: "\n\n" + L("recovery.attachments") + "\n",
                                        attributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]))
        for item in attachments {
            let font = NSFont.systemFont(ofSize: 12)
            let color = item.available ? NSColor.labelColor : NSColor.secondaryLabelColor
            let line = item.available ? item.name : item.name + " · " + L("recovery.missingAttachment")
            result.append(NSAttributedString(string: "\n" + line + "\n", attributes: [.font: font, .foregroundColor: color]))
            if let image = item.thumbnail {
                let attachment = NSTextAttachment()
                attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
                result.append(NSAttributedString(attachment: attachment))
                result.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            }
        }
        return result
    }
}

final class RecoveryBrowser: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let protectionChanged = Notification.Name("InkflitNoteProtectionChanged")
    var onClose: (() -> Void)?
    private let root: URL
    private let noteKey: String?
    private let restore: (URL, Data) -> Void
    private let search = NSSearchField()
    private let modes = NSSegmentedControl(labels: RecoverySource.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let currentNote = NSButton(checkboxWithTitle: L("recovery.currentNote"), target: nil, action: nil)
    private let table = NSTableView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let previewScroll = NSTextView.scrollableTextView()
    private let restoreButton = NSButton(title: L("recovery.restoreCopy"), target: nil, action: nil)
    private var entries: [RecoveryEntry] = []
    private var visible: [RecoveryEntry] = []
    private var selected: (entry: RecoveryEntry, data: Data)?
    private var listRequest = UUID()
    private var previewRequest = UUID()
    private var listMessage: String?
    private var source: RecoverySource { RecoverySource.allCases[modes.selectedSegment] }
    private var previewView: NSTextView { previewScroll.documentView as! NSTextView }
    private let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Localization.current)
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    init(root: URL, source: RecoverySource, noteID: String?, currentOnly: Bool, standalone: Bool = false,
         restore: @escaping (URL, Data) -> Void) {
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
        self.noteKey = noteID.map(NoteFiles.noteKey)
        self.restore = restore
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        typealias BrowserPanel = BackgroundPanel
        #else
        typealias BrowserPanel = NSPanel
        #endif
        let panel = BrowserPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 516),
                            styleMask: standalone ? [.titled, .closable] : [.titled], backing: .buffered, defer: false)
        super.init(window: panel)
        NotificationCenter.default.addObserver(self, selector: #selector(protectionChanged(_:)), name: Self.protectionChanged, object: nil)
        panel.title = L("recovery.title")
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        panel.delegate = self
        panel.hidesOnDeactivate = false
        #endif
        if standalone {
            panel.delegate = self
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.moveToActiveSpace]
        }
        modes.selectedSegment = RecoverySource.allCases.firstIndex(of: source) ?? 0
        currentNote.state = currentOnly && noteKey != nil ? .on : .off
        configure(panel)
        loadList()
    }

    required init?(coder: NSCoder) { nil }

    private func configure(_ panel: NSPanel) {
        let searchWidth = search.widthAnchor.constraint(equalToConstant: 205)
        searchWidth.isActive = true
        search.placeholderString = L("recovery.search")
        search.setAccessibilityLabel(L("recovery.search"))
        search.delegate = self
        search.sendsSearchStringImmediately = true
        modes.target = self
        modes.action = #selector(changeSource)
        currentNote.target = self
        currentNote.action = #selector(applyFilter)

        let top = NSStackView(views: [modes, currentNote, NSView(), search])
        top.alignment = .centerY
        top.spacing = 12

        let list = NSScrollView()
        list.hasVerticalScroller = true
        list.borderType = .bezelBorder
        list.documentView = table
        table.headerView = nil
        table.rowHeight = 62
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel(L("recovery.list"))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("archive"))
        column.width = 244
        table.addTableColumn(column)
        table.dataSource = self
        table.delegate = self
        let listWidth: CGFloat = 244
        list.widthAnchor.constraint(equalToConstant: listWidth).isActive = true

        titleLabel.font = .boldSystemFont(ofSize: 17)
        titleLabel.lineBreakMode = .byTruncatingTail
        dateLabel.textColor = .secondaryLabelColor
        dateLabel.font = .systemFont(ofSize: 11)
        previewScroll.borderType = .bezelBorder
        previewView.isEditable = false
        previewView.isSelectable = true
        previewView.importsGraphics = false
        previewView.textContainerInset = NSSize(width: 11, height: 12)
        previewView.setAccessibilityLabel(L("recovery.preview"))
        let preview = NSStackView(views: [titleLabel, dateLabel, previewScroll])
        preview.orientation = .vertical
        preview.alignment = .leading
        preview.spacing = 5
        previewScroll.widthAnchor.constraint(equalTo: preview.widthAnchor).isActive = true
        titleLabel.widthAnchor.constraint(equalTo: preview.widthAnchor).isActive = true
        let body = NSStackView(views: [list, preview])
        body.alignment = .top
        body.spacing = 16
        list.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true
        preview.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true
        preview.widthAnchor.constraint(equalTo: body.widthAnchor, constant: -listWidth - body.spacing).isActive = true

        let cancel = NSButton(title: L("app.cancel"), target: self, action: #selector(dismiss))
        cancel.keyEquivalent = "\u{1b}"
        restoreButton.target = self
        restoreButton.action = #selector(restoreSelection)
        restoreButton.bezelStyle = .rounded
        restoreButton.isEnabled = false
        let footer = NSStackView(views: [NSView(), cancel, restoreButton])
        footer.alignment = .centerY
        footer.spacing = 10

        let content = NSStackView(views: [top, body, footer])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        panel.contentView = content
        for view in [top, body, footer] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -36).isActive = true
        }
        body.heightAnchor.constraint(greaterThanOrEqualToConstant: 340).isActive = true
        panel.initialFirstResponder = search
    }

    @objc private func protectionChanged(_ notification: Notification) {
        if let directory = notification.object as? URL, directory.resolvingSymlinksInPath().standardizedFileURL == root { loadList() }
    }

    @objc private func changeSource() { loadList() }

    private func loadList() {
        currentNote.isHidden = source != .backups || noteKey == nil
        let root = root, source = source, request = UUID()
        listRequest = request
        entries = []
        listMessage = L("recovery.loading")
        applyFilter()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try RecoveryEntry.list(in: root, source: source) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.listRequest == request else { return }
                switch result {
                case .success(let entries): self.entries = entries; self.listMessage = nil
                case .failure(let error): self.listMessage = L("recovery.readFailed") + error.localizedDescription
                }
                self.applyFilter()
            }
        }
    }

    func controlTextDidChange(_ notification: Notification) { applyFilter() }

    @objc private func applyFilter() {
        let previous = selected?.entry.url
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = source == .backups && currentNote.state == .on ? noteKey : nil
        visible = entries.filter { entry in
            (scope == nil || entry.noteKey == scope) && (query.isEmpty || entry.title.localizedStandardContains(query)
                                                        || entry.summary.localizedStandardContains(query))
        }
        table.deselectAll(nil)
        table.reloadData()
        guard !visible.isEmpty else {
            showMessage(listMessage ?? (query.isEmpty ? source.empty : L("recovery.noMatches")))
            return
        }
        let row = visible.firstIndex { $0.url == previous } ?? 0
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = visible[row]
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        let summary = NSTextField(labelWithString: item.summary)
        let date = NSTextField(labelWithString: dates.string(from: item.date))
        for label in [title, summary, date] { label.lineBreakMode = .byTruncatingTail }
        for label in [summary, date] {
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
        }
        let stack = NSStackView(views: item.summary.isEmpty ? [title, date] : [title, summary, date])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        let cell = NSTableCellView()
        cell.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -9)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard visible.indices.contains(table.selectedRow) else { return }
        let item = visible[table.selectedRow]
        showMessage(L("recovery.loading"))
        titleLabel.stringValue = item.title
        dateLabel.stringValue = dates.string(from: item.date)
        let request = previewRequest, root = root
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try item.preview(in: root) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.previewRequest == request else { return }
                switch result {
                case .success(let preview):
                    self.previewView.textStorage?.setAttributedString(preview.formatted())
                    self.previewView.scrollRangeToVisible(NSRange(location: 0, length: 0))
                    self.selected = (item, preview.data)
                    self.restoreButton.isEnabled = true
                case .failure(let error):
                    self.showMessage(L("recovery.readFailed") + error.localizedDescription)
                }
            }
        }
    }

    private func showMessage(_ message: String) {
        previewRequest = UUID()
        selected = nil
        restoreButton.isEnabled = false
        titleLabel.stringValue = L("recovery.preview")
        dateLabel.stringValue = ""
        previewView.textStorage?.setAttributedString(NSAttributedString(string: message,
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]))
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    @objc private func dismiss() {
        guard let window else { return }
        if let parent = window.sheetParent { parent.endSheet(window) }
        else { close() }
    }

    @objc private func restoreSelection() {
        guard let selected else { return }
        guard (try? selected.entry.load(in: root)) == selected.data else {
            table.deselectAll(nil)
            showMessage(L("recovery.changed"))
            return
        }
        dismiss()
        restore(selected.entry.url, selected.data)
    }

#if INKFLIT_NATIVE_TEST
    var testRows: [RecoveryEntry] { visible }
    var testPreview: String { previewView.string }
    var testPreviewWidth: CGFloat { previewScroll.frame.width }
    var testRestoreButton: NSButton { restoreButton }
    func testSearch(_ value: String) { search.stringValue = value; applyFilter() }
    func testShowAllNotes() { currentNote.state = .off; applyFilter() }
#endif
}

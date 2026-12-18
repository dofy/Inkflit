import Cocoa

private extension ScriptListing {
    var title: String { localized("") ?? label }
    var subtitle: String {
        if let issue { return L("scripts.issue." + issue.reason.rawValue) }
        return localized(".detail") ?? detail
    }
    private func localized(_ suffix: String) -> String? {
        guard !script.user else { return nil }
        return Localization.catalog["script.builtin." + label + suffix]?[Localization.current]
    }
}

private final class ScriptTable: NSTableView {
    var toggleSelected: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ",
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            if !event.isARepeat { toggleSelected?() }
        } else { super.keyDown(with: event) }
    }
}

private final class ScriptRow: NSTableRowView {
    var failed = false
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if failed { highlight(.systemRed, opacity: 0.06) }
    }
    override func drawSelection(in dirtyRect: NSRect) {
        highlight(failed ? .systemRed : .controlAccentColor, opacity: 0.15)
    }
    private func highlight(_ color: NSColor, opacity: CGFloat) {
        color.withAlphaComponent(opacity).setFill()
        bounds.fill()
        color.setFill()
        NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
    }
}

private final class ScriptSourceBadge: NSView {
    private let tint: NSColor

    init(_ label: NSTextField, tint: NSColor) {
        self.tint = tint
        super.init(frame: .zero)
        label.textColor = tint
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsDisplay = true
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        tint.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }
}

private final class ScriptDetails: NSView {
    var failed = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        (failed ? NSColor.systemRed.withAlphaComponent(0.06) : .controlBackgroundColor).setFill()
        path.fill()
        (failed ? NSColor.systemRed.withAlphaComponent(0.35) : .separatorColor).setStroke()
        path.stroke()
        if failed {
            path.addClip()
            NSColor.systemRed.setFill()
            NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
        }
    }
}

final class TextScriptSettings: NSView, NSTableViewDataSource, NSTableViewDelegate {
    weak var library: TextScriptLibrary?
    private let table = ScriptTable()
    private let card = ScriptDetails()
    private let detail = NSTextView()
    private let summary = NSTextField(labelWithString: "")
    private let filters = NSStackView()
    private var filterButtons = [NSButton]()
    private let reloadButton = NSButton()
    private var reloadWidth: CGFloat = 0
    private let createButton = NSButton()
    private let openButton = NSButton()
    private let retry = NSButton()
    private let deleteButton = NSButton()
    private lazy var detailActions = row([openButton, retry, deleteButton])
    private let finder = NSButton()
    private var rows = [ScriptListing]()
    private var disabled = Set<String>()
    private var available = Set<String>()
    private var descriptionTask: Task<Void, Never>?
    private var requested: ScriptID?
    private var filter = 0
    private var updating = false
    private var selected: ScriptListing? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil }
    private let filterNames = ["scripts.all", "script.source.user", "script.source.bundled", "scripts.failed"]
    private let rowSpacing: CGFloat = 6

    init() {
        super.init(frame: .zero)
        for (index, name) in filterNames.enumerated() {
            let button = NSButton()
            configure(button, name, #selector(applyFilter(_:)))
            button.bezelStyle = .roundRect
            button.setButtonType(.pushOnPushOff)
            button.setContentCompressionResistancePriority(.init(850), for: .horizontal)
            button.tag = index
            if index == 3 { button.contentTintColor = .systemRed }
            filterButtons.append(button)
            filters.addArrangedSubview(button)
            filters.setVisibilityPriority(.mustHold, for: button)
        }
        filters.spacing = 3
        configure(reloadButton, "scripts.reload", #selector(reload), image: "arrow.clockwise")
        reloadWidth = reloadButton.intrinsicContentSize.width
        configure(createButton, "scripts.new", #selector(create), image: "plus", primary: true)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        let tools = row([filters, spacer, reloadButton, createButton])
        for control in [filters, reloadButton, createButton] {
            control.setContentCompressionResistancePriority(.init(850), for: .horizontal)
            tools.setVisibilityPriority(.mustHold, for: control)
        }
        let list = makeTable()
        configure(openButton, "scripts.open", #selector(edit), primary: true)
        configure(retry, "scripts.reload", #selector(reload))
        configure(deleteButton, "scripts.delete", #selector(remove))
        deleteButton.contentTintColor = .systemRed
        makeDetails()
        configure(finder, "scripts.finder", #selector(showDirectory))
        finder.bezelStyle = .inline
        finder.isBordered = false
        finder.contentTintColor = .linkColor
        summary.font = .systemFont(ofSize: 11)
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summary.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = row([summary, finder])
        let content = NSStackView(views: [tools, list, card, footer])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        for view in content.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            card.heightAnchor.constraint(equalToConstant: 132),
            list.heightAnchor.constraint(greaterThanOrEqualToConstant: 120)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = rowSpacing
        return stack
    }

    private func configure(_ button: NSButton, _ key: String, _ action: Selector, image: String? = nil, primary: Bool = false) {
        button.title = L(key)
        button.target = self
        button.action = action
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        button.bezelStyle = .rounded
        button.setAccessibilityLabel(L(key))
        button.toolTip = L(key)
        if let image {
            button.image = NSImage(systemSymbolName: image, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
        }
        if primary { button.bezelColor = .controlAccentColor }
    }

    private func makeTable() -> NSScrollView {
        let titles = ["scripts.name", "scripts.source", "scripts.status", "settings.snippetEnabled"]
        for (i, width) in [250, 75, 102, 60].enumerated() {
            let column = NSTableColumn(identifier: .init(String(i)))
            column.title = L(titles[i])
            column.minWidth = i == 0 ? 120 : CGFloat(width)
            column.width = CGFloat(width)
            column.resizingMask = i == 0 ? .autoresizingMask : []
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.rowHeight = 47
        table.style = .plain
        table.gridStyleMask = .solidHorizontalGridLineMask
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(L("scripts.tab"))
        table.toggleSelected = { [weak self] in
            guard let self, let item = self.selected, item.issue == nil else { return }
            self.library?.setEnabled(self.disabled.contains(item.script.preferenceKey), for: item)
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.documentView = table
        return scroll
    }

    private func makeDetails() {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        detail.isRichText = true
        detail.importsGraphics = false
        detail.isEditable = false
        detail.isSelectable = true
        detail.drawsBackground = false
        detail.isVerticallyResizable = true
        detail.autoresizingMask = [.width]
        detail.textContainer?.widthTracksTextView = true
        detail.textContainer?.lineFragmentPadding = 0
        detail.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        detail.setAccessibilityLabel(L("scripts.details"))
        scroll.documentView = detail
        let stack = NSStackView(views: [scroll, detailActions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    func focusTable() { window?.makeFirstResponder(table) }

    func refresh() {
        let inventory = library?.inventory
        if inventory == nil { requested = nil }
        let all = inventory?.items ?? []
        disabled = library?.preferences.disabled ?? []
        available = Set(inventory?.available(disabled: disabled).map(\.id) ?? [])
        let users = all.filter(\.script.user)
        let bundled = all.filter { !$0.script.user }
        let failed = all.filter { $0.issue != nil }
        let groups = [all, users, bundled, failed]
        if filter == 3 && failed.isEmpty { filter = 0 }
        for (index, button) in filterButtons.enumerated() {
            button.isHidden = index == 3 && failed.isEmpty
            button.title = L(filterNames[index]) + " (\(groups[index].count))"
            button.setAccessibilityLabel(button.title)
            button.state = index == filter ? .on : .off
        }
        let oldRow = max(table.selectedRow, 0)
        let selection = requested ?? selected?.script
        updating = true
        rows = groups[filter].sorted {
            if ($0.issue == nil) != ($1.issue == nil) { return $0.issue != nil }
            if $0.script.user != $1.script.user { return $0.script.user }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        table.reloadData()
        let match = rows.firstIndex { $0.script == selection }
        if match != nil { requested = nil }
        if !rows.isEmpty {
            let index = match ?? min(oldRow, rows.count - 1)
            table.selectRowIndexes([index], byExtendingSelection: false)
            table.scrollRowToVisible(index)
        }
        updating = false
        let unsafe = inventory?.folder.unavailable == true
        summary.stringValue = unsafe ? L("scripts.folderError") : inventory == nil ? L("script.loading") :
            String(format: L("scripts.summary"), bundled.count - bundled.filter { $0.issue != nil }.count,
                   users.count - users.filter { $0.issue != nil }.count, failed.count)
        summary.toolTip = summary.stringValue
        summary.textColor = unsafe ? .systemRed : .secondaryLabelColor
        finder.isEnabled = inventory != nil && !unsafe
        createButton.isEnabled = finder.isEnabled
        showDetails()
    }

    override func layout() {
        // Measure uncompressed controls, including the full reload label even
        // while it is hidden. Never let the compact state change its own threshold.
        let visible = filterButtons.filter { !$0.isHidden }
        let pills = visible.reduce(CGFloat.zero) { $0 + $1.intrinsicContentSize.width }
            + CGFloat(visible.count - 1) * filters.spacing
        let width = bounds.width - 48
        // At minimum size the toolbar has 736 - 168 - 1 - 48 = 519 pt.
        let compact = width <= 519 || pills + createButton.intrinsicContentSize.width + reloadWidth + 3 * rowSpacing > width
        let position: NSControl.ImagePosition = compact ? .imageOnly : .imageLeading
        if reloadButton.imagePosition != position { reloadButton.imagePosition = position }
        super.layout()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = ScriptRow()
        view.failed = rows[row].issue != nil
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let enabled = !disabled.contains(item.script.preferenceKey)
        let field = NSTextField(labelWithString: "")
        field.font = .systemFont(ofSize: 11, weight: .medium)
        field.lineBreakMode = .byTruncatingTail
        switch column?.identifier.rawValue {
        case "0":
            let cell = NSTableCellView()
            let title = NSTextField(labelWithString: item.title)
            title.font = .systemFont(ofSize: 13, weight: .semibold)
            title.lineBreakMode = .byTruncatingTail
            title.maximumNumberOfLines = 1
            title.textColor = enabled ? .labelColor : .secondaryLabelColor
            field.stringValue = ScriptListing.preview(item.subtitle)
            field.maximumNumberOfLines = 1
            field.textColor = item.issue == nil ? .secondaryLabelColor : .systemRed
            cell.textField = title
            cell.toolTip = item.title + "\n" + field.stringValue
            for view in [title, field] {
                cell.addSubview(view)
                view.translatesAutoresizingMaskIntoConstraints = false
                view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 7).isActive = true
                view.trailingAnchor.constraint(equalTo: cell.trailingAnchor).isActive = true
            }
            title.bottomAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
            field.topAnchor.constraint(equalTo: cell.centerYAnchor, constant: 2).isActive = true
            return cell
        case "1":
            field.stringValue = L(item.script.user ? "script.source.user" : "script.source.bundled")
            field.toolTip = field.stringValue
            return centered(ScriptSourceBadge(field, tint: item.script.user ? .controlAccentColor : .secondaryLabelColor))
        case "2":
            if item.issue != nil {
                field.stringValue = "⚠ " + L("scripts.failed")
                field.textColor = .systemRed
            } else if !enabled || !available.contains(item.id) {
                field.stringValue = "○ " + L(enabled ? "scripts.overridden" : "scripts.disabled")
                field.textColor = .secondaryLabelColor
            } else {
                let ready = NSMutableAttributedString(string: "● " + L("scripts.ready"), attributes: [
                    .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 11, weight: .medium)
                ])
                ready.addAttribute(.foregroundColor, value: NSColor.systemGreen, range: NSRange(location: 0, length: 1))
                field.attributedStringValue = ready
            }
        default:
            let control = NSSwitch()
            control.controlSize = .small
            control.target = self
            control.action = #selector(toggle(_:))
            control.identifier = .init(item.id)
            control.isEnabled = item.issue == nil
            control.state = control.isEnabled && enabled ? .on : .off
            control.setAccessibilityLabel(L("settings.snippetEnabled") + " " + item.title)
            return centered(control)
        }
        field.toolTip = field.stringValue
        return centered(field)
    }

    private func centered(_ view: NSView) -> NSView {
        let cell = NSTableCellView()
        cell.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            view.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            view.widthAnchor.constraint(lessThanOrEqualTo: cell.widthAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !updating { showDetails() }
    }

    private func showDescription(_ text: String, title: String, path: String) {
        let content = NSMutableAttributedString(string: path + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor
        ])
        content.append(NSAttributedString(string: title + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor.labelColor
        ]))
        content.append(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor
        ]))
        detail.textStorage?.setAttributedString(content)
    }

    private func showDetails() {
        descriptionTask?.cancel()
        let item = selected
        let user = item?.script.user == true
        let failed = item?.issue != nil
        card.failed = failed
        openButton.isHidden = !user
        deleteButton.isHidden = !user
        retry.isHidden = !failed
        detailActions.isHidden = !user && !failed
        openButton.isEnabled = item?.stamp?.regular == true
        deleteButton.isEnabled = openButton.isEnabled
        if let item {
            let file = "scripts/" + item.script.displayFile
            if let issue = item.issue {
                let line = issue.line.map { " · " + String(format: L("scripts.line"), $0) } ?? ""
                detail.textStorage?.setAttributedString(NSAttributedString(string: file + line + "\n" + item.subtitle,
                    attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                                 .foregroundColor: NSColor.systemRed]))
            } else {
                let path = user ? file : L("scripts.readOnly")
                showDescription(item.subtitle, title: item.title, path: path)
                if user, item.hasLongDetail, let root = library?.inventory?.folder.base {
                    // Keep bounded previews in the inventory even if every file
                    // contains a multi-megabyte description.
                    descriptionTask = Task { [weak self] in
                        let text = await Task.detached {
                            let files = ScriptFiles(notesDirectory: root, resources: root)
                            guard let entry = try? files.entry(item.script), entry.source.version == item.version else {
                                return String?.none
                            }
                            return entry.metadata.description
                        }.value
                        guard !Task.isCancelled, let text, self?.selected?.id == item.id else { return }
                        self?.showDescription(text, title: item.title, path: path)
                    }
                }
            }
            detail.toolTip = file
        } else {
            let message = library?.inventory == nil ? L("script.loading") : L("scripts.empty")
            detail.textStorage?.setAttributedString(NSAttributedString(string: message,
                attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]))
            detail.toolTip = nil
        }
        detail.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    @objc private func toggle(_ sender: NSSwitch) {
        guard let item = rows.first(where: { $0.id == sender.identifier?.rawValue }) else { return }
        library?.setEnabled(sender.state == .on, for: item)
        focusTable()
    }
    @objc private func applyFilter(_ sender: NSButton) { filter = sender.tag; refresh() }
    @objc private func reload() { library?.reload() }

    #if INKFLIT_SETTINGS_PROOF
    var proofDesktop: ProofDesktop?
    var proofRows: [ScriptListing] { rows }
    var proofTable: NSTableView { table }
    var proofDetails: NSTextView { detail }
    var proofFilters: [NSButton] { filterButtons }
    #endif

    private var actions: ScriptActions? {
        guard let folder = library?.inventory?.folder else { return nil }
        #if INKFLIT_SETTINGS_PROOF
        guard let proofDesktop else { NativeDesktop.fail("missing desktop double") }
        return proofDesktop.actions(folder)
        #elseif INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        NativeDesktop.fail("external script operation")
        #else
        return ScriptActions(folder: folder, editor: { url in
            guard NSWorkspace.shared.open(url) else { throw ScriptFailure.launch }
        }, trash: { url in
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }, reveal: { url in
            NSWorkspace.shared.activateFileViewerSelecting([url])
        })
        #endif
    }

    @objc private func create() {
        do {
            try actions?.create(description: L("scripts.template")) { [weak self] script in
                self?.requested = script
                self?.filter = 0
            }
        } catch { report(requested == nil ? "scripts.createError" : "scripts.openError") }
        reload()
    }

    @objc private func edit() {
        guard let item = selected else { return }
        do { try actions?.openEditor(item.script) } catch { report("scripts.openError"); reload() }
    }

    @objc private func showDirectory() {
        do { try actions?.showDirectory() } catch { report("scripts.folderError") }
        reload()
    }

    @objc private func remove() {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE && !INKFLIT_SETTINGS_PROOF
        NativeDesktop.fail("unexpected trash confirmation")
        #else
        guard let item = selected, item.script.user, let actions, let window, window.attachedSheet == nil else { return }
        #if INKFLIT_SETTINGS_PROOF
        guard let proofDesktop else { NativeDesktop.fail("missing confirmation double") }
        let alert = ProofConfirmation(desktop: proofDesktop)
        #else
        let alert = NSAlert()
        #endif
        alert.messageText = L("scripts.confirm")
        alert.informativeText = "scripts/" + item.script.displayFile + "\n" + L("scripts.confirmDetail")
        alert.addButton(withTitle: L("app.cancel"))
        alert.addButton(withTitle: L("scripts.trash")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] result in
            guard let self, actions.folder.base == self.library?.inventory?.folder.base else { return }
            do { try actions.moveToTrash(item.script, confirmed: result == .alertSecondButtonReturn) }
            catch { self.report("scripts.trashError") }
            self.reload()
        }
        #endif
    }

    private func report(_ key: String) {
        #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
        NativeDesktop.fail("unexpected script alert")
        #else
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = L(key)
        alert.beginSheetModal(for: window)
        #endif
    }
}

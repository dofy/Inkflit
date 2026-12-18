import Cocoa

private final class SettingsSidebarRow: NSTableRowView {
    var accent: NSColor = .systemOrange

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        accent.withAlphaComponent(isEmphasized ? 0.24 : 0.16).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
}

final class SettingsSidebar: NSView, NSTableViewDataSource, NSTableViewDelegate {
    struct Item {
        let title: String
        let symbol: String
    }

    var onSelect: ((Int) -> Void)?
    var accent: NSColor = .systemOrange {
        didSet {
            for row in 0..<items.count {
                let rowView = table.rowView(atRow: row, makeIfNecessary: false) as? SettingsSidebarRow
                rowView?.accent = accent
                rowView?.needsDisplay = true
                (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView)?.imageView?.contentTintColor = accent
            }
        }
    }
    var selectedIndex: Int { table.selectedRow }

    private let items: [Item]
    private let table = NSTableView()

    init(items: [Item]) {
        self.items = items
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = EditorColorTheme.current.paper.cgColor

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.backgroundColor = .clear
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 36
        table.intercellSpacing = NSSize(width: 0, height: 4)
        table.allowsEmptySelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(NSTableColumn(identifier: .init("settings-category")))
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(L("settings.title"))

        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 56),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func select(_ row: Int) {
        guard selectedIndex != row else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = SettingsSidebarRow()
        view.accent = accent
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        icon.contentTintColor = accent
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 14, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = item.title
        if item.symbol == "text.badge.plus" && title.intrinsicContentSize.width > 92 {
            title.font = .systemFont(ofSize: 12, weight: .medium)
            title.maximumNumberOfLines = 2
            title.lineBreakMode = .byWordWrapping
            title.preferredMaxLayoutWidth = 92
        }

        let cell = NSTableCellView()
        cell.imageView = icon
        cell.textField = title
        let content = NSStackView(views: [icon, title])
        content.alignment = .centerY
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if selectedIndex >= 0 { onSelect?(selectedIndex) }
    }
}

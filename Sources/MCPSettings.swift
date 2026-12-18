import Cocoa

final class MCPSettings: NSObject {
    private let mcpClient = NSPopUpButton(frame: .zero, pullsDown: false)
    private var mcpClients: [InkflitMCP.Client] = []
    let configuration = NSTextField(wrappingLabelWithString: "")
    private let mcpCopy = NSButton()
    #if INKFLIT_NATIVE_TEST && !INKFLIT_INTERACTIVE
    private var mcpPasteboard = NSPasteboard.withUniqueName()
    #else
    private var mcpPasteboard = NSPasteboard.general
    #endif
    lazy var controls = NSStackView(views: [mcpClient, mcpCopy])

    override init() {
        super.init()
        mcpClient.setAccessibilityLabel(L("mcp.client"))
        mcpClient.target = self
        mcpClient.action = #selector(updateMCPConfiguration)
        NotificationCenter.default.addObserver(self, selector: #selector(detectMCPClients),
                                               name: NSPopUpButton.willPopUpNotification, object: mcpClient)
        mcpCopy.bezelStyle = .rounded
        mcpCopy.imagePosition = .imageOnly
        mcpCopy.target = self
        mcpCopy.action = #selector(copyMCPConfigurationPressed)
        mcpCopy.setAccessibilityLabel(L("mcp.copy"))
        configuration.lineBreakMode = .byCharWrapping
    }

    @objc func detectMCPClients() {
        let codexApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
        setMCPClients(InkflitMCP.Client.installed(in: InkflitMCP.Client.searchDirectories(), codexApp: codexApp))
    }

    private func setMCPClients(_ clients: [InkflitMCP.Client]) {
        guard clients != mcpClients else { return }
        let previous = mcpClient.titleOfSelectedItem
        mcpClients = clients
        mcpClient.removeAllItems()
        mcpClient.addItems(withTitles: clients.map(\.title))
        if let previous {
            mcpClient.selectItem(withTitle: mcpClient.item(withTitle: previous) == nil ? InkflitMCP.Client.json.title : previous)
        }
        updateMCPConfiguration()
    }

    @objc private func updateMCPConfiguration() {
        let index = mcpClient.indexOfSelectedItem
        guard mcpClients.indices.contains(index) else { return }
        let client = mcpClients[index]
        let path = Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
        configuration.stringValue = client.configuration(executable: path)
        mcpCopy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        mcpCopy.toolTip = L("mcp.copy")
    }

    @objc private func copyMCPConfigurationPressed() {
        mcpPasteboard.clearContents()
        if mcpPasteboard.setString(configuration.stringValue, forType: .string) {
            mcpCopy.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
            mcpCopy.toolTip = L("toast.copied")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.mcpCopy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                self?.mcpCopy.toolTip = L("mcp.copy")
            }
        }
    }

    #if INKFLIT_NATIVE_TEST
    func testMCPSettings(page: NSView, in directory: URL, expected: [InkflitMCP.Client], selected: String? = nil) -> Bool {
        guard let path = Bundle.main.executableURL?.path, mcpClient.itemTitles.last == "JSON" else { return false }
        setMCPClients(InkflitMCP.Client.installed(in: [directory]))
        guard mcpClients == expected, mcpClient.itemTitles == expected.map(\.title),
              selected == nil || mcpClient.titleOfSelectedItem == selected else { return false }
        let pasteboard = NSPasteboard.withUniqueName()
        let previous = mcpPasteboard
        mcpPasteboard = pasteboard
        defer { mcpPasteboard = previous; pasteboard.releaseGlobally() }
        for client in expected.reversed() {
            mcpClient.selectItem(withTitle: client.title)
            guard mcpClient.sendAction(mcpClient.action, to: mcpClient.target) else { return false }
            page.window?.contentView?.layoutSubtreeIfNeeded()
            let preview = configuration.stringValue
            mcpCopy.performClick(nil)
            guard !preview.isEmpty, pasteboard.string(forType: .string) == preview,
                  [mcpClient, mcpCopy, configuration].allSatisfy({ $0.isDescendant(of: page) && !$0.bounds.isEmpty })
            else { return false }
            if client == .json {
                guard let object = try? JSONSerialization.jsonObject(with: Data(preview.utf8)) as? [String: Any],
                      let servers = object["mcpServers"] as? [String: [String: Any]],
                      servers["inkflit"]?["command"] as? String == path,
                      servers["inkflit"]?["args"] as? [String] == ["--mcp"] else { return false }
            } else {
                let isCodex = client.title == "Codex"
                let cli = directory.appendingPathComponent(isCodex ? "codex" : "claude").path
                let quotedCLI = "'" + cli.replacingOccurrences(of: "'", with: "'\\''") + "'"
                let registration = isCodex ? "mcp add inkflit" : "mcp add --transport stdio --scope user inkflit"
                let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                guard preview == "\(quotedCLI) \(registration) -- \(quoted) --mcp" else { return false }
            }
        }
        return true
    }
    #endif
}

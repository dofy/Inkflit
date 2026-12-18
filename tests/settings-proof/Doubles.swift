import AppKit

#if !INKFLIT_NATIVE_TEST || INKFLIT_INTERACTIVE || !INKFLIT_SETTINGS_PROOF
#error("Settings proofs require the guarded, non-interactive test target")
#endif

// Keep the real catalog, metadata, file identity checks and settings controls.
// No runner, syntax engine, script child process or desktop integration is linked.
struct ScriptSyntax {
    let syntax: ScriptID
    let digest: String
    let notesDirectory: URL
    func check() -> ScriptIssue? { NativeDesktop.fail("missing syntax double") }
}
struct ScriptDiagnostic: Codable { var isValid: Bool { false } }
struct ScriptException: Error { let forUnlockedNote: ScriptDiagnostic }
enum ScriptProcess {
    static func exchange(_ url: URL, input: Data, cancellation: ScriptCancellation) throws -> Data {
        NativeDesktop.fail("unexpected script process")
    }
}

// The controller builds its other tabs eagerly. Never discover installed clients,
// inspect user configuration, register a shortcut or connect an editor.
// The unused About animation would also link NSWorkspace for Reduce Motion.
final class PaperBoatView: NSView {
    init(tagline: NSTextField) { super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
}
enum InkflitMCP {
    enum Client {}
    static let toolNames: [String] = []
}
final class MCPSettings {
    let controls = NSStackView()
    let configuration = NSTextField(wrappingLabelWithString: "")
    func detectMCPClients() { NativeDesktop.fail("unexpected client discovery") }
    func testMCPSettings(page: NSView, in directory: URL, expected: [InkflitMCP.Client], selected: String?) -> Bool {
        NativeDesktop.fail("unexpected client test")
    }
}
struct EditorTypography {
    static let defaultSize = 14, sizes = 10...32
    static let families: [String] = []
    var family = "", size = defaultSize, systemBody = false, focusWriting = false, attachmentNames = false
}
struct CodeLineNumberPreferences { var enabled = false, relative = false }
enum RecoverySource { case backups, trash }
final class RecoveryBrowser {
    var window: NSWindow?
    var onClose: (() -> Void)?
    init(root: URL, source: RecoverySource, noteID: String?, currentOnly: Bool, restore: (URL, Data) -> Void) {
        NativeDesktop.fail("unexpected recovery browser")
    }
}

// Expand only Darwin's system aliases, never links inside the fixture.
func proofStamp(_ url: URL) -> ScriptStamp? {
    guard url.isFileURL, url.host?.isEmpty != false, !url.path.utf8.contains(0) else { return nil }
    let systemAlias = url.path.hasPrefix("/var/") || url.path.hasPrefix("/tmp/")
    let path = systemAlias ? "/private" + url.path : url.path
    let fd = open(path, O_EVTONLY | O_NOFOLLOW_ANY | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    return try? ScriptStamp.read(fd)
}

final class ProofDesktop {
    let notes: URL
    weak var panel: BackgroundPanel?
    let newFile = "New Script.js"
    var scripts: URL { notes.appendingPathComponent("scripts") }
    var created: URL { scripts.appendingPathComponent(newFile) }
    var removed: URL { notes.appendingPathComponent("simulated-trash") }
    private(set) var calls: [String] = []

    init(notes: URL) { self.notes = notes }

    private func matches(_ reference: URL, _ expected: URL, directory: Bool = false) -> Bool {
        guard let stamp = proofStamp(expected), directory ? stamp.type == S_IFDIR : stamp.regular,
              let path = (reference as NSURL).filePathURL else { return false }
        return proofStamp(path) == stamp
    }

    func actions(_ folder: ScriptFolder) -> ScriptActions {
        guard folder.base == notes else { NativeDesktop.fail("unexpected script root") }
        return ScriptActions(folder: folder, editor: { url in
            guard self.matches(url, self.created) else { NativeDesktop.fail("wrong editor file") }
            self.calls.append("edit")
        }, trash: { url in
            guard self.matches(url, self.created), self.calls.last == "confirm" else {
                NativeDesktop.fail("wrong or unconfirmed removal")
            }
            // Move only this freshly created fixture within its private store.
            try FileManager.default.moveItem(at: self.created, to: self.removed)
            self.calls.append("trash")
        }, reveal: { url in
            guard self.matches(url, self.scripts, directory: true) else { NativeDesktop.fail("wrong reveal directory") }
            self.calls.append("reveal")
        })
    }

    func answer() -> NSApplication.ModalResponse {
        if calls == ["edit", "edit", "reveal"] {
            calls.append("cancel")
            return .alertFirstButtonReturn
        }
        guard calls == ["edit", "edit", "reveal", "cancel"] else { NativeDesktop.fail("unexpected confirmation") }
        calls.append("confirm")
        return .alertSecondButtonReturn
    }
}

// Exercise the page's real button ordering and completion closure without
// constructing an NSAlert or presenting a sheet.
@MainActor final class ProofConfirmation {
    final class Button { var hasDestructiveAction = false }
    let desktop: ProofDesktop
    var messageText = "", informativeText = ""
    private var titles: [String] = []
    private var buttons: [Button] = []
    init(desktop: ProofDesktop) { self.desktop = desktop }
    @discardableResult func addButton(withTitle title: String) -> Button {
        let button = Button()
        buttons.append(button)
        titles.append(title)
        return button
    }
    func beginSheetModal(for window: NSWindow, completionHandler: (NSApplication.ModalResponse) -> Void) {
        guard window === desktop.panel, window.attachedSheet == nil,
              messageText == L("scripts.confirm"),
              informativeText == "scripts/" + desktop.newFile + "\n" + L("scripts.confirmDetail"),
              titles == [L("app.cancel"), L("scripts.trash")],
              buttons.map(\.hasDestructiveAction) == [false, true] else { NativeDesktop.fail("wrong confirmation") }
        completionHandler(desktop.answer())
    }
}

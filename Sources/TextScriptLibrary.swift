import Foundation

/// Shared by Settings, the reload command and the palette. Serialize scans,
/// discard old-store results and sample directory metadata only while needed.
@MainActor
final class TextScriptLibrary {
    let preferences: ScriptPreferences
    private(set) var inventory: ScriptInventory?
    var didChange: (() -> Void)?
    var settingsVisible = false { didSet { updateWatcher() } }
    var paletteVisible = false { didSet { updateWatcher() } }
    private var root: URL?
    private var watcher: Task<Void, Never>?
    private var scan: Task<Void, Never>?
    private var generation = 0
    private var refreshPending = false
    private let load: @Sendable (URL) -> ScriptInventory

    init(defaults: UserDefaults = .standard,
         load: @escaping @Sendable (URL) -> ScriptInventory = { ScriptManager(notesDirectory: $0).inventory() }) {
        preferences = ScriptPreferences(defaults: defaults)
        self.load = load
    }

    func changeRoot(_ url: URL) {
        guard root != url else { return }
        root = url
        generation += 1
        scan?.cancel()
        scan = nil
        refreshPending = false
        inventory = nil
        watcher?.cancel()
        watcher = nil
        didChange?()
        updateWatcher()
    }

    private func updateWatcher() {
        guard settingsVisible || paletteVisible else {
            watcher?.cancel()
            watcher = nil
            return
        }
        guard watcher == nil, let root else { return }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                let folder = await Task.detached(priority: .utility) { ScriptFolder(root) }.value
                guard !Task.isCancelled, let self, self.root == root else { return }
                if self.scan == nil, folder != self.inventory?.folder { await self.refresh() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func reload() {
        if scan != nil { refreshPending = true; return }
        beginScan(force: true)
    }

    func setEnabled(_ enabled: Bool, for item: ScriptListing) {
        guard item.issue == nil, inventory?.items.contains(where: { $0.id == item.id }) == true else { return }
        preferences.setEnabled(enabled, for: item.script)
        didChange?()
    }

    // Never authorize a rerun against the settings cache. Re-read the files
    // and apply current preferences on the main actor after the last await.
    func available(in directory: URL) async -> [ScriptListing] {
        let token = generation
        if let scan { await scan.value }
        guard directory == root, token == generation else { return [] }
        await refresh()
        guard directory == root, token == generation else { return [] }
        return inventory?.available(disabled: preferences.disabled) ?? []
    }

    private func refresh() async {
        if scan == nil { beginScan(force: false) }
        await scan?.value
    }

    private func beginScan(force: Bool) {
        guard let root else { return }
        let token = generation
        scan = Task {
            guard !Task.isCancelled else { return }
            let operation = Task.detached(priority: .userInitiated) { [load] in load(root) }
            let result = await withTaskCancellationHandler { await operation.value } onCancel: { operation.cancel() }
            guard token == generation else { return }
            scan = nil
            let changed = inventory?.folder != result.folder
            inventory = result
            if force || changed { didChange?() }
            if refreshPending {
                refreshPending = false
                reload()
            }
        }
    }
}

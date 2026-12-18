import AppKit

/// One serial writer per note store. Revisions, callbacks and retry timers belong
/// to the main thread. Only immutable snapshots cross to the I/O queue.
final class SaveCoordinator {
    typealias Completion = (Bool, String?) -> Void
    struct Save: Decodable {
        let revision: Int
        let json: String
    }

    var url: URL!
    var requireExisting = false
    var loaded: NoteSnapshot? {
        didSet { if let oldValue, let loaded { didReplace?(oldValue, loaded) } }
    }
    var didReplace: ((NoteSnapshot, NoteSnapshot) -> Void)?
    var report: ((Bool, String?, Int) -> Void)?
    private let files: Bool
    private let isolated: Bool
    private let writer = DispatchQueue(label: "Inkflit.NoteWriter", qos: .userInitiated)
    private var savedRevision = 0
    private var pending: Save?
    private var writing = false
    private var retry: DispatchWorkItem?
    private var retryDelay: TimeInterval = 5
    private var completions: [Completion] = []
    private var acknowledgements: [Int] = []
    private(set) var reloading = false
    private(set) var hasConflict = false
    static let quitRecoveryKey = "quitConflictBackup"
    var hasPending: Bool { pending != nil || reloading }
    var currentRevision: Int { pending?.revision ?? savedRevision }
    var current: NoteSnapshot? { pending.flatMap { try? NoteFiles.decode(Data($0.json.utf8)) } ?? loaded }

    #if INKFLIT_NATIVE_TEST
    var saveTimes: [TimeInterval] = []
    var retryScheduled: Bool { retry != nil && pending != nil }
    #endif

    init(files: Bool, isolated: Bool) {
        self.files = files
        self.isolated = isolated
    }

    /// WebKit already coalesces typing. An explicit flush joins an in-flight
    /// save of the same revision, even if the message reached us first.
    func submit(_ save: Save?, completion: Completion? = nil) {
        guard !reloading else {
            let message = L("error.settingsUnavailable")
            if let save { report?(false, message, save.revision) }
            completion?(false, message)
            return
        }
        enqueue(save, completion: completion)
    }

    private func enqueue(_ save: Save?, completion: Completion?) {
        if let save, save.revision > savedRevision {
            if save.revision > (pending?.revision ?? 0) { pending = save }
            if completion == nil { acknowledgements.append(save.revision) }
        } else if let save, completion == nil {
            report?(true, nil, save.revision)
        }
        guard pending != nil else { completion?(true, nil); return }
        if let completion { completions.append(completion) }
        start()
    }

    private func start() {
        guard !writing, let save = pending else { return }
        cancelRetry()
        writing = true
        let destination = url!, existing = requireExisting, expected = loaded, perNote = files
        let limit = NoteFiles.backupVersionLimit()
        writer.async {
            let result = Result {
                try Self.write(save, to: destination, perNote: perNote, existing: existing,
                               expected: expected, backupLimit: limit)
            }
            // AppKit spins a nested run loop while awaiting a terminateLater
            // reply. The main dispatch queue may still be inside terminate().
            RunLoop.main.perform(inModes: [.common, .modalPanel]) { self.finish(save, result) }
        }
    }

    private static func write(_ save: Save, to url: URL, perNote: Bool, existing: Bool,
                              expected: NoteSnapshot?, backupLimit: Int) throws -> NoteSnapshot? {
        let data = Data(save.json.utf8)
        let present = FileManager.default.fileExists(atPath: url.path)
        if existing && !present {
            throw NSError(domain: "Inkflit", code: 1, userInfo: [NSLocalizedDescriptionKey: L("error.notesFileUnavailableRetry")])
        }
        let root = url.deletingLastPathComponent()
        if !perNote {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            return nil
        }
        let next = try NoteFiles.decode(data)
        if present {
            guard let expected else { throw NoteStorageError.destinationExists }
            try NoteFiles.commit(next, replacing: expected, in: root, backupLimit: backupLimit)
        } else {
            try NoteFiles.create(next, in: root)
        }
        return next
    }

    private func finish(_ save: Save, _ result: Result<NoteSnapshot?, Error>) {
        writing = false
        hasConflict = false
        var message: String?
        switch result {
        case let .success(snapshot):
            if let snapshot {
                loaded = snapshot
                if !isolated && !requireExisting { UserDefaults.standard.set(url.deletingLastPathComponent().path, forKey: "notesDirectory") }
            }
            requireExisting = true
            savedRevision = save.revision
            retryDelay = 5
            #if INKFLIT_NATIVE_TEST
            saveTimes.append(ProcessInfo.processInfo.systemUptime)
            #endif
        case let .failure(error):
            hasConflict = (error as? NoteStorageError) == .outsideChange
            message = L("error.saveFailedDetail") + error.localizedDescription
        }

        // A newer complete snapshot subsumes intermediate revisions. Acknowledge
        // every forced save so deletion and automation callbacks cannot hang.
        let answered = acknowledgements.filter { $0 <= save.revision }
        acknowledgements.removeAll { $0 <= save.revision }
        for revision in Set(answered + [save.revision]).sorted() {
            report?(message == nil, message, revision)
        }
        if pending?.revision != save.revision { start(); return }
        if message == nil { pending = nil }
        else if !reloading { scheduleRetry() }
        let waiting = completions
        completions.removeAll()
        for complete in waiting { complete(message == nil, message) }
    }

    private func cancelRetry() {
        retry?.cancel()
        retry = nil
    }

    private func scheduleRetry() {
        guard retry == nil, pending != nil else { return }
        let task = DispatchWorkItem { [weak self] in self?.start() }
        retry = task
        DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay, execute: task)
        retryDelay = min(retryDelay * 2, 60)
    }

    /// The editor is paused in a WebKit prompt. Only replace its exact saved
    /// revision or a known failed save, never a newer edit still in WebKit.
    func refresh(revision: Int, quitting: Bool, completion: @escaping (Result<NoteSnapshot?, Error>) -> Void) {
        guard files, !writing, !reloading, let base = loaded,
              revision == (pending?.revision ?? savedRevision), pending == nil || hasConflict else {
            completion(quitting ? .failure(NoteStorageError.invalidSnapshot) : .success(nil)); return
        }
        reloading = true
        cancelRetry()
        let root = url.deletingLastPathComponent(), unsaved = pending, limit = NoteFiles.backupVersionLimit()
        writer.async {
            let result = Result { () throws -> (NoteSnapshot, URL?) in
                let disk = try NoteFiles.read(root)
                guard let unsaved else { return (disk, nil) }
                let draft = try NoteFiles.decode(Data(unsaved.json.utf8))
                let merged: NoteSnapshot
                do { merged = try disk.merging(draft, since: base) }
                catch NoteStorageError.outsideChange where quitting {
                    // An overlapping edit remains in the editor on reopen. On
                    // quit it must be durable before AppKit can end the process.
                    return (disk, try NoteFiles.preserveDraft(draft, in: root))
                }
                if merged != disk { try NoteFiles.commit(merged, replacing: disk, in: root, backupLimit: limit) }
                return (merged, nil)
            }
            RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                self.reloading = false
                switch result {
                case let .success((snapshot, recovery)):
                    if let recovery { UserDefaults.standard.set(recovery, forKey: Self.quitRecoveryKey) }
                    self.accept(snapshot, replacing: unsaved)
                    completion(.success(unsaved == nil && snapshot == base ? nil : snapshot))
                case let .failure(error):
                    self.scheduleRetry()
                    completion(.failure(error))
                }
            }
        }
    }

    // The script-result prompt has paused WebKit and drained earlier saves.
    // Both editor and background results go through the same writer. Never put
    // a failed transform in the automatic retry queue.
    func commitScript(_ note: StoredNote, replacing original: StoredNote, revision: Int,
                      root: URL, cancellation: ScriptCancellation, completion: @escaping (Bool) -> Void) {
        guard files, !hasPending, !writing, revision == savedRevision, root == url.deletingLastPathComponent(),
              let expected = loaded, let index = expected.notes.firstIndex(of: original), note.id == original.id else {
            completion(false); return
        }
        var updated = expected
        updated.notes[index] = note
        let next = updated, limit = NoteFiles.backupVersionLimit()
        reloading = true
        writer.async {
            var committed = false
            // Coordinate with file presenters as well as the app's serial queue.
            NSFileCoordinator().coordinate(writingItemAt: NoteFiles.noteURL(root, original.id), options: .forReplacing,
                                           writingItemAt: NoteFiles.index(root), options: .forReplacing, error: nil) { _, _ in
                do {
                    try cancellation.check()
                    let disk = try NoteFiles.read(root)
                    guard disk == expected else { return }
                    if note != original {
                        try NoteFiles.save(next, directory: root, backupLimit: limit, current: disk,
                                           check: cancellation.check)
                    }
                    committed = true
                } catch { return }
            }
            let success = committed
            RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                self.reloading = false
                if success { self.loaded = next }
                completion(success)
            }
        }
    }

    private func accept(_ snapshot: NoteSnapshot, replacing unsaved: Save?) {
        cancelRetry()
        pending = nil
        hasConflict = false
        retryDelay = 5
        if let unsaved { savedRevision = unsaved.revision }
        loaded = snapshot
        requireExisting = true
    }

    /// The editor is paused in the native rebuild prompt for this transaction.
    /// If the store is damaged or has diverged, preserve the unsaved version
    /// separately before accepting the files on disk as the new baseline.
    func rebuild(_ save: Save?, completion: @escaping (Result<NoteSnapshot, Error>) -> Void) {
        guard files, !reloading else { completion(.failure(NoteStorageError.invalidSnapshot)); return }
        reloading = true
        enqueue(save) { [self] _, _ in
            let root = url.deletingLastPathComponent()
            let unsaved = pending
            writer.async {
                let result = Result {
                    if let unsaved {
                        let draft = try NoteFiles.decode(Data(unsaved.json.utf8))
                        try NoteFiles.preserveDraft(draft, in: root)
                    }
                    return try NoteFiles.rebuildIndex(root)
                }
                RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                    self.reloading = false
                    switch result {
                    case let .success(snapshot):
                        self.accept(snapshot, replacing: unsaved)
                        if !self.isolated { UserDefaults.standard.set(root.path, forKey: "notesDirectory") }
                    case .failure: self.scheduleRetry()
                    }
                    completion(result)
                }
            }
        }
    }
}

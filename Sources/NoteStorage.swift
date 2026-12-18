import Foundation

enum NoteStorageError: LocalizedError, Equatable {
    case destinationExists
    case invalidSnapshot
    case outsideChange, invalidScripts, rollback, rootUnavailable
    case unsafeScript(String)
    var errorDescription: String? {
        switch self {
        case .destinationExists: return L("error.destinationExists")
        case .invalidSnapshot: return L("error.storageUnchanged")
        case .invalidScripts: return L("scripts.migration")
        case .rootUnavailable: return L("scripts.rootUnavailable")
        case .unsafeScript(let path):
            if path == "scripts/" { return L("scripts.unsafeFolder") }
            return String(format: L("scripts.unsafeItem"), path)
        case .rollback: return L("scripts.rollback")
        case .outsideChange: return L("error.notesChangedOutside")
        }
    }
}

// Each note is a UTF-8 Markdown file. The index holds only ordering and metadata.
struct StoredNote: Codable, Equatable {
    var id: String
    var content: String
    // Missing for notes saved before creation times were recorded.
    var created: String? = nil
    var updated: String

    // Canonically equivalent strings can have different UTF-16 offsets. Never
    // treat a normalization-only edit as the same snapshot or skip saving it.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.updated == rhs.updated && lhs.created == rhs.created &&
            lhs.content.utf8.elementsEqual(rhs.content.utf8)
    }
}
struct NoteSnapshot: Codable, Equatable {
    var notes: [StoredNote]
    var selected: String
    func validate() throws {
        let ids = notes.map(\.id)
        guard !notes.isEmpty, ids.allSatisfy({ !$0.isEmpty }), Set(ids).count == ids.count, ids.contains(selected) else { throw NoteStorageError.invalidSnapshot }
    }

    /// Replay changes made since the last successful save on top of the latest
    /// files. Never infer a winner from timestamps (or resurrect a deleted note).
    func merging(_ local: NoteSnapshot, since base: NoteSnapshot) throws -> NoteSnapshot {
        let original = Dictionary(uniqueKeysWithValues: base.notes.map { ($0.id, $0) })
        let edits = Dictionary(uniqueKeysWithValues: local.notes.map { ($0.id, $0) })
        var result = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        for id in Set(original.keys).union(edits.keys) where edits[id] != original[id] {
            guard result[id] == original[id] || result[id] == edits[id] else { throw NoteStorageError.outsideChange }
            result[id] = edits[id]
        }

        // Keep an unambiguous reorder, and insert new local notes next to their
        // following neighbor. Independent appends keep both new notes.
        let common = Set(original.keys).intersection(result.keys)
        let previous = base.notes.map(\.id).filter(common.contains)
        let existing = notes.map(\.id).filter(common.contains)
        let requested = local.notes.map(\.id).filter(common.contains)
        var order = notes.map(\.id).filter { result[$0] != nil }
        if requested != existing && requested != previous {
            guard existing == previous else { throw NoteStorageError.outsideChange }
            for (index, id) in zip(order.indices.filter({ common.contains(order[$0]) }), requested) { order[index] = id }
        }
        let onDisk = Set(order)
        var insertions = [String: [String]](), additions = [String]()
        for note in local.notes where result[note.id] != nil {
            if !onDisk.contains(note.id) { additions.append(note.id) }
            else if !additions.isEmpty { insertions[note.id] = additions; additions = [] }
        }
        order = order.flatMap { (insertions[$0] ?? []) + [$0] } + additions
        let preferred = local.selected == base.selected ? selected : local.selected
        guard let selection = [preferred, selected, local.selected].first(where: { result[$0] != nil }) ?? order.first else {
            throw NoteStorageError.outsideChange
        }
        let merged = NoteSnapshot(notes: order.compactMap { result[$0] }, selected: selection)
        try merged.validate()
        return merged
    }
}
/// A user snippet: typing @trigger offers `content`. Rows may share a trigger,
/// like macOS text replacements; `content` can span lines and use {date}-style
/// placeholders. Stored in snippets.json next to the notes.
struct UserSnippet: Codable, Equatable {
    var trigger: String
    var content: String
    var enabled: Bool? = nil
    /// Starts with a lowercase letter, then lowercase letters, digits or "-".
    static func isValidTrigger(_ trigger: String) -> Bool { trigger.range(of: #"^[a-z][a-z0-9-]*$"#, options: .regularExpression) != nil }
}
private struct SnippetFile: Codable { var version = 1; var snippets: [UserSnippet] }
private struct NoteIndex: Codable {
    struct Entry: Codable, Equatable { var id: String; var created: String?; var updated: String }
    var version = 1
    var notes: [Entry]
    var selected: String
    var saveID: UUID?

    init(snapshot: NoteSnapshot, saveID: UUID? = nil) {
        notes = snapshot.notes.map { Entry(id: $0.id, created: $0.created, updated: $0.updated) }
        selected = snapshot.selected
        self.saveID = saveID
    }

    func matches(_ snapshot: NoteSnapshot) -> Bool {
        version == 1 && selected == snapshot.selected && notes == NoteIndex(snapshot: snapshot).notes
    }
}

private struct NoteSave: Codable {
    struct Body: Codable {
        let id: String
        let before: String?
        let after: String
    }
    struct Deletion: Codable {
        let note: StoredNote
        let archiveID: UUID
        let moveAttachments: Bool?

        var shouldArchive: Bool { moveAttachments == true || !NoteFiles.isBlank(note.content) }
    }
    let beforeIndex: Data
    let afterIndex: Data
    let bodies: [Body]
    let deletions: [Deletion]
    let date: Date
}

enum NoteFiles {
    static let backupInterval: TimeInterval = 300
    /// Versions kept per note until the user picks another limit in Settings → Data.
    static let defaultBackupLimit = 12
    static func backupVersionLimit(_ defaults: UserDefaults = .standard) -> Int {
        max(-1, defaults.object(forKey: "backupVersionLimit") == nil ? defaultBackupLimit : defaults.integer(forKey: "backupVersionLimit"))
    }
    static var onRecoveryConflict: ((URL) -> Void)?
    static var lastBackup: [String: Date] = [:]
    static let files = FileManager.default
    static func index(_ directory: URL) -> URL { directory.appendingPathComponent("index.json") }
    static func snippetsURL(_ directory: URL) -> URL { directory.appendingPathComponent("snippets.json") }
    static func attachmentsURL(_ directory: URL) -> URL { directory.appendingPathComponent("attachments", isDirectory: true) }
    /// User snippets, or none when the file does not exist yet.
    static func readSnippets(_ directory: URL) throws -> [UserSnippet] {
        let url = snippetsURL(directory)
        guard files.fileExists(atPath: url.path) else { return [] }
        let file = try JSONDecoder().decode(SnippetFile.self, from: Data(contentsOf: url))
        guard file.version == 1 else { throw NoteStorageError.invalidSnapshot }
        return file.snippets
    }
    static func writeSnippets(_ snippets: [UserSnippet], to directory: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(SnippetFile(snippets: snippets)).write(to: snippetsURL(directory), options: .atomic)
    }
    static func noteKey(_ id: String) -> String {
        // UUID ids are normal, but encode arbitrary ids without allowing path traversal.
        Data(id.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
    }
    static func filename(_ id: String) -> String { noteKey(id) + ".md" }
    static func attachmentFolder(_ root: URL, key: String) -> URL {
        attachmentsURL(root).appendingPathComponent(key, isDirectory: true)
    }
    static func isBlank(_ content: String) -> Bool {
        content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    static func hasAttachmentFiles(at folder: URL) throws -> Bool {
        try directoryExists(folder) && !files.contentsOfDirectory(atPath: folder.path).isEmpty
    }
    static func archivedAttachmentFolder(_ archive: URL) -> URL {
        archive.deletingPathExtension().appendingPathExtension("attachments")
    }
    static func directoryExists(_ directory: URL) throws -> Bool {
        do {
            let attributes = try files.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }
    static func archivedAttachmentFolders(_ root: URL, key: String) throws -> [URL] {
        let trash = root.appendingPathComponent("trash", isDirectory: true)
        let folder = trash.appendingPathComponent(key, isDirectory: true)
        guard try directoryExists(trash), try directoryExists(folder) else { return [] }
        return try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "attachments" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    private static func restoreAttachmentFolder(_ root: URL, id: String) throws {
        let key = noteKey(id), folder = attachmentFolder(root, key: key)
        let base = attachmentsURL(root)
        if try directoryExists(base), try directoryExists(folder) { return }
        guard let archive = try archivedAttachmentFolders(root, key: key).first,
              try directoryExists(archive) else { return }
        try files.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stage = base.appendingPathComponent(".inkflit-restore-\(UUID())")
        defer { try? files.removeItem(at: stage) }
        try files.copyItem(at: archive, to: stage)
        try files.moveItem(at: stage, to: folder)
    }
    static func noteURL(_ directory: URL, _ id: String) -> URL { directory.appendingPathComponent("notes", isDirectory: true).appendingPathComponent(filename(id)) }
    static func decode(_ data: Data) throws -> NoteSnapshot {
        let snapshot = try JSONDecoder().decode(NoteSnapshot.self, from: data)
        try snapshot.validate(); return snapshot
    }
    static func read(_ directory: URL) throws -> NoteSnapshot {
        try NoteProtection.recover(in: directory)
        try recoverSave(in: directory)
        let index = try JSONDecoder().decode(NoteIndex.self, from: Data(contentsOf: index(directory)))
        guard index.version == 1 else { throw NoteStorageError.invalidSnapshot }
        let notes = try index.notes.map { entry in
            StoredNote(id: entry.id, content: try String(contentsOf: noteURL(directory, entry.id), encoding: .utf8), created: entry.created, updated: entry.updated)
        }
        let snapshot = NoteSnapshot(notes: notes, selected: index.selected)
        try snapshot.validate(); return snapshot
    }
    static func prepare(_ root: URL) throws {
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in ["notes", "backups", "trash"] { try files.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    }
    static func writeIndex(_ snapshot: NoteSnapshot, root: URL) throws {
        let data = try JSONEncoder().encode(NoteIndex(snapshot: snapshot))
        try data.write(to: index(root), options: .atomic)
    }
    static func create(_ snapshot: NoteSnapshot, in directory: URL, migratingFrom source: URL? = nil,
                       beforeIndex: () throws -> Void = {}, afterInstall: (URL) -> Void = { _ in }) throws {
        if let source { try NoteMigration.checkDestination(directory, from: source, requiresSource: false) }
        try snapshot.validate()
        try NoteMigration.prepareDestination(directory)
        for name in ["notes", "backups", "trash", "index.json"] where files.fileExists(atPath: directory.appendingPathComponent(name).path) { throw NoteStorageError.destinationExists }
        let stage = directory.appendingPathComponent(".inkflit-prepare-\(UUID().uuidString)", isDirectory: true)
        var migration = try NoteMigration(from: source, stage: stage, destination: directory, createStage: true)
        try migration.prepareAndInstall(beforeIndex: beforeIndex, afterInstall: { afterInstall(stage) }) {
            try prepare(stage)
            if let source, files.fileExists(atPath: snippetsURL(source).path) {
                try files.copyItem(at: snippetsURL(source), to: snippetsURL(stage))
            }
            for note in snapshot.notes { try Data(note.content.utf8).write(to: stage.appendingPathComponent("notes").appendingPathComponent(filename(note.id)), options: .withoutOverwriting) }
            try writeIndex(snapshot, root: stage)
            guard try read(stage) == snapshot else { throw NoteStorageError.invalidSnapshot }
        }
    }
    static func copy(_ snapshot: NoteSnapshot, from source: URL, to destination: URL,
                     beforeIndex: () throws -> Void = {}, afterInstall: (URL) -> Void = { _ in }) throws {
        try NoteMigration.checkDestination(destination, from: source)
        guard try read(source) == snapshot else { throw NoteStorageError.invalidSnapshot }
        try NoteMigration.prepareDestination(destination)
        let hasAttachments = files.fileExists(atPath: attachmentsURL(source).path)
        if hasAttachments && (try? files.attributesOfItem(atPath: attachmentsURL(destination).path)) != nil {
            throw NoteStorageError.destinationExists
        }
        let stage = destination.appendingPathComponent(".inkflit-copy-\(UUID().uuidString)", isDirectory: true)
        var migration = try NoteMigration(from: source, stage: stage, destination: destination, createStage: true)
        try migration.prepareAndInstall(beforeIndex: beforeIndex, afterInstall: { afterInstall(stage) }) {
            for name in ["notes", "backups", "trash", "index.json"] { try files.copyItem(at: source.appendingPathComponent(name), to: stage.appendingPathComponent(name)) }
            if files.fileExists(atPath: snippetsURL(source).path) { try files.copyItem(at: snippetsURL(source), to: snippetsURL(stage)) }
            if hasAttachments { try files.copyItem(at: attachmentsURL(source), to: attachmentsURL(stage)) }
            for name in try files.contentsOfDirectory(atPath: source.path) where name.hasPrefix("index-before-rebuild-") && name.hasSuffix(".json") {
                try files.copyItem(at: source.appendingPathComponent(name), to: stage.appendingPathComponent(name))
            }
            guard try read(stage) == snapshot else { throw NoteStorageError.invalidSnapshot }
        }
    }
    /// Use the same private conflict format as crash recovery. NoteProtection
    /// also transforms these body fields when a note is later encrypted.
    @discardableResult
    static func preserveDraft(_ snapshot: NoteSnapshot, in root: URL) throws -> URL {
        struct Draft: Encodable {
            var index: NoteIndex
            var bodies: [NoteSave.Body]
        }
        try snapshot.validate()
        let draft = Draft(index: NoteIndex(snapshot: snapshot),
                          bodies: snapshot.notes.map { .init(id: $0.id, before: nil, after: $0.content) })
        let backup = root.appendingPathComponent("inkflit-save-conflict-\(UUID().uuidString).json")
        try installNewFile(JSONEncoder().encode(draft), at: backup, privateRecord: true)
        onRecoveryConflict?(backup)
        return backup
    }

    static func rebuildIndex(_ directory: URL) throws -> NoteSnapshot {
        try NoteProtection.recover(in: directory)
        try recoverSave(in: directory)
        let root = directory, folder = root.appendingPathComponent("notes", isDirectory: true)
        let entries = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]).filter { $0.pathExtension == "md" }
        let dated = try entries.map { url -> (StoredNote, Date) in
            let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values.isRegularFile == true else { throw NoteStorageError.invalidSnapshot }
            var encoded = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "-", with: "+")
            encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
            guard let data = Data(base64Encoded: encoded), let id = String(data: data, encoding: .utf8), filename(id) == url.lastPathComponent else { throw NoteStorageError.invalidSnapshot }
            let date = values.contentModificationDate ?? Date(timeIntervalSince1970: 0)
            return (StoredNote(id: id, content: try String(contentsOf: url, encoding: .utf8), updated: ISO8601DateFormatter().string(from: date)), date)
        }.sorted { $0.1 < $1.1 }
        guard let first = dated.last else { throw NoteStorageError.invalidSnapshot }
        let snapshot = NoteSnapshot(notes: dated.map(\.0), selected: first.0.id)
        try snapshot.validate()
        let original = index(directory)
        if files.fileExists(atPath: original.path) {
            let copy = root.appendingPathComponent("\(indexArchivePrefix)\(archiveStamp.string(from: Date()))-\(UUID().uuidString).json")
            try files.copyItem(at: original, to: copy)
        }
        try writeIndex(snapshot, root: root)
        guard try read(directory) == snapshot else { throw NoteStorageError.invalidSnapshot }
        pruneIndexArchives(root)
        return snapshot
    }
    /// The index from before each rebuild is kept in case the rebuild went
    /// wrong; only the newest few are needed.
    static let indexArchivePrefix = "index-before-rebuild-", keptIndexArchives = 3
    private static let archiveStamp: DateFormatter = {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyyMMdd-HHmmss"; return formatter
    }()
    /// Names carry the time, so they sort oldest first; names from before
    /// the time was added (a bare UUID) count as the oldest.
    static func pruneIndexArchives(_ root: URL) {
        guard let names = try? files.contentsOfDirectory(atPath: root.path) else { return }
        let archives = names.filter { $0.hasPrefix(indexArchivePrefix) && $0.hasSuffix(".json") }.sorted { name, other in
            let dated = { (value: String) in value.dropFirst(indexArchivePrefix.count).range(of: #"^\d{8}-\d{6}-"#, options: .regularExpression) != nil }
            return dated(name) == dated(other) ? name < other : !dated(name)
        }
        for name in archives.dropLast(keptIndexArchives) { try? files.removeItem(at: root.appendingPathComponent(name)) }
    }
    static func uniqueName(_ date: Date = Date()) -> String { "\(Int64(date.timeIntervalSince1970 * 1_000_000))-\(UUID().uuidString).md" }
    private static func saveRecord(_ root: URL) -> URL {
        root.appendingPathComponent(".inkflit-save.json")
    }
    private static func archiveURL(_ root: URL, _ deletion: NoteSave.Deletion, date: Date) -> URL {
        let filename = "\(Int64(date.timeIntervalSince1970 * 1_000_000))-\(deletion.archiveID.uuidString).md"
        return root.appendingPathComponent("trash")
            .appendingPathComponent(noteKey(deletion.note.id))
            .appendingPathComponent(filename)
    }
    private static func bodyData(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }
    static func installNewFile(_ data: Data, at url: URL, privateRecord: Bool = false) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".inkflit-write-\(UUID())")
        defer { try? files.removeItem(at: temporary) }
        // The save record may contain previous note bodies. Set the mode
        // before writing so those bytes stay private in shared directories.
        if privateRecord {
            guard files.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temporary.path])
            }
            try data.write(to: temporary)
        } else {
            try data.write(to: temporary, options: .withoutOverwriting)
        }
        try files.moveItem(at: temporary, to: url)
    }
    // The atomic index replacement commits the save. Until then, the record
    // can restore old bodies even after the process exits between file writes.
    private static func recoverSave(in root: URL) throws {
        let record = saveRecord(root)
        guard let data = try bodyData(record) else { return }
        func quarantine() throws {
            let backup = root.appendingPathComponent("inkflit-save-conflict-\(UUID().uuidString).json")
            try files.moveItem(at: record, to: backup)
            onRecoveryConflict?(backup)
        }
        let save: NoteSave
        do { save = try JSONDecoder().decode(NoteSave.self, from: data) }
        catch { try quarantine(); return }
        let currentIndex = try Data(contentsOf: index(root))
        if currentIndex == save.beforeIndex {
            // Validate all bodies before rolling back any: an outside edit must
            // leave the entire current store intact for manual reconciliation.
            for body in save.bodies {
                let current = try bodyData(noteURL(root, body.id))
                if current != body.before.map({ Data($0.utf8) }) && current != Data(body.after.utf8) {
                    try quarantine(); return
                }
            }
            for deletion in save.deletions where deletion.moveAttachments == true {
                let archive = archiveURL(root, deletion, date: save.date)
                _ = try directoryExists(attachmentsURL(root))
                _ = try directoryExists(root.appendingPathComponent("trash", isDirectory: true))
                _ = try directoryExists(archive.deletingLastPathComponent())
                let live = try directoryExists(attachmentFolder(root, key: noteKey(deletion.note.id)))
                let archived = try directoryExists(archivedAttachmentFolder(archive))
                if live == archived { try quarantine(); return }
            }
            for deletion in save.deletions where deletion.moveAttachments == true {
                let archive = archiveURL(root, deletion, date: save.date)
                let folder = archivedAttachmentFolder(archive)
                guard try directoryExists(folder) else { continue }
                try files.createDirectory(at: attachmentsURL(root), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try files.moveItem(at: folder, to: attachmentFolder(root, key: noteKey(deletion.note.id)))
            }
            for body in save.bodies.reversed() {
                let url = noteURL(root, body.id), before = body.before.map { Data($0.utf8) }
                let current = try bodyData(url)
                if current == before { continue }
                guard current == Data(body.after.utf8) else { throw NoteStorageError.outsideChange }
                if let before { try before.write(to: url, options: .atomic) }
                else { try files.removeItem(at: url) }
            }
            for deletion in save.deletions {
                let url = archiveURL(root, deletion, date: save.date)
                if try bodyData(url) == Data(deletion.note.content.utf8) { try files.removeItem(at: url) }
            }
        } else if currentIndex == save.afterIndex {
            for deletion in save.deletions {
                let url = noteURL(root, deletion.note.id)
                // Leave an externally changed file alone even when it is no
                // longer in the index.
                if (try? bodyData(url)) == Data(deletion.note.content.utf8) { try? files.removeItem(at: url) }
            }
        } else { try quarantine(); return }
        try files.removeItem(at: record)
    }
    /// Navigation never writes bodies. Compare the index with the last known
    /// order and metadata, leaving any outside body edits for the next full check.
    static func commit(_ next: NoteSnapshot, replacing expected: NoteSnapshot, in root: URL, backupLimit: Int) throws {
        let oldIDs = expected.notes.map(\.id)
        if next.notes.count == oldIDs.count && (next.selected != expected.selected || next.notes.map(\.id) != oldIDs) {
            let previous = Dictionary(uniqueKeysWithValues: zip(oldIDs, expected.notes))
            if next.notes.allSatisfy({ previous[$0.id] == $0 }) {
                try next.validate()
                try NoteProtection.recover(in: root)
                try recoverSave(in: root)
                let url = index(root), before = try Data(contentsOf: url)
                let disk = try JSONDecoder().decode(NoteIndex.self, from: before)
                guard disk.matches(expected) else { throw NoteStorageError.outsideChange }
                let data = try JSONEncoder().encode(NoteIndex(snapshot: next, saveID: UUID()))
                guard try Data(contentsOf: url) == before else { throw NoteStorageError.outsideChange }
                try data.write(to: url, options: .atomic)
                return
            }
        }
        let current = try read(root)
        guard current == expected else { throw NoteStorageError.outsideChange }
        try save(next, directory: root, backupLimit: backupLimit, current: current)
    }

    /// `current` is the store as just read by the caller (to detect outside
    /// changes), so it is not read a second time.
    static func save(_ snapshot: NoteSnapshot, directory: URL, backupLimit: Int, now: Date = Date(),
                     current: NoteSnapshot? = nil, check: () throws -> Void = {}) throws {
        try snapshot.validate()
        let root = directory
        try NoteProtection.recover(in: root)
        try recoverSave(in: root)
        let old = try current ?? read(root)
        let oldByID = Dictionary(uniqueKeysWithValues: old.notes.map { ($0.id, $0) })
        // Only the authenticated protection transaction may remove encryption.
        for note in snapshot.notes where oldByID[note.id]?.content.hasPrefix(NoteCipher.prefix) == true {
            guard note.content.hasPrefix(NoteCipher.prefix) else { throw NoteStorageError.invalidSnapshot }
        }
        let newIDs = Set(snapshot.notes.map(\.id))
        let beforeIndex = try Data(contentsOf: index(root))
        // Another writer can add a note while we read the Markdown bodies.
        // The index we are about to replace must still describe that same read.
        guard try JSONDecoder().decode(NoteIndex.self, from: beforeIndex).matches(old) else { throw NoteStorageError.outsideChange }
        let afterIndex = try JSONEncoder().encode(NoteIndex(snapshot: snapshot, saveID: UUID()))
        let deletions = try old.notes.filter { !newIDs.contains($0.id) }.map { note in
            let folder = attachmentFolder(root, key: noteKey(note.id))
            let move = try directoryExists(attachmentsURL(root))
                && (isBlank(note.content) ? hasAttachmentFiles(at: folder) : directoryExists(folder))
            return NoteSave.Deletion(note: note, archiveID: UUID(), moveAttachments: move ? true : nil)
        }
        var bodies: [NoteSave.Body] = []
        for note in snapshot.notes {
            let url = noteURL(directory, note.id)
            let previous = oldByID[note.id]?.content
            if previous == nil { try restoreAttachmentFolder(root, id: note.id) }
            if previous?.utf8.elementsEqual(note.content.utf8) == true { continue }
            if previous == nil, let existing = try bodyData(url) {
                guard existing == Data(note.content.utf8) else { throw NoteStorageError.destinationExists }
                continue
            }
            bodies.append(.init(id: note.id, before: previous, after: note.content))
        }
        // Prepare retained backups before modifying indexed files.
        try check()
        for body in bodies {
            guard let previous = body.before else { continue }
            let key = root.path + "/" + body.id
            if backupLimit != 0 && now.timeIntervalSince(lastBackup[key] ?? .distantPast) >= backupInterval {
                let folder = root.appendingPathComponent("backups").appendingPathComponent(String(filename(body.id).dropLast(3)))
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(previous.utf8).write(to: folder.appendingPathComponent(uniqueName(now)), options: .withoutOverwriting)
                lastBackup[key] = now
                if backupLimit > 0 {
                    let versions = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
                    for version in versions.dropFirst(backupLimit) { try files.removeItem(at: version) }
                }
            }
        }
        // Selection and ordering changes only need the atomic index write.
        if bodies.isEmpty && deletions.isEmpty {
            guard try Data(contentsOf: index(root)) == beforeIndex else { throw NoteStorageError.outsideChange }
            try afterIndex.write(to: index(root), options: .atomic)
            return
        }
        let save = NoteSave(beforeIndex: beforeIndex, afterIndex: afterIndex, bodies: bodies, deletions: deletions, date: now)
        try check()
        try installNewFile(JSONEncoder().encode(save), at: saveRecord(root), privateRecord: true)
        do {
            for deletion in deletions {
                guard try bodyData(noteURL(root, deletion.note.id)) == Data(deletion.note.content.utf8) else { throw NoteStorageError.outsideChange }
                guard deletion.shouldArchive else { continue }
                let url = archiveURL(root, deletion, date: now)
                if deletion.moveAttachments == true {
                    _ = try directoryExists(root.appendingPathComponent("trash", isDirectory: true))
                    _ = try directoryExists(url.deletingLastPathComponent())
                }
                try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try installNewFile(Data(deletion.note.content.utf8), at: url)
                if deletion.moveAttachments == true {
                    try files.moveItem(at: attachmentFolder(root, key: noteKey(deletion.note.id)),
                                       to: archivedAttachmentFolder(url))
                }
            }
            for body in bodies {
                let url = noteURL(root, body.id)
                guard try bodyData(url) == body.before.map({ Data($0.utf8) }) else { throw NoteStorageError.outsideChange }
                try check()
                let content = Data(body.after.utf8)
                if body.before == nil { try installNewFile(content, at: url) }
                else { try content.write(to: url, options: .atomic) }
            }
            guard try Data(contentsOf: index(root)) == beforeIndex else { throw NoteStorageError.outsideChange }
            // A revoked script may have written a body while the editor was
            // paused. The journal rolls it back until the index commits.
            try check()
            try afterIndex.write(to: index(root), options: .atomic)
        } catch {
            try? recoverSave(in: root)
            throw error
        }
        // Cleanup after the commit can also run on the next read.
        try? recoverSave(in: root)
    }
}

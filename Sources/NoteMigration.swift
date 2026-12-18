import Darwin
import Foundation

/// Changing the store is a copy. Keep the old tree intact even if an editor
/// saves a script while the staging directory is being populated.
struct NoteMigration {
    let source: ScriptDirectory?
    let destination: ScriptDirectory
    let stage: ScriptDirectory
    private let sourceURL: URL?
    private let destinationURL: URL
    private var scripts = [String: ScriptStamp]()

    static func checkDestination(_ directory: URL, from source: URL) throws {
        // Resolve system path aliases only after validating both roots. The
        // picker returns an existing folder. CLI callers may create a new leaf.
        let exists = FileManager.default.fileExists(atPath: directory.path)
        let parent = exists ? directory : directory.deletingLastPathComponent()
        let target = try ScriptDirectory.root(parent)
        if FileManager.default.fileExists(atPath: source.path) {
            let original = try ScriptDirectory.root(source)
            let old = source.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
            let new = directory.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
            guard original.stamp.identity != target.stamp.identity, old != new,
                  !new.hasPrefix(old + "/"), !old.hasPrefix(new + "/") else {
                throw NoteStorageError.destinationExists
            }
        }
        // A broken symlink also counts as a conflict. Never adopt an unrelated
        // scripts directory, even when this store hasn't got one yet.
        if exists {
            for name in ["index.json", "notes", "backups", "trash", "snippets.json", "scripts"] {
                if try ScriptStamp.child(name, in: target.fd) != nil { throw NoteStorageError.destinationExists }
            }
        }
    }

    init(from source: URL?, stage: URL, destination: URL) throws {
        sourceURL = source
        destinationURL = destination
        self.stage = try .root(stage)
        self.destination = try .root(destination)
        if let source, FileManager.default.fileExists(atPath: source.path) {
            self.source = try .root(source)
        } else { self.source = nil }
    }

    private func walk(_ folder: ScriptDirectory, path: String, into output: ScriptDirectory?,
                      manifest: inout [String: ScriptStamp]) throws {
        manifest[path] = folder.stamp
        for name in try folder.names() {
            guard let item = try ScriptStamp.child(name, in: folder.fd), item.device == folder.stamp.device else {
                throw NoteStorageError.invalidScripts
            }
            let relative = path + "/" + name
            if item.type == S_IFDIR {
                let nested = try folder.child(name)
                guard item == nested.stamp else { throw NoteStorageError.invalidScripts }
                try walk(nested, path: relative, into: output?.child(name, create: true), manifest: &manifest)
            } else {
                guard item.regular else { throw NoteStorageError.invalidScripts }
                manifest[relative] = item
                if let output { try copyFile(name, item, from: folder, to: output) }
            }
        }
        guard try ScriptStamp.read(folder.fd) == folder.stamp else { throw NoteStorageError.invalidScripts }
    }

    private func copyFile(_ name: String, _ item: ScriptStamp, from folder: ScriptDirectory,
                          to output: ScriptDirectory) throws {
        let input = openat(folder.fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard input >= 0 else { throw NoteStorageError.invalidScripts }
        defer { close(input) }
        guard try ScriptStamp.read(input) == item else { throw NoteStorageError.invalidScripts }
        let fd = openat(output.fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NoteStorageError.invalidScripts }
        defer { close(fd) }
        guard fcopyfile(input, fd, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR)) == 0,
              try ScriptStamp.read(fd).size == item.size, try ScriptStamp.read(input) == item else {
            throw NoteStorageError.invalidScripts
        }
    }

    private func snapshot(into output: ScriptDirectory? = nil) throws -> [String: ScriptStamp] {
        do {
            guard let source, try ScriptStamp.child("scripts", in: source.fd) != nil else { return [:] }
            var result = [String: ScriptStamp]()
            try walk(source.child("scripts"), path: "scripts", into: output?.child("scripts", create: true),
                     manifest: &result)
            return result
        } catch { throw NoteStorageError.invalidScripts }
    }

    mutating func stageScripts() throws { scripts = try snapshot(into: stage) }

    // Publish index.json last. Exclusive renames also protect against a file
    // appearing after preflight. Only roll back the objects we installed.
    func install(beforeIndex: () throws -> Void = {}) throws {
        let others = try stage.names().filter { $0 != "index.json" && $0 != "scripts" }
        let names = others + (scripts.isEmpty ? [] : ["scripts"]) + ["index.json"]
        var installed = [(String, String)]()
        do {
            for name in names {
                if name == "scripts" || (scripts.isEmpty && name == "index.json") {
                    try beforeIndex()
                    guard try ScriptDirectory.root(destinationURL).stamp.identity == destination.stamp.identity else {
                        throw NoteStorageError.destinationExists
                    }
                    if let sourceURL, let source {
                        guard try ScriptDirectory.root(sourceURL).stamp.identity == source.stamp.identity else {
                            throw NoteStorageError.invalidScripts
                        }
                    }
                    guard try snapshot() == scripts else { throw NoteStorageError.invalidScripts }
                    if sourceURL != nil, scripts.isEmpty, try ScriptStamp.child("scripts", in: destination.fd) != nil {
                        throw NoteStorageError.destinationExists
                    }
                }
                guard let item = try ScriptStamp.child(name, in: stage.fd),
                      renameatx_np(stage.fd, name, destination.fd, name, UInt32(RENAME_EXCL)) == 0 else {
                    throw NoteStorageError.destinationExists
                }
                installed.append((name, item.identity))
            }
        } catch {
            var incomplete = false
            for (name, identity) in installed.reversed() {
                if (try? ScriptStamp.child(name, in: destination.fd))?.identity != identity ||
                    renameatx_np(destination.fd, name, stage.fd, name, UInt32(RENAME_EXCL)) != 0 {
                    incomplete = true
                }
            }
            if incomplete { throw NoteStorageError.rollback }
            throw error
        }
    }
}

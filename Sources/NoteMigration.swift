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

    private let stageName: String
    private var staged: [String: Entry]?

    // lstat distinguishes an absent leaf from an existing but broken root link.
    private static func existingRoot(_ url: URL) throws -> ScriptDirectory? {
        var info = stat()
        if lstat(url.path, &info) != 0 && errno == ENOENT { return nil }
        guard let root = try? ScriptDirectory.root(url) else { throw NoteStorageError.rootUnavailable }
        return root
    }

    static func prepareDestination(_ directory: URL) throws {
        guard try existingRoot(directory) == nil else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { throw NoteStorageError.rootUnavailable }
    }

    static func checkDestination(_ directory: URL, from source: URL, requiresSource: Bool = true) throws {
        let existing = try existingRoot(directory)
        var parent = directory
        var target = existing
        var missing = [String]()
        while target == nil {
            missing.append(parent.lastPathComponent)
            let next = parent.deletingLastPathComponent()
            guard next.path != parent.path else { throw NoteStorageError.rootUnavailable }
            parent = next
            target = try existingRoot(parent)
        }
        if let original = try existingRoot(source) {
            let old = source.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
            let resolved = parent.standardizedFileURL.resolvingSymlinksInPath()
            let new = missing.reversed().reduce(resolved) { $0.appendingPathComponent($1, isDirectory: true) }.path.lowercased()
            guard original.stamp.identity != target?.stamp.identity, old != new,
                  !new.hasPrefix(old + "/"), !old.hasPrefix(new + "/") else {
                throw NoteStorageError.destinationExists
            }
        } else if requiresSource { throw NoteStorageError.rootUnavailable }
        // A broken symlink also counts as a conflict. Never adopt an unrelated
        // scripts directory, even when this store hasn't got one yet.
        if let existing {
            for name in ["index.json", "notes", "backups", "trash", "snippets.json", "scripts"] {
                if try ScriptStamp.child(name, in: existing.fd) != nil { throw NoteStorageError.destinationExists }
            }
        }
    }

    init(from source: URL?, stage: URL, destination: URL, createStage: Bool = false) throws {
        sourceURL = source
        destinationURL = destination
        self.source = try source.flatMap(Self.existingRoot)
        guard let root = try Self.existingRoot(destination),
              stage.deletingLastPathComponent().path == destination.path else { throw NoteStorageError.rootUnavailable }
        self.destination = root
        stageName = stage.lastPathComponent
        if createStage && mkdirat(root.fd, stageName, 0o700) != 0 { throw NoteStorageError.rootUnavailable }
        self.stage = try root.child(stageName)
    }

    // Only directory-entry names go into the message. Never include a link
    // target, an NSError, absolute paths or script contents.
    static func validateScriptItem(_ item: ScriptStamp, on device: dev_t, relative: String) throws {
        if item.device == device && (item.type == S_IFDIR || item.regular) { return }
        let escaped = relative.unicodeScalars.map { scalar -> String in
            if scalar == "\\" { return "\\\\" }
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                return "\\u{\(String(scalar.value, radix: 16))}"
            }
            return String(scalar)
        }.joined()
        throw NoteStorageError.unsafeScript(escaped)
    }

    private func walk(_ folder: ScriptDirectory, path: String, into output: ScriptDirectory?,
                      manifest: inout [String: ScriptStamp]) throws {
        manifest[path] = folder.stamp
        for name in try folder.names() {
            let relative = path + "/" + name
            guard let item = try ScriptStamp.child(name, in: folder.fd) else { throw NoteStorageError.invalidScripts }
            try Self.validateScriptItem(item, on: folder.stamp.device, relative: relative)
            if item.type == S_IFDIR {
                let nested = try folder.child(name)
                guard item == nested.stamp else { throw NoteStorageError.invalidScripts }
                try walk(nested, path: relative, into: output?.child(name, create: true), manifest: &manifest)
            } else {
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
            guard let source, let item = try ScriptStamp.child("scripts", in: source.fd) else { return [:] }
            guard item.type == S_IFDIR, item.device == source.stamp.device else { throw NoteStorageError.unsafeScript("scripts/") }
            var result = [String: ScriptStamp]()
            try walk(source.child("scripts"), path: "scripts", into: output?.child("scripts", create: true),
                     manifest: &result)
            return result
        } catch let problem as NoteStorageError { throw problem }
        catch { throw NoteStorageError.invalidScripts }
    }

    mutating func stageScripts() throws { scripts = try snapshot(into: stage) }

    /// Pin every descendant before publishing. A write to an existing file
    /// need not change its parent's mtime or inode. No file contents are read.
    private struct Entry: Equatable {
        var stamp: ScriptStamp
        let children: [String: Entry]

        static func contents(_ directory: ScriptDirectory) throws -> [String: Entry] {
            var result = [String: Entry]()
            for name in try directory.names() {
                guard let stamp = try ScriptStamp.child(name, in: directory.fd),
                      stamp.device == directory.stamp.device else { throw NoteStorageError.rollback }
                if stamp.type == S_IFDIR {
                    let child = try directory.child(name)
                    guard child.stamp == stamp else { throw NoteStorageError.rollback }
                    result[name] = Entry(stamp: stamp, children: try contents(child))
                } else {
                    guard stamp.regular else { throw NoteStorageError.rollback }
                    result[name] = Entry(stamp: stamp, children: [:])
                }
            }
            return result
        }

        // rename changes ctime on the moved object, never its descendants.
        mutating func moved(_ name: String, to parent: ScriptDirectory) throws {
            guard let current = try ScriptStamp.child(name, in: parent.fd),
                  current.identity == stamp.identity, current.type == stamp.type, current.links == stamp.links,
                  current.size == stamp.size, current.modified == stamp.modified,
                  current.modifiedNanos == stamp.modifiedNanos else { throw NoteStorageError.rollback }
            stamp = current
        }

        func verify(_ name: String, in parent: ScriptDirectory) throws {
            guard try ScriptStamp.child(name, in: parent.fd) == stamp else { throw NoteStorageError.rollback }
            if stamp.type == S_IFDIR {
                let directory = try parent.child(name)
                guard directory.stamp == stamp, try Self.contents(directory) == children,
                      try ScriptStamp.read(directory.fd) == stamp else { throw NoteStorageError.rollback }
            }
        }

        // Cleanup only visits recorded entries through pinned descriptors.
        // AT_REMOVEDIR fails safely for an unexpected addition, even late.
        func remove(_ name: String, from parent: ScriptDirectory) throws {
            guard try ScriptStamp.child(name, in: parent.fd) == stamp else { throw NoteStorageError.rollback }
            if stamp.type == S_IFDIR {
                let directory = try parent.child(name)
                guard directory.stamp == stamp else { throw NoteStorageError.rollback }
                for (key, entry) in children { try entry.remove(key, from: directory) }
                guard try ScriptStamp.child(name, in: parent.fd)?.identity == stamp.identity,
                      unlinkat(parent.fd, name, AT_REMOVEDIR) == 0 else { throw NoteStorageError.rollback }
            } else if unlinkat(parent.fd, name, 0) != 0 { throw NoteStorageError.rollback }
        }
    }

    private func verifyParents() throws {
        guard try ScriptDirectory.root(destinationURL).stamp.identity == destination.stamp.identity,
              try ScriptStamp.child(stageName, in: destination.fd)?.identity == stage.stamp.identity else {
            throw NoteStorageError.rollback
        }
    }

    private func cleanup() throws {
        do {
            try verifyParents()
            // A preparation failure has never exposed any objects to the destination.
            let contents = try Entry.contents(stage)
            if let staged, staged != contents { throw NoteStorageError.rollback }
            for (name, entry) in contents { try entry.remove(name, from: stage) }
            try verifyParents()
            guard unlinkat(destination.fd, stageName, AT_REMOVEDIR) == 0 else { throw NoteStorageError.rollback }
        } catch { throw NoteStorageError.rollback }
    }

    mutating func prepareAndInstall(beforeIndex: () throws -> Void, afterInstall: () -> Void = {},
                                    prepare: () throws -> Void) throws {
        do {
            try stageScripts()
            try prepare()
            try install(beforeIndex: beforeIndex)
        } catch {
            try cleanup()
            throw error
        }
        // The index is published. Cleanup must not keep the caller on the old store.
        afterInstall()
        do { try cleanup() }
        catch { NSLog("Inkflit migration succeeded but staging cleanup was incomplete.") }
    }

    // Publish index.json last. If rollback finds an external change, leave
    // that object in place, roll back other unchanged objects and warn.
    mutating func install(beforeIndex: () throws -> Void = {}) throws {
        try verifyParents()
        let initial = try Entry.contents(stage)
        staged = initial
        let others = initial.keys.filter { $0 != "index.json" && $0 != "scripts" }.sorted()
        let names = others + (scripts.isEmpty ? [] : ["scripts"]) + ["index.json"]
        var installed = [(String, Entry)]()
        do {
            for name in names {
                if name == "scripts" || (scripts.isEmpty && name == "index.json") {
                    try beforeIndex()
                    try verifyParents()
                    if let sourceURL {
                        guard try Self.existingRoot(sourceURL)?.stamp.identity == source?.stamp.identity else {
                            throw NoteStorageError.rootUnavailable
                        }
                    }
                    guard try snapshot() == scripts else { throw NoteStorageError.invalidScripts }
                    guard try Entry.contents(stage) == staged else { throw NoteStorageError.rollback }
                    if sourceURL != nil, scripts.isEmpty, try ScriptStamp.child("scripts", in: destination.fd) != nil {
                        throw NoteStorageError.destinationExists
                    }
                }
                guard var entry = initial[name], try ScriptStamp.child(name, in: stage.fd) == entry.stamp else {
                    throw NoteStorageError.rollback
                }
                guard renameatx_np(stage.fd, name, destination.fd, name, UInt32(RENAME_EXCL)) == 0 else {
                    throw errno == EEXIST ? NoteStorageError.destinationExists : NoteStorageError.rootUnavailable
                }
                staged?.removeValue(forKey: name)
                try entry.moved(name, to: destination)
                installed.append((name, entry))
            }
        } catch {
            var incomplete = false
            for (name, var entry) in installed.reversed() {
                do {
                    try verifyParents()
                    try entry.verify(name, in: destination)
                    guard renameatx_np(destination.fd, name, stage.fd, name, UInt32(RENAME_EXCL)) == 0 else {
                        throw NoteStorageError.rollback
                    }
                    try entry.moved(name, to: stage)
                    staged?[name] = entry
                } catch { incomplete = true }
            }
            if incomplete { throw NoteStorageError.rollback }
            throw error
        }
    }
}

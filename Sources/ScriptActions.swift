import Darwin
import Foundation

/// File operations are capabilities local to Settings. No path, operation or
/// code can be supplied by the web editor. Tests inject all external effects.
struct ScriptActions {
    let folder: ScriptFolder
    let editor: (URL) throws -> Void
    let trash: (URL) throws -> Void
    let reveal: (URL) throws -> Void

    private func directory(create: Bool) throws -> ScriptDirectory {
        let root = try ScriptDirectory.root(folder.base)
        guard !folder.unavailable, root.stamp.identity == folder.rootID else { throw ScriptFailure.invalidPath }
        if folder.directoryID == nil {
            guard create, mkdirat(root.fd, "scripts", 0o700) == 0 else { throw ScriptFailure.invalidPath }
        }
        let directory = try root.child("scripts")
        guard folder.directoryID == nil || directory.stamp.identity == folder.directoryID else {
            throw ScriptFailure.invalidPath
        }
        return directory
    }

    private func reference(_ directory: ScriptDirectory, file: String? = nil, stamp: ScriptStamp? = nil) throws -> URL {
        let url = folder.base.appendingPathComponent("scripts", isDirectory: true)
        let target = file.map { url.appendingPathComponent($0, isDirectory: false) } ?? url
        let root = try ScriptDirectory.root(folder.base)
        guard root.stamp.identity == folder.rootID,
              try root.child("scripts").stamp.identity == directory.stamp.identity else { throw ScriptFailure.invalidPath }
        if let file, let stamp {
            guard stamp.regular, try ScriptStamp.child(file, in: directory.fd) == stamp,
                  try target.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == false else {
                throw ScriptFailure.invalidPath
            }
        }
        guard let ref = (target as NSURL).fileReferenceURL() else { throw ScriptFailure.invalidPath }
        var actual = stat()
        guard lstat(ref.path, &actual) == 0, ScriptStamp(actual).identity == (stamp ?? directory.stamp).identity else {
            throw ScriptFailure.invalidPath
        }
        if let file, let stamp {
            guard ScriptStamp(actual) == stamp, try ScriptStamp.child(file, in: directory.fd) == stamp else {
                throw ScriptFailure.invalidPath
            }
        }
        return ref
    }

    private func checked(_ script: ScriptID) throws -> URL {
        guard case .user(let file) = script, !file.hasPrefix("."), file.hasSuffix(".js"),
              !file.utf8.contains(where: { [0, 47, 58, 92].contains($0) }),
              let stamp = folder.entries[file], stamp.regular else { throw ScriptFailure.invalidPath }
        let dir = try directory(create: false)
        return try reference(dir, file: file, stamp: stamp)
    }

    func openEditor(_ script: ScriptID) throws { try editor(checked(script)) }

    func moveToTrash(_ script: ScriptID, confirmed: Bool) throws {
        guard confirmed else { return }
        try trash(checked(script))
    }

    func showDirectory() throws { try reveal(reference(directory(create: true))) }

    /// O_EXCL treats even dangling symlinks as occupied names. Never unlink
    /// on failure: a concurrent editor might already have saved a replacement.
    func create(description: String, created: (ScriptID) -> Void) throws {
        guard folder.entries.count < ScriptLimits.items else { throw ScriptFailure.invalidPath }
        let dir = try directory(create: true)
        let descriptionJSON = String(decoding: try JSONEncoder().encode(description), as: UTF8.self)
        for number in 1...ScriptLimits.items {
            let name = number == 1 ? "New Script" : "New Script \(number)"
            let file = name + ".js"
            let fd = openat(dir.fd, file, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
            if fd < 0 && errno == EEXIST { continue }
            guard fd >= 0 else { throw ScriptFailure.invalidPath }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            let code = """
            /**
            {
              "api": 1,
              "name": "\(name)",
              "description": \(descriptionJSON),
              "author": "",
              "tags": ""
            }
            **/
            function main(state) {
              state.text = state.text.toUpperCase();
            }

            """
            try handle.write(contentsOf: Data(code.utf8))
            try handle.synchronize()
            let stamp = try ScriptStamp.read(fd)
            try handle.close()
            let ref = try reference(dir, file: file, stamp: stamp)
            created(.user(file))
            try editor(ref)
            return
        }
        throw ScriptFailure.invalidPath
    }
}

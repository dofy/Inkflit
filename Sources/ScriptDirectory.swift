import Darwin
import Foundation

/// Compare the object, not its spelling. Also detect an in-place save after
/// selection, including two writes with the same size and modification time.
struct ScriptStamp: Equatable {
    let device: dev_t
    let inode: ino_t
    let change: Int
    let nanos: Int
    let modified: Int
    let modifiedNanos: Int
    let size: off_t
    let links: nlink_t
    let type: mode_t

    init(_ s: stat) {
        device = s.st_dev
        inode = s.st_ino
        change = s.st_ctimespec.tv_sec
        nanos = s.st_ctimespec.tv_nsec
        modified = s.st_mtimespec.tv_sec
        modifiedNanos = s.st_mtimespec.tv_nsec
        size = s.st_size
        links = s.st_nlink
        type = s.st_mode & S_IFMT
    }
    var identity: String { "\(device):\(inode)" }
    var regular: Bool { type == S_IFREG && links == 1 }

    static func read(_ fd: Int32) throws -> Self {
        var s = stat()
        guard fstat(fd, &s) == 0 else { throw CocoaError(.fileReadUnknown) }
        return Self(s)
    }

    static func child(_ name: String, in fd: Int32) throws -> Self? {
        var s = stat()
        if fstatat(fd, name, &s, AT_SYMLINK_NOFOLLOW) == 0 { return Self(s) }
        if errno == ENOENT { return nil }
        throw CocoaError(.fileReadUnknown)
    }
}

final class ScriptDirectory {
    let fd: Int32
    let stamp: ScriptStamp
    private static let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY

    private init(_ fd: Int32) throws {
        guard fd >= 0 else { throw CocoaError(.fileReadInvalidFileName) }
        do { stamp = try ScriptStamp.read(fd) } catch { close(fd); throw error }
        self.fd = fd
    }
    deinit { close(fd) }

    // Only a user-selected note root or the bundle resource root is trusted.
    // Resolve that anchor once. All descendants, including the migration
    // stage, must use child() or openat with O_NOFOLLOW_ANY.
    static func root(_ url: URL) throws -> ScriptDirectory {
        guard url.isFileURL, url.host?.isEmpty != false, !url.path.utf8.contains(0),
              let resolved = realpath(url.path, nil) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        defer { free(resolved) }
        return try ScriptDirectory(open(resolved, flags))
    }

    func child(_ name: String, create: Bool = false) throws -> ScriptDirectory {
        guard !name.isEmpty, name != ".", name != "..", !name.utf8.contains(47), !name.utf8.contains(0) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        if create && mkdirat(fd, name, 0o700) != 0 { throw CocoaError(.fileWriteUnknown) }
        let directory = try ScriptDirectory(openat(fd, name, Self.flags))
        guard directory.stamp.device == stamp.device else { throw CocoaError(.fileReadInvalidFileName) }
        return directory
    }

    func names(limit: Int = .max, matching: (String) -> Bool = { _ in true }) throws -> [String] {
        let copy = openat(fd, ".", Self.flags)
        guard copy >= 0 else { throw CocoaError(.fileReadUnknown) }
        guard let dir = fdopendir(copy) else { close(copy); throw CocoaError(.fileReadUnknown) }
        defer { closedir(dir) }
        var names = [String]()
        while names.count < limit {
            errno = 0
            guard let item = readdir(dir) else {
                if errno != 0 { throw CocoaError(.fileReadUnknown) }
                break
            }
            guard let name = withUnsafeBytes(of: item.pointee.d_name, {
                String(bytes: $0.prefix(Int(item.pointee.d_namlen)), encoding: .utf8)
            }) else { throw CocoaError(.fileReadInvalidFileName) }
            if name != "." && name != ".." && matching(name) { names.append(name) }
        }
        return names.sorted()
    }
}

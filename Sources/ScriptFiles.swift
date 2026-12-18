import Darwin
import Foundation

struct ScriptMetadata: Decodable, Equatable {
    let api: Int?
    let name: String
    let description: String?
    let author: String?
    let icon: String?
    let tags: String?
    let bias: Double?

    static func parse(_ source: String) throws -> Self {
        guard let start = source.range(of: "/**"),
              let end = source.range(of: "**/", range: start.upperBound..<source.endIndex),
              let header = try? JSONDecoder().decode(Self.self, from: Data(source[start.upperBound..<end.lowerBound].utf8)),
              !header.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ScriptFailure.invalidMetadata
        }
        // Boop recommends api:1 but also accepts headers without a version.
        guard header.api == nil || header.api == 1 else { throw ScriptFailure.unsupportedAPI }
        return header
    }
}

enum ScriptID: Codable, Sendable {
    case user(String)
    case bundled(String)
}

struct ScriptFiles {
    enum Location {
        case user, bundled, library
    }

    struct Source {
        let code: String
        let location: Location
        let directory: [String]
    }

    let notesDirectory: URL
    let resources: URL

    func entry(_ id: ScriptID) throws -> (source: Source, metadata: ScriptMetadata) {
        let name: String
        let location: Location
        switch id {
        case .user(let file): (name, location) = (file, .user)
        case .bundled(let file): (name, location) = (file, .bundled)
        }
        let parts = try components(name)
        guard parts.count == 1, name.hasSuffix(".js") else { throw ScriptFailure.invalidPath }
        let source = try read(location, parts)
        return (source, try ScriptMetadata.parse(source.code))
    }

    func module(_ request: String, from caller: Source) throws -> Source {
        var path = request
        let location: Location
        var directory = [String]()
        if path.hasPrefix("@boop/") {
            location = .library
            path.removeFirst("@boop/".count)
        } else {
            guard caller.location != .bundled, !path.hasPrefix("@") else { throw ScriptFailure.invalidPath }
            location = caller.location
            // Boop bare paths start at the script root, including in nested imports.
            if path.hasPrefix("./") {
                directory = caller.directory
                path.removeFirst(2)
            }
        }
        var parts = try components(path)
        if !path.hasSuffix(".js") { parts[parts.count - 1] += ".js" }
        return try read(location, directory + parts)
    }

    private func components(_ path: String) throws -> [String] {
        // Split on POSIX bytes, even when a combining mark follows a slash.
        let parts = path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        guard !parts.isEmpty, !path.utf8.contains(0), !path.utf8.contains(UInt8(ascii: "\\")),
              !path.utf8.contains(UInt8(ascii: ":")),
              parts.allSatisfy({ !$0.isEmpty && $0.first != UInt8(ascii: ".") }) else {
            throw ScriptFailure.invalidPath
        }
        return parts.map { String(decoding: $0, as: UTF8.self) }
    }

    private func read(_ location: Location, _ parts: [String]) throws -> Source {
        let anchor = location == .user ? notesDirectory : resources
        guard anchor.isFileURL, anchor.host?.isEmpty != false, !anchor.path.utf8.contains(0) else {
            throw ScriptFailure.invalidPath
        }
        // Resolve only the trusted base (e.g. /var -> /private/var). The kernel checks
        // every component below it, including scripts/ and lib/, during the same open.
        // Foundation can abbreviate /private/var back to /var on macOS.
        guard let canonical = realpath(anchor.path, nil) else { throw ScriptFailure.invalidPath }
        defer { free(canonical) }
        let base = String(cString: canonical)
        let root = location == .library ? "/scripts/lib/" : "/scripts/"
        let path = base + root + parts.joined(separator: "/")
        let fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
        guard fd >= 0 else { throw ScriptFailure.invalidPath }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var status = stat()
        guard fstat(fd, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG,
              status.st_nlink == 1 else { throw ScriptFailure.invalidPath }
        guard status.st_size <= ScriptLimits.bytes else { throw ScriptFailure.sourceTooLarge }
        let data = try ScriptLimits.read(file, overflow: .sourceTooLarge)
        guard let code = String(data: data, encoding: .utf8) else { throw ScriptFailure.invalidSource }
        return Source(code: code, location: location, directory: Array(parts.dropLast()))
    }
}

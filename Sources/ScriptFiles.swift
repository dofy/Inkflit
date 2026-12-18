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
        do { return try inspect(source) }
        catch let issue as ScriptIssue where issue.reason == .api { throw ScriptFailure.unsupportedAPI }
        catch { throw ScriptFailure.invalidMetadata }
    }

    static func inspect(_ source: String) throws -> Self {
        guard let start = source.range(of: "/**") else { throw ScriptIssue(.header) }
        let line = source[..<start.lowerBound].filter(\.isNewline).count + 1
        guard let end = source.range(of: "**/", range: start.upperBound..<source.endIndex) else {
            throw ScriptIssue(.header, line)
        }
        let body = source[start.upperBound..<end.lowerBound]
        func fieldLine(_ key: String) -> Int {
            guard let position = body.range(of: "\"\(key)\"") else { return line }
            return line + body[..<position.lowerBound].filter(\.isNewline).count
        }
        let data = Data(body.utf8)
        let header: Self
        do { header = try JSONDecoder().decode(Self.self, from: data) }
        catch DecodingError.keyNotFound { throw ScriptIssue(.name, line) }
        catch DecodingError.typeMismatch(_, let context) {
            let field = context.codingPath.first?.stringValue
            throw ScriptIssue(field == "name" ? .name : .field, field.map(fieldLine) ?? line)
        } catch {
            // Never pass Foundation's message to the UI. It may quote the source.
            do { _ = try JSONSerialization.jsonObject(with: data) }
            catch {
                if let index = (error as NSError).userInfo["NSJSONSerializationErrorIndex"] as? Int {
                    throw ScriptIssue(.json, line + body.utf8.prefix(max(0, index)).filter { $0 == 10 }.count)
                }
            }
            throw ScriptIssue(.json, line)
        }
        let name = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 512 else { throw ScriptIssue(.name, fieldLine("name")) }
        guard header.api == nil || header.api == 1 else { throw ScriptIssue(.api, fieldLine("api")) }
        return header
    }
}

struct ScriptIssue: Error, Equatable, Codable {
    enum Reason: String, Codable { case header, name, json, field, api, syntax, token, end, read, size, encoding, validation }
    let reason: Reason
    let line: Int?

    init(_ reason: Reason, _ line: Int? = nil) {
        self.reason = reason
        self.line = line
    }
}

enum ScriptID: Codable, Sendable, Hashable {
    case user(String)
    case bundled(String)

    var file: String {
        switch self { case .user(let name), .bundled(let name): return name }
    }
    var displayFile: String {
        file.components(separatedBy: .controlCharacters).joined(separator: "�")
    }
    var user: Bool { if case .user = self { return true }; return false }
    var preferenceKey: String { (user ? "user." : "bundled.") + ScriptListing.digest(file) }
}

struct ScriptFiles {
    enum Location {
        case user, bundled, library
    }

    struct Source {
        let code: String
        let stamp: ScriptStamp
        let location: Location
        let directory: [String]
    }

    let notesDirectory: URL
    let resources: URL

    func entry(_ id: ScriptID) throws -> (source: Source, metadata: ScriptMetadata) {
        let source = try entrySource(id)
        return (source, try ScriptMetadata.parse(source.code))
    }

    func executableSource(_ id: ScriptID, expectedVersion: String?) throws -> Source {
        let entry = try self.entry(id).source
        if let expected = expectedVersion, entry.version != expected { throw ScriptFailure.invalidSource }
        return entry
    }

    func entrySource(_ id: ScriptID) throws -> Source {
        let name: String
        let location: Location
        switch id {
        case .user(let file): (name, location) = (file, .user)
        case .bundled(let file): (name, location) = (file, .bundled)
        }
        let parts = try components(name)
        guard parts.count == 1, name.hasSuffix(".js") else { throw ScriptFailure.invalidPath }
        return try read(location, parts)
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
        let root = location == .library ? "/scripts/lib/" : "/scripts/"
        let fd: Int32
        let device: dev_t
        do {
            let anchorDirectory = try ScriptDirectory.root(anchor)
            device = anchorDirectory.stamp.device
            defer { withExtendedLifetime(anchorDirectory) {} }
            fd = openat(anchorDirectory.fd, String(root.dropFirst()) + parts.joined(separator: "/"),
                        O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
        } catch { throw ScriptFailure.invalidPath }
        guard fd >= 0 else { throw ScriptFailure.invalidPath }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var status = stat()
        guard fstat(fd, &status) == 0, status.st_dev == device, (status.st_mode & S_IFMT) == S_IFREG,
              status.st_nlink == 1 else { throw ScriptFailure.invalidPath }
        guard status.st_size <= ScriptLimits.bytes else { throw ScriptFailure.sourceTooLarge }
        let data = try ScriptLimits.read(file, overflow: .sourceTooLarge)
        guard let code = String(data: data, encoding: .utf8) else { throw ScriptFailure.invalidSource }
        let stamp = ScriptStamp(status)
        guard try ScriptStamp.read(fd) == stamp else { throw ScriptFailure.invalidSource }
        return Source(code: code, stamp: stamp, location: location, directory: Array(parts.dropLast()))
    }
}

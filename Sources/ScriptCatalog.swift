import CryptoKit
import Darwin
import Foundation

/// Only display strings and an opaque history ID cross into WebKit. Resolve IDs
/// again at launch, so removal cannot silently redirect a rerun to an override.
struct ScriptListing {
    let id: String
    let script: ScriptID
    let label: String
    let detail: String
    let tags: String

    var row: [String: String] {
        let source: String
        switch script {
        case .user: source = "user"
        case .bundled: source = "bundled"
        }
        return ["id": id, "label": label, "detail": detail, "tags": tags, "source": source]
    }

    static func digest(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func preview(_ text: String?) -> String {
        String(decoding: (text ?? "").utf16.prefix(256), as: UTF16.self)
    }
}

extension ScriptManager {
    #if INKFLIT_NATIVE_TEST
    static let userOnlyFixture = ".test-user-scripts-only"
    #endif

    func catalog() -> [ScriptListing] {
        guard let resources = Bundle.main.resourceURL else { return [] }
        let files = ScriptFiles(notesDirectory: notesDirectory, resources: resources)
        var entries = [String: ScriptListing]()
        for (base, user) in [(resources, false), (notesDirectory, true)] {
            #if INKFLIT_NATIVE_TEST
            // Exercise the empty user catalog without touching signed app resources.
            if !user && FileManager.default.fileExists(atPath: notesDirectory.appendingPathComponent(Self.userOnlyFixture).path) {
                continue
            }
            #endif
            for file in Self.entries(in: base) {
                let script: ScriptID = user ? .user(file) : .bundled(file)
                guard let metadata = try? files.entry(script).metadata else { continue }
                let name = metadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard name.utf8.count <= 512 else { continue }
                let key = [user ? notesDirectory.path : "", file, name].joined(separator: "\0")
                entries[name] = ScriptListing(id: "script." + ScriptListing.digest(key), script: script,
                                              label: name, detail: ScriptListing.preview(metadata.description),
                                              tags: ScriptListing.preview(metadata.tags))
            }
        }
        return entries.values.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    private static func entries(in base: URL) -> [String] {
        guard let canonical = realpath(base.path, nil) else { return [] }
        defer { free(canonical) }
        let fd = open(String(cString: canonical) + "/scripts", O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        guard let directory = fdopendir(fd) else { close(fd); return [] }
        defer { closedir(directory) }
        var files = [String]()
        while files.count < ScriptLimits.items, let entry = readdir(directory) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self) }
            if name.hasSuffix(".js"), !name.hasPrefix(".") { files.append(name) }
        }
        return files.sorted()
    }
}

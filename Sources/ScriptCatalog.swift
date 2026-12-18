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
    let hasLongDetail: Bool
    let tags: String
    let icon: String?
    let stamp: ScriptStamp?
    let version: String
    let issue: ScriptIssue?

    var row: [String: String] {
        let source: String
        switch script {
        case .user: source = "user"
        case .bundled: source = "bundled"
        }
        var row = ["id": id, "label": label, "detail": Self.preview(detail), "tags": tags, "source": source]
        if let icon { row["icon"] = icon }
        return row
    }

    static func digest(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func preview(_ text: String?) -> String {
        String(decoding: (text ?? "").utf16.prefix(256), as: UTF16.self)
    }
}

extension ScriptFiles.Source {
    var version: String { stamp.identity + ":" + ScriptListing.digest(code) }
}

struct ScriptPreferences {
    let defaults: UserDefaults
    private let key = "disabledTextScripts"

    var disabled: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }
    func setEnabled(_ enabled: Bool, for script: ScriptID) {
        var values = disabled
        if enabled { values.remove(script.preferenceKey) } else { values.insert(script.preferenceKey) }
        defaults.set(values.sorted(), forKey: key)
    }
}

/// A lightweight directory snapshot also catches in-place writes, editor
/// renames and recreation of scripts/ without retaining descriptors per file.
struct ScriptFolder: Equatable {
    let base: URL
    let rootID: String?
    let directoryID: String?
    let entries: [String: ScriptStamp]
    let unavailable: Bool

    init(_ base: URL) {
        self.base = base
        let root = try? ScriptDirectory.root(base)
        rootID = root?.stamp.identity
        do {
            guard let root else { throw ScriptFailure.invalidPath }
            if try ScriptStamp.child("scripts", in: root.fd) != nil {
                let folder = try root.child("scripts")
                let files = try folder.names(limit: ScriptLimits.items) { $0.hasSuffix(".js") && !$0.hasPrefix(".") }
                var result = [String: ScriptStamp]()
                for file in files { result[file] = try ScriptStamp.child(file, in: folder.fd) }
                entries = result
                directoryID = folder.stamp.identity
            } else { entries = [:]; directoryID = nil }
            unavailable = false
        } catch { entries = [:]; directoryID = nil; unavailable = true }
    }
}

struct ScriptInventory {
    let folder: ScriptFolder
    let items: [ScriptListing]

    // Apply availability before resolving overrides. Disabling a user override
    // exposes the independently enabled built-in, never under the same ID.
    func available(disabled: Set<String>) -> [ScriptListing] {
        var entries = [String: ScriptListing]()
        for item in items where item.issue == nil && !disabled.contains(item.script.preferenceKey) {
            entries[item.label] = item
        }
        return entries.values.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }
}

extension ScriptManager {
    #if INKFLIT_NATIVE_TEST
    static let userOnlyFixture = ".test-user-scripts-only"
    #endif

    func catalog(disabled: Set<String> = []) -> [ScriptListing] {
        inventory().available(disabled: disabled)
    }

    func inventory(resources: URL? = Bundle.main.resourceURL,
                   validate: (ScriptSyntax) -> ScriptIssue? = { $0.check() }) -> ScriptInventory {
        let folder = ScriptFolder(notesDirectory)
        guard let resources else { return ScriptInventory(folder: folder, items: []) }
        let files = ScriptFiles(notesDirectory: notesDirectory, resources: resources)
        var items = [ScriptListing]()
        for (base, user) in [(resources, false), (notesDirectory, true)] {
            #if INKFLIT_NATIVE_TEST
            if !user && FileManager.default.fileExists(atPath: notesDirectory.appendingPathComponent(Self.userOnlyFixture).path) {
                continue
            }
            #endif
            let directory = user ? folder : ScriptFolder(base)
            for file in directory.entries.keys.sorted() {
                if Task.isCancelled { return ScriptInventory(folder: folder, items: []) }
                let script: ScriptID = user ? .user(file) : .bundled(file)
                let stamp = directory.entries[file]
                do {
                    guard stamp?.regular == true else { throw ScriptFailure.invalidPath }
                    let source = try files.entrySource(script)
                    guard stamp == source.stamp else { throw ScriptFailure.invalidPath }
                    let metadata = try ScriptMetadata.inspect(source.code)
                    let name = metadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let digest = ScriptListing.digest(source.code)
                    let version = source.stamp.identity + ":" + digest
                    if user, let issue = validate(ScriptSyntax(syntax: script, digest: digest,
                                                              notesDirectory: notesDirectory)) { throw issue }
                    let key = [notesDirectory.path, script.preferenceKey, name, version].joined(separator: "\0")
                    items.append(ScriptListing(id: "script." + ScriptListing.digest(key), script: script, label: name,
                                               detail: ScriptListing.preview(metadata.description),
                                               hasLongDetail: (metadata.description?.utf16.count ?? 0) > 256,
                                               tags: ScriptListing.preview(metadata.tags),
                                               icon: metadata.icon.flatMap { $0.utf8.count <= 64 ? $0 : nil },
                                               stamp: stamp, version: version, issue: nil))
                } catch {
                    let issue: ScriptIssue
                    switch error {
                    case let value as ScriptIssue: issue = value
                    case ScriptFailure.sourceTooLarge: issue = ScriptIssue(.size)
                    case ScriptFailure.invalidSource: issue = ScriptIssue(.encoding)
                    default: issue = ScriptIssue(.read)
                    }
                    items.append(ScriptListing(id: "", script: script, label: script.displayFile,
                                               detail: "", hasLongDetail: false, tags: "", icon: nil,
                                               stamp: stamp, version: "", issue: issue))
                }
            }
        }
        return ScriptInventory(folder: folder, items: items)
    }
}

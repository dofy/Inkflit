import CommonCrypto
import CryptoKit
import Foundation
import Darwin
import Security

struct NotePasswordRejected: LocalizedError {
    var errorDescription: String? { CryptoKitError.authenticationFailure.localizedDescription }
}

/// Version 1 fixes PBKDF2-HMAC-SHA256 at 600,000 iterations and AES-256-GCM.
/// Each body carries the salt so a restored note is portable. CryptoKit generates
/// a fresh nonce per seal. Associated data separates note bodies from attachments.
struct NoteCipher {
    static let prefix = "\u{1e}Inkflit encrypted note v1\n"
    static let attachmentHeader = Data("Inkflit encrypted attachment v1\n".utf8)
    private let key: SymmetricKey
    private let salt: Data

    init(password: String, salt: Data? = nil) throws {
        guard !password.isEmpty else { throw NoteStorageError.invalidSnapshot }
        var random = Data(count: 16)
        if let salt {
            guard salt.count == 16 else { throw NoteStorageError.invalidSnapshot }
            random = salt
        } else {
            let status = random.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
            guard status == errSecSuccess else { throw NoteStorageError.invalidSnapshot }
        }
        let secret = Array(password.utf8)
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = random.withUnsafeBytes { source in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count,
                                 source.bindMemory(to: UInt8.self).baseAddress!, source.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
        }
        guard status == kCCSuccess else { throw NoteStorageError.invalidSnapshot }
        self.salt = random
        key = SymmetricKey(data: bytes)
    }

    private func seal(_ data: Data, header: Data) throws -> Data {
        let box = try AES.GCM.seal(data, using: key, authenticating: header + salt)
        guard let combined = box.combined else { throw NoteStorageError.invalidSnapshot }
        return salt + combined
    }
    private func open(_ data: Data, header: Data) throws -> Data {
        guard data.starts(with: salt) else { throw NoteStorageError.invalidSnapshot }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(16)), using: key, authenticating: header + salt)
    }
    func sealNote(_ text: String) throws -> String {
        Self.prefix + (try seal(Data(text.utf8), header: Data(Self.prefix.utf8))).base64EncodedString()
    }
    static func unlock(_ text: String, password: String) throws -> (NoteCipher, String) {
        guard text.hasPrefix(prefix), let data = Data(base64Encoded: String(text.dropFirst(prefix.count))), data.count >= 44 else {
            throw NoteStorageError.invalidSnapshot
        }
        let cipher = try NoteCipher(password: password, salt: Data(data.prefix(16)))
        do { return (cipher, try cipher.openNote(text)) }
        catch CryptoKitError.authenticationFailure { throw NotePasswordRejected() }
    }
    func openNote(_ text: String) throws -> String {
        guard text.hasPrefix(Self.prefix), let data = Data(base64Encoded: String(text.dropFirst(Self.prefix.count))),
              let plain = String(data: try open(data, header: Data(Self.prefix.utf8)), encoding: .utf8) else {
            throw NoteStorageError.invalidSnapshot
        }
        return plain
    }
    func sealAttachment(_ data: Data) throws -> Data {
        Self.attachmentHeader + (try seal(data, header: Self.attachmentHeader))
    }
    func openAttachment(_ data: Data) throws -> Data {
        guard data.starts(with: Self.attachmentHeader) else { throw NoteStorageError.invalidSnapshot }
        return try open(Data(data.dropFirst(Self.attachmentHeader.count)), header: Self.attachmentHeader)
    }
}

// Protection changes roll forward. Stage only the destination representation, so a
// restart can finish without a password or a plaintext rollback copy.
enum NoteProtection {
    private struct Replacement: Codable {
        let path: String
        let before: Data
        let after: Data
    }
    private struct Manifest: Codable {
        let id: String
        let files: [Replacement]
    }
    private static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
    private static let pending = ".inkflit-protection"
    private static let preparing = ".inkflit-protection-preparing"
    private static let marker = Data("Inkflit note protection staging v1".utf8)

    private static func withLock<T>(_ root: URL, _ work: () throws -> T) throws -> T {
        let fd = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return try work()
    }

    // Unpublished decryption output must not outlive an interrupted conversion.
    private static func discardPreparation(in root: URL) throws {
        let folder = try safeURL(preparing, root: root)
        guard try NoteFiles.directoryExists(folder) else { return }
        let names = try NoteFiles.files.contentsOfDirectory(atPath: folder.path)
        if !names.isEmpty {
            guard try Data(contentsOf: safeURL(preparing + "/owner", root: root)) == marker,
                  names.allSatisfy({ $0 == "owner" || $0 == "manifest" || Int($0) != nil }) else { throw NoteStorageError.invalidSnapshot }
        }
        try NoteFiles.files.removeItem(at: folder)
    }

    private static func isConflictRecord(_ name: String) -> Bool {
        let prefix = "inkflit-save-conflict-"
        return name.hasPrefix(prefix) && name.hasSuffix(".json") &&
            UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(5))) != nil
    }

    // A quarantined save may contain multiple notes. Only transform body fields
    // belonging to this note, leaving the other notes and the recovery metadata intact.
    private static func convertConflict(_ data: Data, id: String, cipher: NoteCipher, encrypting: Bool) throws -> Data? {
        guard var record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var changed = false
        func convert(_ row: inout [String: Any], field: String) throws {
            guard let text = row[field] as? String, text.hasPrefix(NoteCipher.prefix) != encrypting else { return }
            row[field] = try encrypting ? cipher.sealNote(text) : cipher.openNote(text)
            changed = true
        }
        if var bodies = record["bodies"] as? [[String: Any]] {
            for i in bodies.indices where bodies[i]["id"] as? String == id {
                try convert(&bodies[i], field: "before")
                try convert(&bodies[i], field: "after")
            }
            record["bodies"] = bodies
        }
        if var deletions = record["deletions"] as? [[String: Any]] {
            for i in deletions.indices {
                guard var note = deletions[i]["note"] as? [String: Any], note["id"] as? String == id else { continue }
                try convert(&note, field: "content")
                deletions[i]["note"] = note
            }
            record["deletions"] = deletions
        }
        return changed ? try JSONSerialization.data(withJSONObject: record) : nil
    }

    private static func safeURL(_ path: String, root: URL) throws -> URL {
        let url = root.appendingPathComponent(path)
        guard !path.split(separator: "/").contains(".."), url.standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return url
    }

    static func recover(in root: URL) throws {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        guard NoteFiles.files.fileExists(atPath: root.appendingPathComponent(preparing).path) ||
                NoteFiles.files.fileExists(atPath: root.appendingPathComponent(pending).path) else { return }
        try withLock(root) {
            try discardPreparation(in: root)
            try finish(in: root)
        }
    }

    private static func finish(in root: URL) throws {
        let stage = try safeURL(pending, root: root)
        guard try NoteFiles.directoryExists(stage) else { return }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: safeURL(pending + "/manifest", root: root)))
        let key = NoteFiles.noteKey(manifest.id)
        for (i, file) in manifest.files.enumerated() {
            let path = file.path.split(separator: "/").map(String.init)
            guard (path.count == 1 && isConflictRecord(file.path)) || path == ["notes", key + ".md"] ||
                    (path.count >= 3 && ["attachments","backups","trash"].contains(path[0]) && path[1] == key)
            else { throw NoteStorageError.invalidSnapshot }
            let url = try safeURL(file.path, root: root)
            let hash = try digest(Data(contentsOf: url, options: .mappedIfSafe))
            if hash == file.after { continue }
            let data = try Data(contentsOf: safeURL(pending + "/\(i)", root: root), options: .mappedIfSafe)
            guard hash == file.before, digest(data) == file.after else { throw NoteStorageError.invalidSnapshot }
            try data.write(to: url, options: .atomic)
        }
        // Retire the whole manifest atomically before deleting its individual files.
        let done = root.appendingPathComponent(preparing)
        try NoteFiles.files.moveItem(at: stage, to: done)
        try discardPreparation(in: root)
    }

    static func convert(_ note: StoredNote, in directory: URL, cipher: NoteCipher, encrypting: Bool) throws -> String {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        return try withLock(root) {
            try discardPreparation(in: root)
            try finish(in: root)
            return try stageConversion(note, in: root, cipher: cipher, encrypting: encrypting)
        }
    }

    private static func stageConversion(_ note: StoredNote, in root: URL, cipher: NoteCipher, encrypting: Bool) throws -> String {
        let key = NoteFiles.noteKey(note.id), stage = root.appendingPathComponent(preparing)
        let fm = NoteFiles.files
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        try marker.write(to: stage.appendingPathComponent("owner"))
        var replacements: [Replacement] = []
        func stageFile(_ path: String, before: Data, after: Data) throws {
            try after.write(to: stage.appendingPathComponent(String(replacements.count)))
            replacements.append(Replacement(path: path, before: digest(before), after: digest(after)))
        }
        func replace(_ path: String, attachment: Bool) throws -> String? {
            let url = try safeURL(path, root: root)
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw NoteStorageError.invalidSnapshot }
            let before = try Data(contentsOf: url, options: .mappedIfSafe)
            let after: Data
            var text: String?
            if attachment {
                after = try encrypting ? cipher.sealAttachment(before) : cipher.openAttachment(before)
            } else {
                guard let plain = String(data: before, encoding: .utf8) else { throw NoteStorageError.invalidSnapshot }
                if path == "notes/\(key).md" && plain != note.content { throw NoteStorageError.invalidSnapshot }
                let converted = try encrypting ? cipher.sealNote(plain) : cipher.openNote(plain)
                text = converted
                after = Data(converted.utf8)
            }
            try stageFile(path, before: before, after: after)
            return text
        }
        func children(_ path: String) throws -> [String] {
            let url = try safeURL(path, root: root)
            guard try NoteFiles.directoryExists(url) else { return [] }
            return try fm.contentsOfDirectory(atPath: url.path)
        }
        for name in try fm.contentsOfDirectory(atPath: root.path) where isConflictRecord(name) {
            let before = try Data(contentsOf: safeURL(name, root: root))
            if let after = try convertConflict(before, id: note.id, cipher: cipher, encrypting: encrypting) {
                try stageFile(name, before: before, after: after)
            }
        }
        for folder in ["attachments/\(key)"] + (try children("trash/\(key)")).filter({ $0.hasSuffix(".attachments") }).map({ "trash/\(key)/" + $0 }) {
            for name in try children(folder) { _ = try replace(folder + "/" + name, attachment: true) }
        }
        for folder in ["backups/\(key)", "trash/\(key)"] {
            for name in try children(folder) where name.hasSuffix(".md") { _ = try replace(folder + "/" + name, attachment: false) }
        }
        guard let converted = try replace("notes/\(key).md", attachment: false) else { throw NoteStorageError.invalidSnapshot }
        try JSONEncoder().encode(Manifest(id: note.id, files: replacements)).write(to: stage.appendingPathComponent("manifest"))
        try fm.moveItem(at: stage, to: root.appendingPathComponent(pending))
        try finish(in: root)
        return converted
    }
}

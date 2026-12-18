import Foundation
import Darwin

@main struct StorageTests {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("inkflit-storage-tests-\(UUID().uuidString)")
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        func check(_ condition: Bool, line: Int = #line) { if !condition { fatalError("check failed at storage.swift:\(line)") } }
        // Two consecutive saves with identical timestamps. Cancel only after
        // observing the replaced body and the still-uncommitted index.
        let sameTime = root.appendingPathComponent("same-time")
        func atSameTime(_ content: String) -> NoteSnapshot {
            .init(notes: [.init(id: "n", content: content, updated: "2026-01-01T00:00:00Z")], selected: "n")
        }
        try NoteFiles.create(atSameTime("one"), in: sameTime)
        try NoteFiles.save(atSameTime("two"), directory: sameTime, backupLimit: 0)
        let committedIndex = try Data(contentsOf: NoteFiles.index(sameTime))
        let journal = sameTime.appendingPathComponent(".inkflit-save.json")
        for identicalIndexes in [false, true] {
            var sawReplacement = false
            do {
                try NoteFiles.save(atSameTime("three"), directory: sameTime, backupLimit: 0) {
                    guard try Data(contentsOf: NoteFiles.noteURL(sameTime, "n")) == Data("three".utf8) else { return }
                    sawReplacement = true
                    var record = try JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as! [String: Any]
                    let prior = record["beforeIndex"] as! String, next = record["afterIndex"] as! String
                    check(prior == committedIndex.base64EncodedString() && prior != next)
                    check(try Data(contentsOf: NoteFiles.index(sameTime)) == committedIndex)
                    if identicalIndexes {
                        // Exercise recovery even for a synthetic ambiguous legacy journal.
                        record["afterIndex"] = prior
                        try JSONSerialization.data(withJSONObject: record).write(to: journal, options: .atomic)
                    }
                    throw CancellationError()
                }
                fatalError("cancellation must abort before committing the index")
            } catch is CancellationError {}
            check(sawReplacement && !files.fileExists(atPath: journal.path))
            check(try NoteFiles.read(sameTime) == atSameTime("two"))
            check(try Data(contentsOf: NoteFiles.index(sameTime)) == committedIndex)
        }
        print("PASS cancellation after body replacement rolls back equal timestamps and equal-index journals")
        let secureRoot = root.appendingPathComponent("password-protection")
        var protectedNote = StoredNote(id: "private", content: "private fixture body 🔐", updated: "1")
        let ordinary = StoredNote(id: "other", content: "ordinary fixture", updated: "1")
        let originalText = protectedNote.content, passphrase = "fixture-only 鍵"
        try NoteFiles.create(.init(notes: [protectedNote, ordinary], selected: protectedNote.id), in: secureRoot)
        let cipher = try NoteCipher(password: passphrase)
        let key = NoteFiles.noteKey(protectedNote.id)
        let conflict = secureRoot.appendingPathComponent("inkflit-save-conflict-\(UUID()).json")
        try JSONSerialization.data(withJSONObject: ["bodies": [["id": protectedNote.id, "before": originalText, "after": originalText],
                                                                ["id": ordinary.id, "after": ordinary.content]]]).write(to: conflict)
        let backed = secureRoot.appendingPathComponent("backups/\(key)/1.md")
        let trashBody = secureRoot.appendingPathComponent("trash/\(key)/2.md")
        let attachment = secureRoot.appendingPathComponent("attachments/\(key)/file.bin")
        let oldAttachment = secureRoot.appendingPathComponent("trash/\(key)/2.attachments/file.bin")
        let binary = Data([0, 255, 128]) + Data("private attachment".utf8)
        for (url, data) in [(backed, Data(originalText.utf8)), (trashBody, Data(originalText.utf8)), (attachment, binary), (oldAttachment, binary)] {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        // Interrupt the final replacement. A fresh read must replay the staged ciphertext.
        let live = NoteFiles.noteURL(secureRoot, protectedNote.id)
        check(chflags(live.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { _ = chflags(live.path, 0) }
        do {
            _ = try NoteProtection.convert(protectedNote, in: secureRoot, cipher: cipher, encrypting: true)
            fatalError("expected interrupted protection change")
        } catch {}
        check(chflags(live.path, 0) == 0)
        let protectedSnapshot = try NoteFiles.read(secureRoot)
        protectedNote = protectedSnapshot.notes[0]
        check(protectedSnapshot.notes[1] == ordinary && !protectedNote.content.contains(originalText))
        let protectedRecord = try Data(contentsOf: conflict)
        check(protectedRecord.range(of: Data(originalText.utf8)) == nil && protectedRecord.range(of: Data(ordinary.content.utf8)) != nil)
        let transported = root.appendingPathComponent("copied-protected-store")
        try NoteFiles.copy(protectedSnapshot, from: secureRoot, to: transported)
        let transportedNote = try NoteFiles.read(transported).notes[0]
        let (transportedKey, transportedText) = try NoteCipher.unlock(transportedNote.content, password: passphrase)
        let transportedFile = transported.appendingPathComponent("attachments/\(key)/file.bin")
        check(transportedText == originalText && (try? transportedKey.openAttachment(Data(contentsOf: transportedFile))) == binary)
        let (session, clear) = try NoteCipher.unlock(protectedNote.content, password: passphrase)
        check(clear == originalText)
        for file in [backed, trashBody] {
            let sealed = try String(contentsOf: file, encoding: .utf8)
            check(sealed != protectedNote.content && !sealed.contains(passphrase) && !sealed.contains(originalText))
            check(try session.openNote(sealed) == originalText)
        }
        for file in [attachment, oldAttachment] {
            let sealed = try Data(contentsOf: file)
            check(sealed.range(of: binary) == nil && sealed.starts(with: NoteCipher.attachmentHeader))
            check(try session.openAttachment(sealed) == binary)
            var tampered = sealed; tampered[tampered.count - 1] ^= 1
            do { _ = try session.openAttachment(tampered); fatalError("modified ciphertext opened") } catch {}
        }
        do { _ = try NoteCipher.unlock(protectedNote.content, password: "incorrect"); fatalError("wrong password opened note") } catch {}
        let edited = try session.sealNote(originalText + " edited")
        var editedNote = protectedNote; editedNote.content = edited
        try NoteFiles.save(.init(notes: [editedNote, ordinary], selected: editedNote.id), directory: secureRoot, backupLimit: -1)
        check(try NoteProtection.convert(editedNote, in: secureRoot, cipher: session, encrypting: false) == originalText + " edited")
        check(try String(contentsOf: conflict, encoding: .utf8).contains(originalText))
        check(try String(contentsOf: backed, encoding: .utf8) == originalText)
        check(try String(contentsOf: trashBody, encoding: .utf8) == originalText)
        check(try Data(contentsOf: attachment) == binary && Data(contentsOf: oldAttachment) == binary)
        print("PASS protected note, backups and attachments, crash recovery, authentication and removal")
        let directory = root.appendingPathComponent("notes-root")
        let recovery = root.appendingPathComponent("recovery")
        let before = NoteSnapshot(notes: [.init(id: "edited", content: "old", updated: "1"),
                                          .init(id: "removed", content: "keep me", updated: "1")], selected: "removed")
        let after = NoteSnapshot(notes: [.init(id: "edited", content: "new", updated: "2"),
                                         .init(id: "added", content: "new note", updated: "2")], selected: "added")
        try NoteFiles.create(before, in: recovery)
        let attachmentFolder = NoteFiles.attachmentFolder(recovery, key: NoteFiles.noteKey("removed"))
        let attachmentName = "example.bin"
        let attachmentBytes = Data("test attachment".utf8)
        try files.createDirectory(at: attachmentFolder, withIntermediateDirectories: true)
        try attachmentBytes.write(to: attachmentFolder.appendingPathComponent(attachmentName))
        let recoveryIndex = NoteFiles.index(recovery).path
        check(chflags(recoveryIndex, UInt32(UF_IMMUTABLE)) == 0)
        defer { _ = chflags(recoveryIndex, 0) }
        do {
            try NoteFiles.save(after, directory: recovery, backupLimit: 0, current: before)
            fatalError("an immutable index must prevent committing a save")
        } catch {}
        check(try NoteFiles.read(recovery) == before)
        check(!files.fileExists(atPath: NoteFiles.noteURL(recovery, "added").path))
        let recoveryTrash = recovery.appendingPathComponent("trash").appendingPathComponent(String(NoteFiles.filename("removed").dropLast(3)))
        check(try files.contentsOfDirectory(atPath: recoveryTrash.path).isEmpty)
        check(try Data(contentsOf: attachmentFolder.appendingPathComponent(attachmentName)) == attachmentBytes)
        check(chflags(recoveryIndex, 0) == 0)
        try NoteFiles.save(after, directory: recovery, backupLimit: 0)
        check(try NoteFiles.read(recovery) == after)
        let trashItems = try files.contentsOfDirectory(at: recoveryTrash, includingPropertiesForKeys: nil)
        check(trashItems.count == 2)
        let archive = trashItems.first { $0.pathExtension == "md" }!
        let archivedFolder = NoteFiles.archivedAttachmentFolder(archive)
        check(!files.fileExists(atPath: attachmentFolder.path))
        check(try Data(contentsOf: archivedFolder.appendingPathComponent(attachmentName)) == attachmentBytes)
        check(!files.fileExists(atPath: NoteFiles.noteURL(recovery, "removed").path))
        try NoteFiles.save(before, directory: recovery, backupLimit: 0)
        check(try NoteFiles.read(recovery) == before)
        check(try Data(contentsOf: attachmentFolder.appendingPathComponent(attachmentName)) == attachmentBytes)
        check(try Data(contentsOf: archivedFolder.appendingPathComponent(attachmentName)) == attachmentBytes)
        let blankRoot = root.appendingPathComponent("blank-deletion")
        let blankNotes = [
            StoredNote(id: "keep", content: "Keep", updated: "1"),
            StoredNote(id: "blank", content: "", updated: "1"),
            StoredNote(id: "spaces", content: " \n\t\u{3000}", updated: "1"),
            StoredNote(id: "with-file", content: "", updated: "1")
        ]
        let blankBefore = NoteSnapshot(notes: blankNotes, selected: "blank")
        try NoteFiles.create(blankBefore, in: blankRoot)
        let blankFolder = NoteFiles.attachmentFolder(blankRoot, key: NoteFiles.noteKey("blank"))
        let withFileFolder = NoteFiles.attachmentFolder(blankRoot, key: NoteFiles.noteKey("with-file"))
        for folder in [blankFolder, withFileFolder] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try attachmentBytes.write(to: withFileFolder.appendingPathComponent(attachmentName))
        let blankAfter = NoteSnapshot(notes: [blankNotes[0]], selected: "keep")
        try NoteFiles.save(blankAfter, directory: blankRoot, backupLimit: 0)
        check(try NoteFiles.read(blankRoot) == blankAfter)
        for id in ["blank", "spaces"] {
            check(!files.fileExists(atPath: NoteFiles.noteURL(blankRoot, id).path))
            check(!files.fileExists(atPath: blankRoot.appendingPathComponent("trash").appendingPathComponent(NoteFiles.noteKey(id)).path))
        }
        let withFileArchives = try NoteFiles.archivedAttachmentFolders(blankRoot, key: NoteFiles.noteKey("with-file"))
        check(withFileArchives.count == 1)
        check(try Data(contentsOf: withFileArchives[0].appendingPathComponent(attachmentName)) == attachmentBytes)
        try NoteFiles.save(blankBefore, directory: blankRoot, backupLimit: 0)
        check(try NoteFiles.read(blankRoot) == blankBefore)
        // Recreate durable on-disk states at process interruption boundaries.
        // The journal uses the same Codable wire format, without recovery hooks.
        for scenario in ["before", "after", "index-conflict", "body-conflict", "corrupt-record"] {
            let folder = root.appendingPathComponent(scenario)
            try NoteFiles.create(before, in: folder)
            let beforeIndex = try Data(contentsOf: NoteFiles.index(folder))
            let committed = root.appendingPathComponent("committed-" + scenario)
            try NoteFiles.create(after, in: committed)
            let afterIndex = try Data(contentsOf: NoteFiles.index(committed))
            let date = Date(timeIntervalSince1970: 1_700_000_000), archiveID = UUID()
            let trash = folder.appendingPathComponent("trash/\(String(NoteFiles.filename("removed").dropLast(3)))")
            try files.createDirectory(at: trash, withIntermediateDirectories: true)
            let archive = trash.appendingPathComponent("\(Int64(date.timeIntervalSince1970 * 1_000_000))-\(archiveID.uuidString).md")
            try Data("keep me".utf8).write(to: archive)
            let archivedFolder = NoteFiles.archivedAttachmentFolder(archive)
            let liveFolder = NoteFiles.attachmentFolder(folder, key: NoteFiles.noteKey("removed"))
            let hasAttachmentMove = ["before", "after", "body-conflict"].contains(scenario)
            if hasAttachmentMove {
                try files.createDirectory(at: NoteFiles.attachmentsURL(folder), withIntermediateDirectories: true)
                try files.createDirectory(at: archivedFolder, withIntermediateDirectories: false)
                try attachmentBytes.write(to: archivedFolder.appendingPathComponent(attachmentName))
            }
            try Data("new".utf8).write(to: NoteFiles.noteURL(folder, "edited"))
            try Data("new note".utf8).write(to: NoteFiles.noteURL(folder, "added"))
            let record = folder.appendingPathComponent(".inkflit-save.json")
            var deletion: [String: Any] = ["note":["id":"removed", "content":"keep me", "updated":"1"], "archiveID":archiveID.uuidString]
            if hasAttachmentMove { deletion["moveAttachments"] = true }
            let object: [String: Any] = ["beforeIndex":beforeIndex.base64EncodedString(), "afterIndex":afterIndex.base64EncodedString(),
                "bodies":[["id":"edited", "before":"old", "after":"new"], ["id":"added", "after":"new note"]],
                "deletions":[deletion],
                "date":date.timeIntervalSinceReferenceDate]
            let recordData = scenario == "corrupt-record" ? Data("broken".utf8) : try JSONSerialization.data(withJSONObject: object)
            try recordData.write(to: record)
            if scenario == "after" { try afterIndex.write(to: NoteFiles.index(folder)) }
            if scenario == "index-conflict" {
                var external = before; external.selected = "edited"
                try NoteFiles.writeIndex(external, root: folder)
            }
            if scenario == "body-conflict" { try Data("external".utf8).write(to: NoteFiles.noteURL(folder, "added")) }
            let diskIndex = try Data(contentsOf: NoteFiles.index(folder))
            var warnings: [URL] = []
            NoteFiles.onRecoveryConflict = { warnings.append($0) }
            let recovered = try NoteFiles.read(folder)
            check(try NoteFiles.read(folder) == recovered)
            check(!files.fileExists(atPath: record.path))
            if scenario == "before" {
                check(recovered == before)
                check(!files.fileExists(atPath: NoteFiles.noteURL(folder, "added").path))
                check(!files.fileExists(atPath: archive.path))
                check(!files.fileExists(atPath: archivedFolder.path))
                check(try Data(contentsOf: liveFolder.appendingPathComponent(attachmentName)) == attachmentBytes)
            } else if scenario == "after" {
                check(recovered == after)
                check(!files.fileExists(atPath: NoteFiles.noteURL(folder, "removed").path))
                check(try String(contentsOf: archive, encoding: .utf8) == "keep me")
                check(!files.fileExists(atPath: liveFolder.path))
                check(try Data(contentsOf: archivedFolder.appendingPathComponent(attachmentName)) == attachmentBytes)
            } else {
                check(warnings.count == 1)
                check(try Data(contentsOf: warnings[0]) == recordData)
                check(try Data(contentsOf: NoteFiles.index(folder)) == diskIndex)
                check(try String(contentsOf: NoteFiles.noteURL(folder, "edited"), encoding: .utf8) == "new")
                check(files.fileExists(atPath: archive.path))
                if hasAttachmentMove {
                    check(!files.fileExists(atPath: liveFolder.path))
                    check(try Data(contentsOf: archivedFolder.appendingPathComponent(attachmentName)) == attachmentBytes)
                }
                check(try String(contentsOf: NoteFiles.noteURL(folder, "added"), encoding: .utf8) == (scenario == "body-conflict" ? "external" : "new note"))
            }
            NoteFiles.onRecoveryConflict = nil
        }
        let preferences = UserDefaults(suiteName: "inkflit-storage-test-\(UUID())")!
        check(NoteFiles.backupVersionLimit(preferences) == 12)
        for value in [0, -1, -9, 24] {
            preferences.set(value, forKey: "backupVersionLimit")
            check(NoteFiles.backupVersionLimit(preferences) == max(-1, value))
        }
        preferences.removeObject(forKey: "backupVersionLimit")
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = NoteSnapshot(notes: [StoredNote(id: "../危险", content: "# 中文\n:::inkflit code js\n{}\n:::end", updated: "1"), StoredNote(id: "two", content: "second", updated: "2")], selected: "two")
        var disk = original, draft = original
        disk.notes[0].content = "external"
        draft.notes[1].content = "local"
        check(try disk.merging(draft, since: original).notes.map(\.content) == ["external", "local"])
        disk.notes.append(.init(id: "remote", content: "disk only", updated: "3"))
        disk.selected = "remote"
        draft.notes.append(.init(id: "local", content: "", updated: "4"))
        draft.selected = "local"
        let combined = try disk.merging(draft, since: original)
        check(combined.notes.map(\.content) == ["external", "local", "disk only", ""] && combined.selected == "local")
        check(try combined.merging(draft, since: original) == combined)
        var removed = original
        removed.notes.removeFirst()
        check(try removed.merging(draft, since: original).notes.map(\.id) == ["two", "local"])
        draft.notes[0].content = "competing edit"
        for store in [disk, removed] {
            do {
                _ = try store.merging(draft, since: original)
                fatalError("overwrote a competing edit or deletion")
            } catch NoteStorageError.outsideChange {}
        }
        print("PASS independent changes, concurrent additions, conflicting edits and deletions")
        let sentinel = directory.appendingPathComponent("unrelated.txt")
        try Data("untouched".utf8).write(to: sentinel)
        try NoteFiles.create(original, in: directory)
        check(try NoteFiles.read(directory) == original)
        check(try Data(contentsOf: sentinel) == Data("untouched".utf8))
        precondition(NoteFiles.noteURL(directory, "../危险").deletingLastPathComponent().lastPathComponent == "notes")
        // A selection/index update leaves outside edits intact. A subsequent
        // body write must still detect the conflict, including on another note.
        let navigation = root.appendingPathComponent("navigation")
        try NoteFiles.create(original, in: navigation)
        let externalNoteFile = NoteFiles.noteURL(navigation, "two")
        try Data("external".utf8).write(to: externalNoteFile, options: .atomic)
        var moved = original
        moved.selected = original.notes[0].id
        moved.notes.reverse()
        try NoteFiles.commit(moved, replacing: original, in: navigation, backupLimit: 0)
        check(try String(contentsOf: externalNoteFile, encoding: .utf8) == "external")
        var typing = moved
        typing.notes[1].content += "!"
        do {
            try NoteFiles.commit(typing, replacing: moved, in: navigation, backupLimit: 0)
            fatalError("navigation lost the previous body baseline")
        } catch {}
        try NoteFiles.writeIndex(original, root: navigation)
        do {
            try NoteFiles.save(typing, directory: navigation, backupLimit: 0, current: moved)
            fatalError("a stale snapshot overwrote a newer index")
        } catch NoteStorageError.outsideChange {}
        do {
            try NoteFiles.commit(original, replacing: moved, in: navigation, backupLimit: 0)
            fatalError("navigation overwrote an externally changed index")
        } catch {}
        check(try String(contentsOf: externalNoteFile, encoding: .utf8) == "external")
        let untouched = NoteFiles.noteURL(directory, "two")
        let initialDate = try files.attributesOfItem(atPath: untouched.path)[.modificationDate] as! Date
        var changed = original; changed.notes[0].content = "version 1"
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        try NoteFiles.save(changed, directory: directory, backupLimit: 2, now: start)
        check(try NoteFiles.read(directory) == changed)
        check(try files.attributesOfItem(atPath: untouched.path)[.modificationDate] as! Date == initialDate)
        let backupDir = directory.appendingPathComponent("backups").appendingPathComponent(String(NoteFiles.filename("../危险").dropLast(3)))
        func versions() throws -> [URL] { try files.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent } }
        check(try versions().count == 1)
        check(try String(contentsOf: versions()[0], encoding: .utf8) == original.notes[0].content)
        changed.notes[0].content = "version 2"; try NoteFiles.save(changed, directory: directory, backupLimit: 2, now: start.addingTimeInterval(10))
        check(try versions().count == 1)
        changed.notes[0].content = "version 3"; try NoteFiles.save(changed, directory: directory, backupLimit: 2, now: start.addingTimeInterval(301))
        changed.notes[0].content = "version 4"; try NoteFiles.save(changed, directory: directory, backupLimit: 2, now: start.addingTimeInterval(602))
        let two = try versions(); precondition(two.count == 2)
        check(try two.map { try String(contentsOf: $0, encoding: .utf8) } == ["version 2", "version 3"])
        changed.notes[0].content = "version 5"; try NoteFiles.save(changed, directory: directory, backupLimit: 0, now: start.addingTimeInterval(903))
        check(try versions().count == 2)
        changed.notes[0].content = "version 6"; try NoteFiles.save(changed, directory: directory, backupLimit: -1, now: start.addingTimeInterval(1204))
        changed.notes[0].content = "version 7"; try NoteFiles.save(changed, directory: directory, backupLimit: -1, now: start.addingTimeInterval(1505))
        check(try versions().count == 4)
        changed.notes.remove(at: 0); try NoteFiles.save(changed, directory: directory, backupLimit: 2)
        check(try NoteFiles.read(directory) == changed)
        precondition(!files.fileExists(atPath: NoteFiles.noteURL(directory, "../危险").path))
        let trash = directory.appendingPathComponent("trash").appendingPathComponent(String(NoteFiles.filename("../危险").dropLast(3)))
        let deleted = try files.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)
        check(deleted.count == 1)
        check(try String(contentsOf: deleted[0], encoding: .utf8) == "version 7")
        check(try Data(contentsOf: sentinel) == Data("untouched".utf8))
        let savedIndex = try Data(contentsOf: NoteFiles.index(directory))
        try Data("invalid".utf8).write(to: NoteFiles.index(directory), options: .atomic)
        do { _ = try NoteFiles.read(directory); fatalError("corrupt index must not load") } catch {}
        let rebuilt = try NoteFiles.rebuildIndex(directory)
        check(rebuilt.notes.map(\.content) == ["second"])
        check(try NoteFiles.read(directory) == rebuilt)
        let preserved = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("index-before-rebuild-") }
        check(preserved.count == 1)
        check(try Data(contentsOf: preserved[0]) == Data("invalid".utf8))
        // Only the newest three archives stay; old undated names go first.
        for name in ["index-before-rebuild-5B72000A-598F-4ED4-8224-B3F48897AE10.json", "index-before-rebuild-20250101-000000-A.json", "index-before-rebuild-20260101-000000-B.json", "index-before-rebuild-20270101-000000-C.json"] {
            try Data("old".utf8).write(to: directory.appendingPathComponent(name))
        }
        NoteFiles.pruneIndexArchives(directory)
        let kept = try files.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix("index-before-rebuild-") }.sorted()
        check(kept.count == 3 && kept.contains("index-before-rebuild-20270101-000000-C.json") && kept.contains(preserved[0].lastPathComponent) && !kept.contains("index-before-rebuild-20250101-000000-A.json") && !kept.contains { $0.hasPrefix("index-before-rebuild-5B72") })
        for name in kept where name != preserved[0].lastPathComponent { try files.removeItem(at: directory.appendingPathComponent(name)) }
        try savedIndex.write(to: NoteFiles.index(directory), options: .atomic)
        try files.removeItem(at: untouched)
        do { try NoteFiles.save(changed, directory: directory, backupLimit: 2); fatalError("missing note must not be overwritten") } catch {}
        check(try Data(contentsOf: NoteFiles.index(directory)) == savedIndex)
        try Data("second".utf8).write(to: untouched)
        let custom = root.appendingPathComponent("custom")
        try files.createDirectory(at: custom, withIntermediateDirectories: true)
        var stale = changed; stale.notes[0].content = "stale"
        do { try NoteFiles.copy(stale, from: directory, to: custom); fatalError("stale snapshot must not be copied") } catch NoteStorageError.invalidSnapshot {}
        check(!files.fileExists(atPath: NoteFiles.index(custom).path))
        // User snippets live next to the notes and move with them.
        check(try NoteFiles.readSnippets(directory).isEmpty)
        let snippets = [UserSnippet(trigger: "addr", content: "Home\nStreet 1"), UserSnippet(trigger: "addr", content: "Office", enabled: false), UserSnippet(trigger: "sig", content: "— {date}")]
        try NoteFiles.writeSnippets(snippets, to: directory)
        check(try NoteFiles.readSnippets(directory) == snippets)
        check(UserSnippet.isValidTrigger("addr") && UserSnippet.isValidTrigger("a-1") && !UserSnippet.isValidTrigger("Addr") && !UserSnippet.isValidTrigger("1a") && !UserSnippet.isValidTrigger("a b") && !UserSnippet.isValidTrigger(""))
        try NoteFiles.copy(changed, from: directory, to: custom)
        check(try NoteFiles.read(custom) == changed)
        check(try NoteFiles.readSnippets(custom) == snippets)
        let copiedBackup = custom.appendingPathComponent("backups").appendingPathComponent(backupDir.lastPathComponent)
        check(try files.contentsOfDirectory(atPath: copiedBackup.path).count == 4)
        for version in try versions() { check(try Data(contentsOf: version) == Data(contentsOf: copiedBackup.appendingPathComponent(version.lastPathComponent))) }
        let copiedTrash = custom.appendingPathComponent("trash").appendingPathComponent(trash.lastPathComponent)
        check(try files.contentsOfDirectory(atPath: copiedTrash.path).count == 1)
        check(try Data(contentsOf: deleted[0]) == Data(contentsOf: copiedTrash.appendingPathComponent(deleted[0].lastPathComponent)))
        check(try files.contentsOfDirectory(atPath: custom.path).contains(where: { $0.hasPrefix("index-before-rebuild-") }))
        do { try NoteFiles.copy(changed, from: directory, to: custom); fatalError("existing target must not be overwritten") } catch NoteStorageError.destinationExists {}
        for language in Localization.supported {
            let resource = URL(fileURLWithPath: "Resources/Onboarding.\(language).json")
            let contents = try Onboarding.contents(data: Data(contentsOf: resource))
            let onboarding = try Onboarding.snapshot(data: Data(contentsOf: resource))
            check(onboarding.notes.map(\.content) == [contents[0]])
            check(onboarding.selected == onboarding.notes.first?.id)
            check(Set(onboarding.notes.map(\.id)).count == onboarding.notes.count)
        }
        do { _ = try Onboarding.snapshot(data: Data("[]".utf8)); fatalError("empty guide file must be rejected") } catch OnboardingError.unavailable {}
        try scriptsMigration(root: root, snapshot: changed)
        try migrationRollback(root: root, snapshot: atSameTime("initial"))
        try migrationRoots(root: root, snapshot: atSameTime("sample"))
        print("Storage creation, copy, per-note writes, backup retention and trash passed")
    }

    private static func scriptsMigration(root: URL, snapshot: NoteSnapshot) throws {
        let files = FileManager.default
        let source = root.appendingPathComponent("with-scripts")
        let scripts = source.appendingPathComponent("scripts")
        let lib = scripts.appendingPathComponent("lib")
        let outside = root.appendingPathComponent("outside")
        let payload = Data([0, 1, 2, 255])
        try payload.write(to: outside)
        try files.createDirectory(at: lib, withIntermediateDirectories: true)
        for name in ["bad.js", ".draft", "lib/test.js", "lib/asset.bin"] {
            try payload.write(to: scripts.appendingPathComponent(name))
        }
        let target = root.appendingPathComponent("migration")
        try NoteFiles.create(snapshot, in: target, migratingFrom: source)
        try NoteFiles.create(snapshot, in: source)
        let copied = root.appendingPathComponent("copied")
        try NoteFiles.copy(snapshot, from: source, to: copied)
        for folder in [target, copied, source] {
            guard try !files.contentsOfDirectory(atPath: folder.path).contains(where: { $0.hasPrefix(".inkflit-") }) else {
                fatalError("unexpected staging folder after normal success")
            }
            guard try NoteFiles.read(folder) == snapshot else { fatalError("snapshot") }
            for name in ["bad.js", ".draft", "lib/test.js", "lib/asset.bin"] {
                guard try Data(contentsOf: folder.appendingPathComponent("scripts/" + name)) == payload else {
                    fatalError("missing script asset")
                }
            }
        }
        // The caller switches stores only if the migration returns successfully.
        let script = Data("/**\n{\"api\":1,\"name\":\"Sample\"}\n**/\nfunction main(state) {}".utf8)
        try script.write(to: scripts.appendingPathComponent("sample.js"))
        for copying in [false, true] {
            var active = source
            let destination = root.appendingPathComponent("published-\(copying)")
            let unexpected = Data("foreign content".utf8)
            var retained: URL?
            func interfere(_ stage: URL) {
                guard files.fileExists(atPath: NoteFiles.index(destination).path),
                      stage.lastPathComponent.hasPrefix(".inkflit-") else { fatalError("not published") }
                let file = stage.appendingPathComponent("foreign")
                do { try unexpected.write(to: file, options: .withoutOverwriting) }
                catch { fatalError("could not inject staging file") }
                retained = file
            }
            if copying { try NoteFiles.copy(snapshot, from: active, to: destination, afterInstall: interfere) }
            else { try NoteFiles.create(snapshot, in: destination, migratingFrom: active, afterInstall: interfere) }
            active = destination
            guard let retained, try Data(contentsOf: retained) == unexpected else { fatalError("foreign data lost") }
            for folder in [active, source] {
                guard try NoteFiles.read(folder) == snapshot,
                      try Data(contentsOf: folder.appendingPathComponent("scripts/sample.js")) == script else {
                    fatalError("published or original store damaged")
                }
            }
        }
        print("PASS create and copy switch stores after publication and preserve unexpected staging data")
        let conflict = root.appendingPathComponent("conflict")
        try files.createDirectory(at: conflict, withIntermediateDirectories: true)
        let existing = conflict.appendingPathComponent("scripts")
        for kind in ["folder", "file", "dangling"] {
            switch kind {
            case "folder": try files.createDirectory(at: existing, withIntermediateDirectories: false)
            case "file": try payload.write(to: existing)
            default: try files.createSymbolicLink(atPath: existing.path, withDestinationPath: "missing")
            }
            do { try NoteFiles.copy(snapshot, from: source, to: conflict); fatalError("overwritten") }
            catch NoteStorageError.destinationExists {}
            guard try files.contentsOfDirectory(atPath: conflict.path) == ["scripts"] else { fatalError("partial copy") }
            try files.removeItem(at: existing)
        }
        let link = lib.appendingPathComponent("link")
        for hard in [true, false] {
            if hard { try files.linkItem(at: outside, to: link) }
            else { try files.createSymbolicLink(at: link, withDestinationURL: outside) }
            do { try NoteFiles.copy(snapshot, from: source, to: conflict); fatalError("link copied") }
            catch NoteStorageError.unsafeScript("scripts/lib/link") {}
            guard try files.contentsOfDirectory(atPath: conflict.path).isEmpty else { fatalError("stage leak") }
            try files.removeItem(at: link)
        }
        do { try NoteFiles.copy(snapshot, from: source, to: lib); fatalError("recursive copy") }
        catch NoteStorageError.destinationExists {}
        let stage = conflict.appendingPathComponent("stage")
        try NoteFiles.create(snapshot, in: stage)
        var migration = try NoteMigration(from: source, stage: stage, destination: conflict)
        try migration.stageScripts()
        do {
            try migration.install {
                try payload.write(to: lib.appendingPathComponent("unsaved.js"))
            }
            fatalError("changed scripts")
        } catch NoteStorageError.invalidScripts {}
        guard try files.contentsOfDirectory(atPath: conflict.path) == ["stage"],
              try NoteFiles.read(stage) == snapshot else { fatalError("failed to roll back partial migration") }
        try files.removeItem(at: stage)
        try files.removeItem(at: scripts)
        try files.createSymbolicLink(at: scripts, withDestinationURL: outside)
        do { try NoteFiles.copy(snapshot, from: source, to: conflict); fatalError("redirected root") }
        catch NoteStorageError.unsafeScript("scripts/") {}
        guard try Data(contentsOf: outside) == payload else { fatalError("outside changed") }
        print("PASS scripts copy, initial migration, conflicts, links, concurrent save and rollback")
    }

    private static func migrationRollback(root: URL, snapshot: NoteSnapshot) throws {
        let files = FileManager.default
        let source = root.appendingPathComponent("rollback-source")
        try NoteFiles.create(snapshot, in: source)
        try files.createDirectory(at: source.appendingPathComponent("scripts"), withIntermediateDirectories: false)
        let sentinel = root.appendingPathComponent("other-data")
        let bytes = Data("changed".utf8)
        try bytes.write(to: sentinel)

        for copying in [false, true] {
            for kind in ["ordinary", "added", "edited", "replaced", "hard", "symlink", "directory",
                         "stage-folder", "stage-link", "stage-file", "root"] {
                let target = root.appendingPathComponent("rollback-\(copying)-\(kind)")
                let note = NoteFiles.noteURL(target, "n")
                let notes = target.appendingPathComponent("notes")
                let extra = notes.appendingPathComponent("external")
                let displaced = root.appendingPathComponent(UUID().uuidString)
                var staged: URL?
                var reached = false
                func interfere() throws {
                    reached = true
                    guard let stage = try files.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
                        .first(where: { $0.lastPathComponent.hasPrefix(".inkflit-") }) else { fatalError("stage") }
                    staged = stage
                    switch kind {
                    case "added": try bytes.write(to: extra)
                    case "edited":
                        let old = try files.attributesOfItem(atPath: note.path)
                        let handle = try FileHandle(forWritingTo: note)
                        try handle.write(contentsOf: bytes)
                        try handle.close()
                        try files.setAttributes([.modificationDate: old[.modificationDate]!], ofItemAtPath: note.path)
                        let now = try files.attributesOfItem(atPath: note.path)
                        guard old[.systemFileNumber] as? NSNumber == now[.systemFileNumber] as? NSNumber,
                              old[.size] as? NSNumber == now[.size] as? NSNumber else { fatalError("in-place write") }
                    case "replaced": try bytes.write(to: note, options: .atomic)
                    case "hard", "symlink":
                        try files.removeItem(at: note)
                        if kind == "hard" { try files.linkItem(at: sentinel, to: note) }
                        else { try files.createSymbolicLink(at: note, withDestinationURL: sentinel) }
                    case "directory":
                        try files.moveItem(at: notes, to: displaced)
                        try files.createDirectory(at: notes, withIntermediateDirectories: false)
                        try bytes.write(to: extra)
                    case "stage-folder", "stage-link":
                        try files.moveItem(at: stage, to: displaced)
                        if kind == "stage-folder" { try files.createDirectory(at: stage, withIntermediateDirectories: false) }
                        else { try files.createSymbolicLink(at: stage, withDestinationURL: displaced) }
                        try bytes.write(to: stage.appendingPathComponent("external"))
                    case "stage-file": try bytes.write(to: stage.appendingPathComponent("external"))
                    case "root":
                        try files.moveItem(at: target, to: displaced)
                        try files.createDirectory(at: target, withIntermediateDirectories: false)
                        try bytes.write(to: target.appendingPathComponent("external"))
                    default: break
                    }
                    if copying {
                        // Trigger RENAME_EXCL after scripts/ is published.
                        try bytes.write(to: NoteFiles.index(target), options: .withoutOverwriting)
                    } else { throw NoteStorageError.outsideChange }
                }

                do {
                    if copying { try NoteFiles.copy(snapshot, from: source, to: target, beforeIndex: interfere) }
                    else { try NoteFiles.create(snapshot, in: target, migratingFrom: source, beforeIndex: interfere) }
                    fatalError("unexpected migration success")
                } catch NoteStorageError.rollback where kind != "ordinary" {
                    guard NoteStorageError.rollback.localizedDescription == L("scripts.rollback") else { fatalError("rollback warning") }
                } catch NoteStorageError.destinationExists where copying && kind == "ordinary" {
                } catch NoteStorageError.outsideChange where !copying && kind == "ordinary" {}
                guard reached, try Data(contentsOf: sentinel) == bytes else { fatalError("outside data") }
                if copying, try Data(contentsOf: NoteFiles.index(target)) != bytes { fatalError("conflicting index") }
                if kind.hasPrefix("stage-") {
                    guard try Data(contentsOf: staged!.appendingPathComponent("external")) == bytes else { fatalError("foreign stage") }
                } else if kind == "root" {
                    guard try Data(contentsOf: target.appendingPathComponent("external")) == bytes,
                          try Data(contentsOf: NoteFiles.noteURL(displaced, "n")) == Data("initial".utf8) else { fatalError("root swap") }
                } else {
                    let remaining = try files.contentsOfDirectory(atPath: target.path).filter { $0 != "index.json" }
                    guard remaining == (kind == "ordinary" ? [] : ["notes"]) else { fatalError("partial rollback \(kind)") }
                    if kind != "ordinary" {
                        let preserved = kind == "added" || kind == "directory" ? extra : note
                        guard try Data(contentsOf: preserved) == bytes else { fatalError("lost \(kind)") }
                    }
                }
            }
        }
        guard try NoteFiles.read(source) == snapshot else { fatalError("source changed") }
        print("PASS create and copy cleanup after conflict, in-place edits, replacements, links and stage/root swaps")
    }

    private static func migrationRoots(root: URL, snapshot: NoteSnapshot) throws {
        let files = FileManager.default
        let source = root.appendingPathComponent("root-source")
        let target = root.appendingPathComponent("root-target")
        let parent = root.appendingPathComponent("root-parent-link")
        let src = parent.appendingPathComponent("source-link")
        let dst = parent.appendingPathComponent("target-link")
        try files.createSymbolicLink(at: parent, withDestinationURL: root)
        try NoteFiles.create(snapshot, in: source)
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: src, withDestinationURL: source)
        try files.createSymbolicLink(at: dst, withDestinationURL: target)
        let scripts = target.appendingPathComponent("scripts")
        try files.createDirectory(at: scripts, withIntermediateDirectories: false)
        do { try NoteFiles.copy(snapshot, from: src, to: dst); fatalError("adopted foreign scripts") }
        catch NoteStorageError.destinationExists {}
        do { try NoteFiles.create(snapshot, in: dst, migratingFrom: src); fatalError("adopted foreign scripts") }
        catch NoteStorageError.destinationExists {}
        try files.removeItem(at: scripts)
        do {
            try NoteFiles.copy(snapshot, from: src, to: dst, beforeIndex: {
                try files.createDirectory(at: scripts, withIntermediateDirectories: false)
            })
            fatalError("late scripts conflict")
        } catch NoteStorageError.destinationExists {}
        guard try files.contentsOfDirectory(atPath: target.path) == ["scripts"] else { fatalError("late conflict rollback") }
        try files.removeItem(at: scripts)
        let fresh = parent.appendingPathComponent("new/subdirectory")
        try NoteFiles.copy(snapshot, from: src, to: fresh)
        guard try NoteFiles.read(fresh) == snapshot, !files.fileExists(atPath: fresh.appendingPathComponent("scripts").path) else {
            fatalError("absent scripts")
        }
        let library = source.appendingPathComponent("scripts/lib")
        try files.createDirectory(at: library, withIntermediateDirectories: true)
        let sample = Data("private-body".utf8)
        try sample.write(to: library.appendingPathComponent("fixture.js"))
        try NoteFiles.copy(snapshot, from: src, to: dst)
        guard try Data(contentsOf: scripts.appendingPathComponent("lib/fixture.js")) == sample,
              try NoteFiles.read(target) == snapshot else { fatalError("linked roots") }

        let broken = root.appendingPathComponent("missing-link")
        try files.createSymbolicLink(atPath: broken.path, withDestinationPath: "missing")
        do { try NoteFiles.copy(snapshot, from: src, to: broken); fatalError("unavailable root") }
        catch NoteStorageError.rootUnavailable {}
        let attempted = root.appendingPathComponent("unsafe-target")
        let unsafe = library.appendingPathComponent("bad\n\u{202e}%@.js")
        let sentinel = root.appendingPathComponent("private-target")
        try sample.write(to: sentinel)
        let escaped = "scripts/lib/bad\\u{a}\\u{202e}%@.js"
        for kind in ["symlink", "hardlink", "fifo", "device"] {
            switch kind {
            case "symlink": try files.createSymbolicLink(at: unsafe, withDestinationURL: sentinel)
            case "hardlink": try files.linkItem(at: sentinel, to: unsafe)
            case "fifo": guard mkfifo(unsafe.path, 0o600) == 0 else { fatalError("fifo") }
            default: break
            }
            do {
                if kind == "device" {
                    var info = stat()
                    guard lstat(sentinel.path, &info) == 0 else { fatalError("fixture") }
                    try NoteMigration.validateScriptItem(ScriptStamp(info), on: info.st_dev ^ 1,
                                                         relative: "scripts/lib/" + unsafe.lastPathComponent)
                } else { try NoteFiles.copy(snapshot, from: src, to: attempted) }
                fatalError("unsafe \(kind)")
            } catch NoteStorageError.unsafeScript(let relative) {
                guard relative == escaped else { fatalError("unescaped path") }
                let error = NoteStorageError.unsafeScript(relative)
                guard error.localizedDescription.contains(relative) else { fatalError("path missing") }
                for language in Localization.supported {
                    let format = Localization.catalog["scripts.unsafeItem"]![language]!
                    let message = String(format: format, relative)
                    guard message.contains(relative), !message.contains(root.path), !message.contains("private-target"),
                          !message.contains("private-body"), !message.contains("\n"), !message.contains("\u{202e}") else {
                        fatalError("unsafe diagnostic")
                    }
                }
            }
            if kind != "device" { try files.removeItem(at: unsafe) }
            guard try files.contentsOfDirectory(atPath: attempted.path).isEmpty else { fatalError("failed cleanup") }
        }
        print("PASS trusted aliases, no-script migration, root errors, four-language relative path and privacy checks")
    }
}

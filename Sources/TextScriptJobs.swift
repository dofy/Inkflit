import Foundation
import WebKit

/// One task per note, owned by the application, independent of editor views.
/// A job can hold a sealed note and runner input, never a NoteCipher.
@MainActor
final class TextScriptJobs {
    private final class Job {
        let id = UUID().uuidString
        let root: URL
        let original: StoredNote
        let ranges: [ScriptRange]
        let scriptID: String
        let cancellation = ScriptCancellation()
        var task: Task<Void, Never>?
        var edit: TextScriptEdit?
        var status = "script.done"
        var message: String?
        var finishing = false
        var protected: Bool { original.content.hasPrefix(NoteCipher.prefix) }

        init(root: URL, original: StoredNote, ranges: [ScriptRange], scriptID: String) {
            self.root = root
            self.original = original
            self.ranges = ranges
            self.scriptID = scriptID
        }

        func cancel() {
            cancellation.cancel()
            task?.cancel()
            message = nil
            edit = nil
        }
    }

    private unowned let app: AppDelegate
    private var jobs = [String: Job]()
    private var notices = [String: [String: Any]]()
    private var root: URL { app.storageURL.deletingLastPathComponent() }

    init(app: AppDelegate) { self.app = app }
    #if INKFLIT_NATIVE_TEST
    func running(_ id: String) -> Bool { jobs[id] != nil }
    #endif

    // Remove the capability to write or display private results for a deleted
    // note even if an undo or external restore reuses its ID before completion.
    func reconcile(before: NoteSnapshot, after: NoteSnapshot) {
        guard !jobs.isEmpty || !notices.isEmpty else { return }
        for id in Set(jobs.keys).union(notices.keys) {
            guard let previous = before.notes.first(where: { $0.id == id }) else { continue }
            if let current = after.notes.first(where: { $0.id == id && $0.created == previous.created }) {
                if previous.content.hasPrefix(NoteCipher.prefix) != current.content.hasPrefix(NoteCipher.prefix) {
                    locked(id)
                }
                continue
            }
            notices.removeValue(forKey: id)
            if let job = jobs.removeValue(forKey: id) {
                job.cancel()
                app.scriptNotifications.post(status: "script.conflict", noteID: id, root: job.root)
            }
        }
    }

    func cancelAll(changingStore: Bool = false) {
        for job in jobs.values {
            job.cancel()
            if changingStore {
                app.scriptNotifications.post(status: "script.conflict", noteID: job.original.id, root: job.root)
            }
        }
        jobs.removeAll()
        notices.removeAll()
    }

    func locked(_ id: String? = nil) {
        let ids = id.map { [$0] } ?? jobs.values.filter(\.protected).map { $0.original.id }
        for key in ids {
            notices.removeValue(forKey: key)
            guard let job = jobs.removeValue(forKey: key) else { continue }
            job.cancel()
            app.scriptNotifications.post(status: "script.locked", noteID: key, root: job.root)
        }
        // Drop deferred private messages as soon as the unlock session ends.
        if id == nil && !notices.isEmpty {
            for note in app.saves.current?.notes ?? [] where note.content.hasPrefix(NoteCipher.prefix) {
                notices.removeValue(forKey: note.id)
            }
        }
    }

    func receive(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard app.usesNoteFiles, !app.terminationPending else { reply(nil, "unavailable"); return }
        let directory = root
        switch body["action"] as? String {
        case "closed":
            app.scripts.paletteVisible = false
            reply(nil, nil)
        case "list":
            app.scripts.paletteVisible = true
            Task {
                let rows = await app.scripts.available(in: directory)
                reply(root == directory ? rows.map(\.row) : [], nil)
            }
        case "notice":
            guard let id = body["noteId"] as? String, notices[id] != nil, app.window.isVisible,
                  let snapshot = app.saves.current, snapshot.selected == id,
                  let note = snapshot.notes.first(where: { $0.id == id }),
                  !note.content.hasPrefix(NoteCipher.prefix) || app.scriptCipher(id) != nil else {
                reply(nil, nil); return
            }
            reply(notices.removeValue(forKey: id), nil)
        case "runTextScript":
            start(body, reply: reply)
        default: reply(nil, "unavailable")
        }
    }

    private func start(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard Set(body.keys) == ["action", "scriptId", "noteId", "revision", "fullText", "ranges"],
              let id = body["noteId"] as? String, let scriptID = body["scriptId"] as? String,
              let text = body["fullText"] as? String, let raw = body["ranges"] as? [[String: Any]],
              !raw.isEmpty, raw.count <= ScriptLimits.items,
              let data = try? JSONSerialization.data(withJSONObject: raw),
              let ranges = try? JSONDecoder().decode([ScriptRange].self, from: data) else {
            reply("script.unavailable", nil); return
        }
        guard jobs[id] == nil else { reply("script.busy", nil); return }
        guard text.utf8.count <= ScriptLimits.bytes else { reply("script.limit", nil); return }
        guard !app.saves.reloading, body["revision"] as? Int == app.saves.currentRevision,
              let snapshot = app.saves.current, snapshot.selected == id,
              let note = snapshot.notes.first(where: { $0.id == id }) else {
            reply("script.conflict", nil); return
        }
        let job = Job(root: root, original: note, ranges: ranges, scriptID: scriptID)
        var source = note.content
        if job.protected {
            guard let plain = try? app.scriptCipher(id)?.openNote(note.content) else {
                reply("script.locked", nil); return
            }
            source = plain
        }
        guard TextScriptEdit.normalize(source).utf8.elementsEqual(text.utf8) else {
            reply("script.conflict", nil); return
        }
        jobs[id] = job
        job.task = Task { [self, source] in
            let entries = await app.scripts.available(in: job.root)
            guard jobs[id] === job, job.root == root else { reply("script.unavailable", nil); return }
            guard let entry = entries.first(where: { $0.id == job.scriptID }),
                  !app.scripts.preferences.disabled.contains(entry.script.preferenceKey) else {
                jobs.removeValue(forKey: id)
                reply("script.missing", nil); return
            }
            let request = ScriptRequest(notesDirectory: job.root, script: entry.script, fullText: text, ranges: job.ranges)
            guard (try? request.validate()) != nil else {
                jobs.removeValue(forKey: id)
                reply("script.unavailable", nil); return
            }
            reply("ok", nil)
            app.scriptNotifications.requestAccess()
            do {
                let manager = ScriptManager(notesDirectory: job.root)
                let result = try await manager.run(entry.script, fullText: text, ranges: job.ranges,
                                                   expectedVersion: entry.version)
                let edit = await Task.detached(priority: .userInitiated) {
                    TextScriptEdit(request: request, result: result, source: source)
                }.value
                guard !Task.isCancelled else { return }
                job.edit = edit
                if edit == nil { job.status = "script.markers" }
                else if !result.errors.isEmpty { job.status = "script.warning" }
                let messages = result.errors + result.infos
                if !messages.isEmpty { job.message = messages.joined(separator: "\n") }
            } catch let exception as ScriptException {
                let detail = exception.forUnlockedNote
                job.status = "script.failed"
                job.message = [detail.name, detail.line.map { "#\($0)" }, detail.reason].compactMap { $0 }.joined(separator: " · ")
            } catch ScriptFailure.timeout { job.status = "script.timeout" }
            catch ScriptFailure.inputTooLarge, ScriptFailure.outputTooLarge, ScriptFailure.memoryLimit { job.status = "script.limit" }
            catch { job.status = "script.failed" }
            guard jobs[id] === job, !Task.isCancelled else { return }
            app.web.callAsyncJavaScript("window.finishTextScript(job, note)",
                                        arguments: ["job": job.id, "note": id], in: nil, in: .page) { [weak self] _ in
                guard let self, self.jobs[id] === job, !job.finishing else { return }
                self.jobs.removeValue(forKey: id)
                self.app.scriptNotifications.post(status: "script.conflict", noteID: id, root: job.root)
            }
        }
    }

    /// Called only by the editor's synchronous result prompt. Wait for every
    /// previously submitted revision before comparing the original snapshot.
    func finish(_ data: Data, reply: @escaping (String?) -> Void) {
        struct Receipt: Decodable { let jobId: String; let revision: Int }
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              let job = jobs.values.first(where: { $0.id == receipt.jobId }), !job.finishing,
              job.root == root, !app.terminationPending else { reply(nil); return }
        job.finishing = true
        let id = job.original.id
        app.saves.submit(nil) { [self] saved, _ in
            guard jobs[id] === job, job.root == root, !app.terminationPending else { reply(nil); return }
            guard saved, let edit = job.edit else {
                if !saved { job.status = "script.conflict" }
                deliver(job, reply: reply)
                return
            }
            var next = job.original
            if job.protected {
                guard let cipher = app.scriptCipher(id), let source = try? cipher.openNote(next.content) else {
                    locked(id); reply(nil); return
                }
                if !edit.content.utf8.elementsEqual(source.utf8) {
                    guard let sealed = try? cipher.sealNote(edit.content) else { locked(id); reply(nil); return }
                    next.content = sealed
                }
            } else { next.content = edit.content }
            if next != job.original { next.updated = ISO8601DateFormatter().string(from: Date()) }
            app.saves.commitScript(next, replacing: job.original, revision: receipt.revision,
                                   root: job.root, cancellation: job.cancellation) { [self] committed in
                guard jobs[id] === job else {
                    // Revocation can arrive after the atomic index swap but
                    // before its main-thread acknowledgement. Keep the paused
                    // store in sync without returning any decrypted data.
                    if committed, next != job.original, root == job.root {
                        reply(app.javaScriptJSON(["patch": patch(job, next, edit, selected: false)]))
                    } else { reply(nil) }
                    return
                }
                if !committed { job.status = "script.conflict" }
                deliver(job, changed: committed && next != job.original ? next : nil, reply: reply)
            }
        }
    }

    private func patch(_ job: Job, _ changed: StoredNote, _ edit: TextScriptEdit, selected: Bool) -> [String: Any] {
        var patch: [String: Any] = ["noteId": changed.id, "content": changed.content, "updated": changed.updated]
        if !job.protected || selected {
            patch["ranges"] = job.ranges.map { ["from": $0.from, "to": $0.to] }
            patch["results"] = edit.results
        }
        return patch
    }

    private func deliver(_ job: Job, changed: StoredNote? = nil, reply: (String?) -> Void) {
        let id = job.original.id
        jobs.removeValue(forKey: id)
        let selected = app.saves.current?.selected == id
        let foreground = selected && app.window.isVisible && !app.hidePending
        var result = [String: Any]()
        if let changed, let edit = job.edit {
            result["patch"] = patch(job, changed, edit, selected: selected)
        }
        var notice: [String: Any] = ["noteId": id, "status": job.status]
        let copy = job.status == "script.conflict" ? job.edit?.content : job.message
        notice["message"] = copy.map { String(decoding: $0.utf16.prefix(181), as: UTF16.self) }
        notice["copy"] = copy
        if foreground {
            result["notice"] = notice
        } else {
            if notice["copy"] != nil { notices[id] = notice }
            app.scriptNotifications.post(status: job.status, noteID: id, root: job.root)
        }
        reply(app.javaScriptJSON(result))
    }
}

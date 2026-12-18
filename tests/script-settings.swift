import Foundation

/// Pure CLI fixtures. The syntax checker and all desktop actions are doubles.
/// Never handle --script-runner, create NSApplication, or use the real store.
@main struct ScriptSettingsTests {
    static let files = FileManager.default

    static func check(_ condition: Bool, line: Int = #line) {
        if !condition { fatalError("script-settings.swift:\(line)") }
    }
    static func rejects(_ operation: () throws -> Void, line: Int = #line) {
        do { try operation(); fatalError("expected rejection at \(line)") } catch {}
    }

    @MainActor static func main() async throws {
        guard CommandLine.arguments.count == 1 else { exit(2) }
        let root = files.temporaryDirectory.appendingPathComponent("script-settings-\(UUID())")
        let notes = root.appendingPathComponent("notes")
        let resources = root.appendingPathComponent("resources")
        let scripts = notes.appendingPathComponent("scripts")
        let bundled = resources.appendingPathComponent("scripts")
        try files.createDirectory(at: notes, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: bundled, withIntermediateDirectories: true)
        let suite = "script-settings-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var edits = [URL](), trashed = [URL](), reveals = [URL]()
        func actions(_ folder: ScriptFolder) -> ScriptActions {
            ScriptActions(folder: folder, editor: { edits.append($0) },
                          trash: { trashed.append($0) }, reveal: { reveals.append($0) })
        }
        let fresh = actions(ScriptFolder(notes))
        var selection: ScriptID?
        try fresh.create(description: "Uppercase") { selection = $0 }
        check(selection == .user("New Script.js"))
        check(edits.count == 1 && edits[0].lastPathComponent == "New Script.js")
        let original = scripts.appendingPathComponent("New Script.js")
        let template = try String(contentsOf: original, encoding: .utf8)
        let metadata = try ScriptMetadata.parse(template)
        check(metadata.api == 1 && metadata.name == "New Script" && metadata.description == "Uppercase")
        check(template.contains("function main(state)"))
        let outside = root.appendingPathComponent("outside")
        let sentinel = Data("outside".utf8)
        try sentinel.write(to: outside)
        try files.createSymbolicLink(at: scripts.appendingPathComponent("New Script 2.js"), withDestinationURL: outside)
        try actions(ScriptFolder(notes)).create(description: "Another") { selection = $0 }
        check(selection == .user("New Script 3.js"))
        check(try String(contentsOf: original, encoding: .utf8) == template)
        try files.linkItem(at: outside, to: scripts.appendingPathComponent("hard.js"))
        let operations = actions(ScriptFolder(notes))
        let id = ScriptID.user("New Script.js")
        try operations.showDirectory()
        check(reveals.count == 1 && reveals[0].lastPathComponent == "scripts")
        try operations.openEditor(id)
        check(edits.count == 3 && edits.last?.lastPathComponent == id.file)
        try operations.moveToTrash(id, confirmed: false)
        check(trashed.isEmpty)
        try operations.moveToTrash(id, confirmed: true)
        check(trashed.count == 1 && trashed[0].lastPathComponent == id.file)
        let failed = ScriptActions(folder: operations.folder, editor: { _ in throw ScriptFailure.launch },
                                   trash: { _ in throw ScriptFailure.transport }, reveal: { _ in throw ScriptFailure.launch })
        rejects { try failed.openEditor(id) }
        rejects { try failed.moveToTrash(id, confirmed: true) }
        check(try String(contentsOf: original, encoding: .utf8) == template)
        for bad in [ScriptID.bundled(id.file), .user("New Script 2.js"), .user("hard.js"),
                    .user("../outside.js"), .user(outside.path), .user("lib/test.js"), .user(".js"), .user("a\0.js")] {
            rejects { try operations.openEditor(bad) }
            rejects { try operations.moveToTrash(bad, confirmed: true) }
        }
        try Data(template.utf8).write(to: original, options: .atomic)
        rejects { try operations.openEditor(id) }
        rejects { try operations.moveToTrash(id, confirmed: true) }
        check(trashed.count == 1 && edits.count == 3)
        let current = actions(ScriptFolder(notes))
        try Data((template + "// in-place").utf8).write(to: original)
        rejects { try current.moveToTrash(id, confirmed: true) }
        check(trashed.count == 1)
        var preserved: ScriptID?
        rejects { try failed.create(description: "Editor unavailable") { preserved = $0 } }
        check(preserved == .user("New Script 4.js"))
        let preservedURL = scripts.appendingPathComponent("New Script 4.js")
        check(try ScriptMetadata.parse(String(contentsOf: preservedURL, encoding: .utf8)).api == 1)
        try files.removeItem(at: preservedURL)
        check(try Data(contentsOf: outside) == sentinel)
        print("PASS exclusive template, editor, Finder, confirmation, trash failure, links, traversal and replacement")

        let fixture = "/**\n{\"name\":\"Override\",\"api\":1,\"icon\":\"HTML\"}\n**/\nfunction main(s) {}"
        func write(_ file: String, _ text: String) throws {
            try Data(text.utf8).write(to: scripts.appendingPathComponent(file), options: .atomic)
        }
        try Data(fixture.utf8).write(to: bundled.appendingPathComponent("override.js"))
        try write("override.js", fixture)
        try write("missing.js", "/**\n{\"author\":\"secret sample\"}\n**/")
        try write("api.js", "/**\n{\"name\":\"bad\",\n\"api\":2}\n**/")
        try write("json.js", "/**\n{ malformed }\n**/")
        try write("broken.js", fixture + "\nconst }")
        try write("no-header.js", "throw Error('secret sample')")
        try linkedRoots(root: root, notes: notes, resources: resources, fixture: fixture)
        let load: @Sendable (URL) -> ScriptInventory = { directory in
            ScriptManager(notesDirectory: directory).inventory(resources: resources) { request in
                request.syntax.file == "broken.js" ? ScriptIssue(.token, 5) : nil
            }
        }
        let library = TextScriptLibrary(defaults: defaults, load: load)
        library.changeRoot(notes)
        let rows = await library.available(in: notes)
        let inventory = library.inventory!
        func problem(_ name: String) -> ScriptIssue? {
            inventory.items.first { $0.script.file == name }?.issue
        }
        check(problem("missing.js") == ScriptIssue(.name, 1))
        check(problem("api.js") == ScriptIssue(.api, 3))
        check(problem("json.js")?.reason == .json)
        check(problem("broken.js") == ScriptIssue(.token, 5))
        check(problem("no-header.js")?.reason == .header)
        check(problem("hard.js")?.reason == .read)
        for item in inventory.items where item.issue != nil {
            let encoded = String(decoding: try JSONEncoder().encode(item.issue), as: UTF8.self)
            check(!encoded.contains("secret") && !encoded.contains(root.path) && !encoded.contains("const"))
        }
        let user = rows.first { $0.label == "Override" }!
        check(rows.count == 3 && user.script == .user("override.js"))
        check(user.row["icon"] == "HTML")
        let builtin = inventory.items.first { !$0.script.user }!
        library.setEnabled(false, for: user)
        let persisted = ScriptPreferences(defaults: UserDefaults(suiteName: suite)!)
        check(persisted.disabled == [user.script.preferenceKey])
        let fallback = await library.available(in: notes)
        check(fallback.contains { $0.id == builtin.id } && !fallback.contains { $0.id == user.id })
        library.setEnabled(false, for: builtin)
        check(await library.available(in: notes).allSatisfy { $0.label != "Override" })
        library.setEnabled(true, for: user)
        check(await library.available(in: notes).contains { $0.id == user.id })
        try write("zzz.js", fixture + "\n// duplicate")
        let duplicate = await library.available(in: notes)
        check(duplicate.count == rows.count && duplicate.contains { $0.script == .user("zzz.js") })
        check(duplicate.allSatisfy { $0.id != user.id })
        try files.removeItem(at: scripts.appendingPathComponent("zzz.js"))
        try write("override.js", fixture + "\n// changed")
        check(await library.available(in: notes).allSatisfy { $0.id != user.id })
        check(persisted.disabled == [builtin.script.preferenceKey])
        print("PASS isolated metadata errors, redacted syntax double, user priority, disabled persistence and stale IDs")

        func waitFor(_ predicate: () -> Bool) async throws {
            for _ in 0..<80 {
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            fatalError("catalog did not refresh")
        }
        let other = root.appendingPathComponent("other")
        try files.createDirectory(at: other, withIntermediateDirectories: true)
        library.settingsVisible = true
        library.reload()
        library.changeRoot(other)
        check(await library.available(in: notes).isEmpty)
        try await waitFor { library.inventory?.folder.base == other }
        let otherScripts = other.appendingPathComponent("scripts")
        try files.createDirectory(at: otherScripts, withIntermediateDirectories: false)
        let new = otherScripts.appendingPathComponent("new.js")
        try Data(fixture.utf8).write(to: new)
        try await waitFor { library.inventory?.items.contains { $0.script == .user("new.js") } == true }
        try Data("invalid".utf8).write(to: new, options: .atomic)
        try await waitFor { library.inventory?.items.contains { $0.issue?.reason == .header } == true }
        try files.removeItem(at: new)
        try await waitFor { library.inventory?.items.count == 1 }
        library.settingsVisible = false
        let old = notes.appendingPathComponent("old")
        try files.moveItem(at: scripts, to: old)
        try files.createSymbolicLink(at: scripts, withDestinationURL: otherScripts)
        rejects { try operations.showDirectory() }
        rejects { try operations.openEditor(id) }
        rejects { try actions(ScriptFolder(notes)).create(description: "") { _ in } }
        check(try files.contentsOfDirectory(atPath: otherScripts.path).isEmpty)
        print("PASS automatic first creation, atomic save, removal, directory switch and stale Finder target")
    }

    private static func linkedRoots(root: URL, notes: URL, resources: URL, fixture: String) throws {
        let notesLink = root.appendingPathComponent("linked-notes")
        let bundleLink = root.appendingPathComponent("linked-resources")
        let parentLink = root.appendingPathComponent("linked-parent")
        try files.createSymbolicLink(at: notesLink, withDestinationURL: notes)
        try files.createSymbolicLink(at: bundleLink, withDestinationURL: resources)
        try files.createSymbolicLink(at: parentLink, withDestinationURL: root)
        let alias = parentLink.appendingPathComponent("linked-notes")
        let bundle = parentLink.appendingPathComponent("linked-resources")
        let inventory = ScriptManager(notesDirectory: alias).inventory(resources: bundle) { _ in nil }
        let reader = ScriptFiles(notesDirectory: alias, resources: bundle)
        let id = ScriptID.user("override.js")
        guard let user = inventory.items.first(where: { $0.script == id }),
              let builtin = inventory.items.first(where: { $0.script == .bundled("override.js") }) else {
            fatalError("trusted root alias missing")
        }
        let entry = try reader.executableSource(id, expectedVersion: user.version)
        check(entry.code == fixture)
        check(try reader.executableSource(builtin.script, expectedVersion: builtin.version).code == fixture)
        rejects { _ = try reader.executableSource(id, expectedVersion: builtin.version) }
        let scripts = notes.appendingPathComponent("scripts")
        let link = scripts.appendingPathComponent("lib")
        try files.createSymbolicLink(at: link, withDestinationURL: resources.appendingPathComponent("scripts"))
        rejects { _ = try reader.module("lib/override", from: entry) }
        rejects { _ = try reader.entrySource(.user("New Script 2.js")) }
        rejects { _ = try reader.entrySource(.user("hard.js")) }
        try files.removeItem(at: link)

        var edits = 0
        let actions = ScriptActions(folder: inventory.folder, editor: { _ in edits += 1 },
                                    trash: { _ in fatalError("stale trash") }, reveal: { _ in fatalError("stale Finder") })
        try actions.openEditor(id)
        try files.removeItem(at: notesLink)
        try files.createSymbolicLink(at: notesLink, withDestinationURL: resources)
        rejects { _ = try reader.executableSource(id, expectedVersion: user.version) }
        rejects { try actions.openEditor(id) }
        rejects { try actions.moveToTrash(id, confirmed: true) }
        rejects { try actions.showDirectory() }
        check(edits == 1)
        let other = root.appendingPathComponent("untrusted")
        try files.createDirectory(at: other, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: other.appendingPathComponent("scripts"), withDestinationURL: scripts)
        let redirected = ScriptFiles(notesDirectory: other, resources: other)
        rejects { _ = try redirected.executableSource(id, expectedVersion: user.version) }
        rejects { _ = try redirected.entrySource(builtin.script) }
        print("PASS linked note and bundle roots, real pre-execution source/version checks and rejected redirects")
    }
}

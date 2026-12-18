import Darwin
import Foundation

@main struct ScriptTests {
    // Only this test executable recognizes the fake peers. Run them under the
    // same file actions, empty environment and deadline as a real runner.
    static func peer() throws -> Never {
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        switch URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent {
        case "duplex":
            try output.write(contentsOf: Data(repeating: 1, count: 1024 * 1024))
            guard try input.readToEnd()?.count == ScriptLimits.bytes,
                  CommandLine.arguments.count == 2, getenv("INKFLIT_TEST_SECRET") == nil else { exit(1) }
        case "stall":
            sleep(5)
        case "close":
            try input.close()
            sleep(5)
        case "exit":
            _ = try input.readToEnd()
            exit(7)
        case "flood":
            try output.write(contentsOf: Data(repeating: 1, count: ScriptLimits.bytes + 1))
        case "malformed":
            _ = try input.readToEnd()
            try output.write(contentsOf: Data("{bad".utf8))
        default:
            ScriptRunner.run()
        }
        exit(0)
    }

    static func main() async throws {
        if CommandLine.arguments.dropFirst().first == "--script-runner" { try peer() }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let resources = Bundle.main.resourceURL!
        guard root.resolvingSymlinksInPath().path == resources.resolvingSymlinksInPath().path else {
            fatalError("fixtures must live in the isolated test directory")
        }
        let files = FileManager.default
        let notes = root.appendingPathComponent("notes")
        let user = notes.appendingPathComponent("scripts")
        let bundled = resources.appendingPathComponent("scripts")
        let library = bundled.appendingPathComponent("lib")
        let manager = ScriptManager(notesDirectory: notes)
        let header = #"/** {"api":1,"name":"Fixture","tags":"one,two","author":"Test","description":"Text","icon":"A","bias":-0.1} **/"#
        let id = ScriptID.user("test.js")
        let entry = user.appendingPathComponent("test.js")
        var checks = 0
        func check(_ condition: Bool, _ label: String, line: Int = #line) {
            guard condition else { fatalError("script-engine.swift:\(line) \(label)") }
            checks += 1
            print("PASS scripts \(label)")
        }
        func rejects(_ expected: ScriptFailure, _ label: String, line: Int = #line,
                     _ operation: () async throws -> Void) async throws {
            do {
                try await operation()
                check(false, label, line: line)
            } catch let failure as ScriptFailure {
                check(failure == expected, "\(label) (\(failure))", line: line)
            }
        }
        func write(_ path: URL, _ code: String) throws {
            try files.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try code.write(to: path, atomically: true, encoding: .utf8)
        }
        func script(_ code: String) throws { try write(entry, header + "\n" + code) }
        func run(_ body: String, _ text: String = "abc", _ ranges: [ScriptRange] = []) async throws -> ScriptResult {
            try script("function main(s) { \(body) }")
            return try await manager.run(id, fullText: text, ranges: ranges)
        }
        func reaped() -> Bool { waitpid(-1, nil, WNOHANG) == -1 && errno == ECHILD }
        func exception(_ operation: () async throws -> Void) async throws -> ScriptException {
            do {
                try await operation()
                fatalError("expected a script exception")
            } catch let error as ScriptException {
                return error
            }
        }

        try script("function main(s) {}")
        try write(bundled.appendingPathComponent("other.js"), header)
        try write(user.appendingPathComponent("broken.js"), "/** invalid **/")
        try write(user.appendingPathComponent("sub/nested.js"), header.replacingOccurrences(of: "Fixture", with: "Nested"))
        try files.createSymbolicLink(at: user.appendingPathComponent("escape.js"), withDestinationURL: bundled.appendingPathComponent("other.js"))
        let catalog = manager.catalog()
        check(catalog.count == 1 && catalog[0].label == "Fixture", "discovery skips invalid or nested entries and coalesces names")
        guard case .user("test.js") = catalog[0].script else { fatalError("user override") }
        try files.removeItem(at: entry)
        let fallback = manager.catalog()
        check(fallback.count == 1 && fallback[0].id != catalog[0].id, "stale ID cannot retarget a different script")
        try files.removeItem(at: bundled.appendingPathComponent("other.js"))
        try script("function main(s) {}")
        let meta = try manager.metadata(for: id)
        check(meta.name == "Fixture" && meta.api == 1 && meta.author == "Test" && meta.icon == "A"
            && meta.tags == "one,two" && meta.description == "Text" && meta.bias == -0.1, "v1 metadata")
        check(try ScriptMetadata.parse("/**\n{\"name\":\"旧\"}\n**/").name == "旧", "legacy metadata")
        for input in ["", "/***/", "/** [] **/", "/** {broken} **/", "/** {\"name\":\" \"} **/"] {
            try await rejects(.invalidMetadata, "malformed header") { _ = try ScriptMetadata.parse(input) }
        }
        try await rejects(.unsupportedAPI, "unsupported version") {
            _ = try ScriptMetadata.parse("/** {\"name\":\"x\",\"api\":2} **/")
        }

        let whole = try await run("""
            if (s.selection !== undefined || s.isSelection || s.text !== s.fullText) throw Error()
            s.selection = "ignored"
            s.text += "!"
            s.postInfo(s.fullText)
            s.postError("warn")
            s.fullText = s.text.toUpperCase()
            """)
        check(whole == ScriptResult(results: ["ABC!"], infos: ["abc!"], errors: ["warn"]), "full text, messages")
        check(try await run("s.text=null; s.postInfo(s.text); s.text=undefined; s.postError(typeof s.text)")
            == ScriptResult(results: ["undefined"], infos: ["null"], errors: ["string"]), "Boop JSExport coercions")
        let caret = [ScriptRange(from: 3, to: 3)]
        check(try await run("s.insert('👩‍💻'); s.insert('中'); s.insert('!')", "A😀B", caret)
            .results == ["A😀👩‍💻中!B"], "UTF-16 caret and sequential inserts")
        try script("function main(s) { s.insert('a'); s.insert('b') }")
        check(try await manager.run(id, fullText: "abc").results == ["b"], "default ranges have no caret")
        let carets = [ScriptRange(from: 3, to: 3), ScriptRange(from: 1, to: 1)]
        check(try await manager.run(id, fullText: "A😀B", ranges: carets).results == ["A😀abB"],
              "all collapsed ranges run once with the first supplied caret")
        let mixed = [ScriptRange(from: 3, to: 3), ScriptRange(from: 0, to: 1), ScriptRange(from: 4, to: 4)]
        let replacements = try await run("""
            if (!s.isSelection || s.selection !== s.text) throw Error()
            s.postInfo(s.text)
            s.insert("one")
            s.insert(s.text + "!")
            """, "A😀B", mixed)
        check(replacements == ScriptResult(results: ["one!", "one!", "one!"], infos: ["", "A", ""], errors: []),
              "mixed selections preserve collapsed ranges and input order")
        let ranges = [ScriptRange(from: 0, to: 1), ScriptRange(from: 3, to: 4)]
        try script("""
        let n = 0
        function main(s) {
            if (!s.isSelection || s.text !== s.selection) throw Error()
            s.postInfo(s.fullText)
            s.fullText = "ignored"
            s.selection += ++n
            s.postError(s.text)
            s.insert("first")
            s.insert(s.text + n)
        }
        """)
        for _ in 0..<2 {
            let result = try await manager.run(id, fullText: "a😀b", ranges: ranges)
            check(result == ScriptResult(results: ["first1", "first2"], infos: ["a😀b", "a😀b"],
                errors: ["a1", "b2"]), "selection replacement, shared per-run globals, fresh context")
        }
        check(try await run("s.text = s.text.toUpperCase()", "a😀b", ranges).results == ["A", "B"],
              "range text alias")
        for invalid in [[ScriptRange(from: 1, to: 2)], [.init(from: -1, to: 0)], [.init(from: 0, to: Int.max)],
                        [.init(from: 2, to: 0)], [.init(from: 0, to: 3), .init(from: 2, to: 3)]] {
            try await rejects(.invalidRequest, "invalid UTF-16 range") {
                _ = try await manager.run(id, fullText: "😀b", ranges: invalid)
            }
        }
        check(try await run("""
            s.text = [typeof console, typeof window, typeof fetch, typeof process, typeof require.resolve,
                typeof globalThis.webkit, typeof XMLHttpRequest, typeof ObjC, typeof $,
                typeof ScriptExecution, typeof FileHandle].every(t => t === 'undefined')
            """).results == ["true"], "no console, host objects or web APIs")
        let marker = UUID().uuidString
        let runtime = try await exception {
            _ = try await run("\nthrow new TypeError(s.text)", marker)
        }
        let detail = runtime.forUnlockedNote
        check(runtime.category == .exception && detail.name == "TypeError" && detail.reason == marker
              && detail.line == 3, "runtime diagnostic and original line")
        var log = ""
        dump(runtime, to: &log)
        dump(detail, to: &log)
        log += "\(runtime) \(String(reflecting: runtime)) \(runtime.localizedDescription)"
        log += "\(detail) \(String(reflecting: detail)) \((runtime as NSError).userInfo)"
        check(!log.contains(marker) && Mirror(reflecting: runtime).children.isEmpty &&
              Mirror(reflecting: detail).children.isEmpty, "descriptions and reflection redact the note")
        let syntax = try await exception { _ = try await run("\nconst invalid = ;") }.forUnlockedNote
        check(syntax.name == "SyntaxError" && syntax.line == 3 && syntax.reason != ScriptDiagnostic.fallback.reason,
              "syntax diagnostic and original line")
        let later = try await exception {
            _ = try await run("if (s.text === 'b') throw Error('later'); s.text = 'changed'", "a😀b", ranges)
        }
        check(later.forUnlockedNote.reason == "later", "a later range aborts the entire request")
        let huge = try await exception {
            _ = try await run("throw {name:'a'.repeat(8000000), message:'中'.repeat(8000000), line:123}")
        }.forUnlockedNote
        check(huge.name.utf16.count + huge.reason.utf16.count + 3 == 500 && huge.line == 123,
              "combined diagnostic limit before bridging")
        for body in [
            "throw {get name(){throw 1}, get message(){throw 2}, get line(){throw 3}}",
            "throw {message: {toString(){throw 1}}, line: {valueOf(){throw 2}}}",
            "throw new Proxy({}, {getOwnPropertyDescriptor(){throw Error('nested')}})",
            "throw null"
        ] {
            let safe = try await exception { _ = try await run(body) }.forUnlockedNote
            check(safe.name == "Error" && safe.reason == ScriptDiagnostic.fallback.reason && safe.line == nil,
                  "invalid exception fields fall back safely")
        }
        try await rejects(.missingMain, "missing main") {
            try script("let main = 1")
            _ = try await manager.run(id, fullText: "")
        }
        try await rejects(.asynchronous, "reject async main") {
            try script("async function main(s) { s.text = 'async' }")
            _ = try await manager.run(id, fullText: "")
        }

        try write(library.appendingPathComponent("example.boop.js"), "module.exports = value => value + '!'")
        try write(bundled.appendingPathComponent("test.js"), header + """
        const format = require('@boop/example.boop')
        function main(s) { s.text = format(s.text) }
        """)
        check(try await manager.run(.bundled("test.js"), fullText: "ok").results == ["ok!"], "bundled entry")
        try write(user.appendingPathComponent("nested/a.js"), """
        exports.text = require('./b.js') + require('root') + require('@boop/example.boop.js')('lib')
        """)
        try write(user.appendingPathComponent("nested/b.js"), "module.exports='local'")
        try write(user.appendingPathComponent("root.js"), "this.data='root'; module.exports = exports.data")
        check(try await run("s.text = require('nested/a').text").results == ["localrootlib!"],
              "nested relative, Boop root, exports and library")
        try write(bundled.appendingPathComponent("bad.js"), header + "function main(s){ require('root') }")
        try await rejects(.invalidPath, "bundled entry cannot load a user module") {
            _ = try await manager.run(.bundled("bad.js"), fullText: "x")
        }
        try write(library.appendingPathComponent("nested.js"), "module.exports = require('./example.boop')")
        check(try await run("s.text = require('@boop/nested')(s.text)").results == ["abc!"],
              "nested library stays in lib")
        try write(library.appendingPathComponent("bad.js"), "require('./root')")
        try await rejects(.invalidPath, "library cannot fall back to user root") {
            _ = try await run("require('@boop/bad')")
        }
        try write(user.appendingPathComponent("broken.js"), "throw Error('broken module')")
        let broken = try await exception { _ = try await run("require('./broken')") }.forUnlockedNote
        check(broken.line == 1 && broken.reason == "broken module", "module initialization line")
        try write(user.appendingPathComponent("broken.js"), "module.exports = () => {\nthrow new RangeError('late')\n}")
        let exported = try await exception { _ = try await run("require('./broken')()") }.forUnlockedNote
        check(exported.name == "RangeError" && exported.reason == "late" && exported.line == 2,
              "exported function keeps original module line")
        try write(user.appendingPathComponent("broken.js"), "\nconst invalid = ;")
        let invalid = try await exception { _ = try await run("require('./broken')") }.forUnlockedNote
        check(invalid.name == "SyntaxError" && invalid.line == 2, "module syntax line")
        try Data([0xff, 0xfe, 0xfd]).write(to: user.appendingPathComponent("binary.js"))
        try await rejects(.invalidSource, "non-UTF8 module") { _ = try await run("require('binary')") }
        try write(user.appendingPathComponent("cycle.js"), "require('./cycle')")
        try await rejects(.moduleLimit, "cycle") { _ = try await run("require('cycle')") }

        let outside = notes.appendingPathComponent("scripts-other/leak.js")
        try write(outside, header + "function main(s) { s.text = 'outside' }")
        try files.createSymbolicLink(at: user.appendingPathComponent("linked.js"), withDestinationURL: outside)
        try files.createSymbolicLink(at: user.appendingPathComponent("dir"), withDestinationURL: outside.deletingLastPathComponent())
        try files.createSymbolicLink(at: library.appendingPathComponent("link.js"), withDestinationURL: outside)
        try files.linkItem(at: outside, to: user.appendingPathComponent("hard.js"))
        try files.createDirectory(at: user.appendingPathComponent("directory.js"), withIntermediateDirectories: true)
        check(mkfifo(user.appendingPathComponent("pipe.js").path, 0o600) == 0, "FIFO fixture")
        for file in ["linked.js", "hard.js", "directory.js", "pipe.js", "../scripts-other/leak.js",
                     "dir/leak.js", outside.path, "test.js\0", "test.json"] {
            try await rejects(.invalidPath, "unsafe entry") {
                _ = try await manager.run(.user(file), fullText: "fixture")
            }
        }
        for path in ["", "../scripts-other/leak", "./../scripts-other/leak", "dir/leak", "linked", "hard",
                     "directory", "pipe", "@boop/link", "@boop/../test", "file:///tmp/x", outside.path,
                     "root.js\\u0000", "nested//a", "./nested/../root", "@other/library"] {
            try await rejects(.invalidPath, "unsafe module") { _ = try await run("require('\(path)')") }
        }
        try write(user.appendingPathComponent("nested/escape.js"), "require('dir/leak')")
        try await rejects(.invalidPath, "nested symlink") { _ = try await run("require('nested/escape')") }
        let alternate = root.appendingPathComponent("alternate")
        try files.createDirectory(at: alternate, withIntermediateDirectories: true)
        try files.createSymbolicLink(at: alternate.appendingPathComponent("scripts"), withDestinationURL: user)
        try await rejects(.invalidPath, "symlinked scripts root") {
            _ = try await ScriptManager(notesDirectory: alternate).run(id, fullText: "fixture")
        }

        let large = String(repeating: "x", count: 4 * 1024 * 1024)
        check(try await run("s.text += '!'", large).results == [large + "!"], "large pipe round trip")
        check(reaped(), "large round trip reaped")
        try await rejects(.inputTooLarge, "raw input") { _ = try await run("", large + large) }
        try await rejects(.inputTooLarge, "encoded input") { _ = try await run("", String(repeating: "\n", count: 3000000)) }
        try await rejects(.outputTooLarge, "raw output") { _ = try await run("s.text = 'x'.repeat(6000000)") }
        try await rejects(.outputTooLarge, "encoded output") { _ = try await run("s.text = '\\n'.repeat(3000000)") }
        try await rejects(.outputTooLarge, "aggregate messages") {
            _ = try await run("s.postInfo('i'.repeat(3000000)); s.postError('e'.repeat(3000000))")
        }
        try await rejects(.outputTooLarge, "aggregate range results") {
            _ = try await run("s.text='中'.repeat(1000000)", "a😀b", ranges)
        }
        try await rejects(.outputTooLarge, "message count") {
            _ = try await run("for(let i=0;i<4097;i++) s.postInfo('')")
        }
        try await rejects(.sourceTooLarge, "oversized entry") {
            try script(large + large)
            _ = try await manager.run(id, fullText: "")
        }
        let started = ContinuousClock.now
        try await rejects(.timeout, "real infinite JS loop") { _ = try await run("while (true) {}") }
        let elapsed = started.duration(to: .now)
        check(elapsed >= .seconds(2.9) && elapsed < .seconds(4) && reaped(), "deadline and reap \(elapsed)")
        let task = Task { try await manager.run(id, fullText: "x") }
        try await Task.sleep(for: .milliseconds(150))
        task.cancel()
        do {
            _ = try await task.value
            check(false, "expected cancellation")
        } catch is CancellationError {
            check(reaped(), "cancelled child reaped")
        }
        try await rejects(.memoryLimit, "touched JS allocation above 256 MiB") {
            _ = try await run("""
                const pages = []
                for (let i = 0; i < 80; i++) pages.push(new Uint8Array(4194304).fill(7))
                while (true) { if (!pages[0][0]) throw Error() }
                """)
        }
        check(reaped(), "memory offender reaped")
        check(try await run("s.text += '!'").results == ["abc!"], "next run after failures")

        func exchange(_ mode: String, size: Int = 16, timeout: Duration = .seconds(ScriptLimits.timeoutSeconds)) throws -> Data {
            let executable = root.appendingPathComponent(mode)
            try files.createSymbolicLink(at: executable, withDestinationURL: Bundle.main.executableURL!)
            return try ScriptProcess.exchange(executable, input: Data(repeating: 0, count: size),
                                              cancellation: ScriptCancellation(), timeout: timeout)
        }
        setenv("INKFLIT_TEST_SECRET", "fixture", 1)
        check(try exchange("duplex", size: ScriptLimits.bytes).count == 1024 * 1024,
              "simultaneous pipe pressure, empty environment and no text arguments")
        check(reaped(), "duplex peer reaped")
        try await rejects(.timeout, "unread stdin deadline") {
            _ = try exchange("stall", size: ScriptLimits.bytes, timeout: .milliseconds(250))
        }
        try await rejects(.transport, "closed stdin without SIGPIPE") {
            _ = try exchange("close", size: ScriptLimits.bytes)
        }
        try await rejects(.runnerExited, "nonzero exit") { _ = try exchange("exit") }
        try await rejects(.outputTooLarge, "stdout flood") { _ = try exchange("flood") }
        try await rejects(.invalidResponse, "truncated JSON") {
            _ = try ScriptManager.decode(exchange("malformed"), expectedCount: 1)
        }
        try await rejects(.invalidResponse, "wrong result count") {
            let response = ScriptResponse.success(.init(results: [], infos: [], errors: []))
            _ = try ScriptManager.decode(JSONEncoder().encode(response), expectedCount: 1)
        }
        try await rejects(.invalidResponse, "reject oversized diagnostic at receiver") {
            let diagnostic = ScriptDiagnostic(name: "Error", reason: String(repeating: "x", count: 500), line: 1)
            let response = ScriptResponse.failure(.exception, diagnostic: diagnostic)
            _ = try ScriptManager.decode(JSONEncoder().encode(response), expectedCount: 1)
        }
        try await rejects(.invalidRequest, "malformed runner input") {
            let output = try ScriptProcess.exchange(Bundle.main.executableURL!, input: Data("{".utf8),
                                                    cancellation: ScriptCancellation())
            _ = try ScriptManager.decode(output, expectedCount: 1)
        }
        check(reaped(), "all peers reaped")
        print("PASS script engine \(checks) checks")
    }
}

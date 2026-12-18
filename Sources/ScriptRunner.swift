import Darwin
import Foundation
import JavaScriptCore

enum ScriptRunner {
    static let memoryExit: Int32 = 70
    static let monitorExit: Int32 = 71

    /// Called before preferences, AppKit or the MCP server are initialized.
    static func run() -> Never {
        var core = rlimit(rlim_cur: 0, rlim_max: 0)
        var memory = rlimit(rlim_cur: ScriptLimits.memory, rlim_max: ScriptLimits.memory)
        guard setrlimit(RLIMIT_CORE, &core) == 0 else { exit(1) }
        // Some Darwin releases reject RLIMIT_AS (EINVAL). The parent monitors
        // footprint regardless, and we check the lifetime peak before returning.
        _ = setrlimit(RLIMIT_AS, &memory)
        alarm(ScriptLimits.timeoutSeconds + 1) // Backstop if the supervising application dies.
        // Keep enforcing the budget even if the parent exits mid-script.
        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        watchdog.schedule(deadline: .now(), repeating: .milliseconds(10))
        watchdog.setEventHandler {
            do { try ScriptProcess.checkMemory(getpid()) }
            catch ScriptFailure.memoryLimit { _exit(memoryExit) }
            catch { _exit(monitorExit) }
        }
        watchdog.resume()
        withExtendedLifetime(watchdog) { runRequest() }
    }

    private static func runRequest() -> Never {
        let response: ScriptResponse
        do {
            let data = try ScriptLimits.read(.standardInput, overflow: .inputTooLarge)
            guard let resources = Bundle.main.resourceURL else { throw ScriptFailure.invalidRequest }
            if let syntax = try? JSONDecoder().decode(ScriptSyntax.self, from: data) {
                let result = try syntax.parse(in: resources)
                try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(result))
                exit(0)
            }
            guard let request = try? JSONDecoder().decode(ScriptRequest.self, from: data) else {
                throw ScriptFailure.invalidRequest
            }
            try request.validate()
            let files = ScriptFiles(notesDirectory: request.notesDirectory, resources: resources)
            let result = try ScriptRuntime(files: files).execute(request)
            try ScriptProcess.checkMemory(getpid())
            response = .success(result)
        } catch let error as ScriptException {
            response = .failure(error.category, diagnostic: error.forUnlockedNote)
        } catch let failure as ScriptFailure {
            response = .failure(failure)
        } catch {
            response = .failure(.transport)
        }
        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(response)
            try FileHandle.standardOutput.write(contentsOf: data.count <= ScriptLimits.bytes
                ? data : encoder.encode(ScriptResponse.failure(.outputTooLarge)))
            exit(0)
        } catch {
            exit(1)
        }
    }
}

/// Lives in the runner only. One global scope per request, one state per range.
/// Match Boop's ScriptExecution and ScriptManager.runScript (5cf6914) for selection
/// writes, multiple inserts, and the return value when fullText is also changed.
private final class ScriptRuntime {
    private let files: ScriptFiles
    private let context: JSContext
    private let diagnosticExtractor: JSValue
    private var failure: Error?
    private var moduleDepth = 0
    private var moduleCount = 0
    private var sourceBytes = 0
    private var outputBytes = 0
    private var infos = [String]()
    private var errors = [String]()

    init(files: ScriptFiles) throws {
        self.files = files
        guard let context = JSContext(),
              let extractor = context.evaluateScript(ScriptDiagnostic.extractor) else { throw ScriptFailure.launch }
        self.context = context
        self.diagnosticExtractor = extractor
        context.exceptionHandler = { [weak self] _, exception in
            guard let self, self.failure == nil else { return }
            // Reserve the failure before inspecting untrusted values. Even a
            // Proxy trap re-entering JSC cannot recurse or replace this error.
            self.failure = ScriptFailure.exception
            let diagnostic = ScriptDiagnostic.capture(exception, using: self.diagnosticExtractor)
            self.failure = ScriptException(forUnlockedNote: diagnostic)
        }
        context.evaluateScript("delete globalThis.console")
    }

    private func fail(_ reason: ScriptFailure) {
        if failure == nil { failure = reason }
    }

    private func check() throws {
        if let failure { throw failure }
    }

    func execute(_ request: ScriptRequest) throws -> ScriptResult {
        let entry = try files.entry(request.script).source
        if let expected = request.expectedVersion, entry.version != expected { throw ScriptFailure.invalidSource }
        sourceBytes = entry.code.utf8.count
        let post: @convention(block) (Bool, String) -> Bool = { [weak self] error, message in
            guard let self, self.failure == nil else { return false }
            self.outputBytes += message.utf8.count
            guard self.outputBytes <= ScriptLimits.bytes,
                  self.errors.count + self.infos.count < ScriptLimits.items else {
                self.fail(.outputTooLarge)
                return false
            }
            if error { self.errors.append(message) } else { self.infos.append(message) }
            return true
        }
        // Capture the intrinsics before any user code runs. Only JS primitives,
        // state methods and the scoped require function cross this boundary.
        guard let invoke = context.evaluateScript(Self.stateFactory)?.call(withArguments: [post, ScriptLimits.bytes]) else {
            throw ScriptFailure.launch
        }
        context.setObject(require(from: entry), forKeyedSubscript: "require" as NSString)
        context.evaluateScript(entry.code)
        try check()
        let main = context.evaluateScript("typeof main === 'function' ? main : null")
        try check()
        guard let main, !main.isNull else { throw ScriptFailure.missingMain }

        let text = request.fullText as NSString
        let full = JSValue(object: text, in: context)!
        let selected = request.hasSelection
        var results = [String]()
        for index in 0..<request.resultCount {
            try autoreleasepool {
                let selection: Any
                if selected {
                    let range = request.ranges[index]
                    selection = text.substring(with: NSRange(location: range.from, length: range.to - range.from))
                } else {
                    selection = NSNull()
                }
                let value = invoke.call(withArguments: [main, full, selection, request.ranges.first?.from ?? -1])
                try check()
                if value?.isNull == true { throw ScriptFailure.outputTooLarge }
                guard let value, value.isString, let result = value.toString() else {
                    throw ScriptFailure.asynchronous
                }
                outputBytes += result.utf8.count
                guard outputBytes <= ScriptLimits.bytes else { throw ScriptFailure.outputTooLarge }
                results.append(result)
            }
        }
        return ScriptResult(results: results, infos: infos, errors: errors)
    }

    private func require(from caller: ScriptFiles.Source) -> @convention(block) (JSValue) -> JSValue? {
        { [weak self] name in
            guard let self, self.failure == nil else { return nil }
            do {
                guard name.isString, let length = name.forProperty("length")?.toUInt32(), length < PATH_MAX,
                      let path = name.toString(), path.utf8.count < PATH_MAX else {
                    throw ScriptFailure.invalidPath
                }
                guard self.moduleDepth < 32, self.moduleCount < 256 else { throw ScriptFailure.moduleLimit }
                self.moduleDepth += 1
                self.moduleCount += 1
                defer { self.moduleDepth -= 1 }
                let module = try self.files.module(path, from: caller)
                self.sourceBytes += module.code.utf8.count
                guard self.sourceBytes <= ScriptLimits.bytes else { throw ScriptFailure.sourceTooLarge }
                // Start the module on line 1. This also preserves original JSC
                // line numbers for exported functions called long after require.
                let wrapper = self.context.evaluateScript("""
                (function(require) { const module = {exports: {}}; (function(exports, module, require) {\(module.code)
                }).call(module.exports, module.exports, module, require)
                return module.exports
                })
                """)
                return wrapper?.call(withArguments: [self.require(from: module)])
            } catch let reason as ScriptFailure {
                self.fail(reason)
            } catch {
                self.fail(.invalidSource)
            }
            return nil
        }
    }

    private static let stateFactory = """
    ((post, limit) => {
        const string = String, slice = Function.prototype.call.bind(String.prototype.slice)
        return (main, full, selection, caret) => {
            const selected = selection !== null
            if (!selected) selection = undefined
            let active = true, oversized = false
            function message(error, value) {
                if (!active) return
                const text = string(value)
                if (text.length > limit) oversized = true
                else if (!post(error, text)) throw null
            }
            const state = {
                get isSelection() { return selected },
                get text() { return selected ? selection : full },
                set text(value) { if (selected) selection = string(value); else full = string(value) },
                get selection() { return selection },
                set selection(value) { selection = string(value) },
                get fullText() { return full },
                set fullText(value) { full = string(value) },
                insert(value) {
                    const addition = string(value)
                    if (selected) selection = addition
                    else if (full == null || caret < 0 || caret > full.length) full = addition
                    else {
                        full = slice(full, 0, caret) + addition + slice(full, caret)
                        caret += addition.length
                    }
                },
                postInfo(value) { message(false, value) },
                postError(value) { message(true, value) }
            }
            const returned = main(state)
            active = false
            if (returned != null && typeof returned.then === 'function') return undefined
            const result = selected ? selection : full
            return oversized || result.length > limit ? null : result
        }
    })
    """
}

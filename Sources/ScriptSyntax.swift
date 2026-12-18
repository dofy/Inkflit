import Foundation
import JavaScriptCore

/// The host only sends an entry identifier and the expected digest. The
/// resource-limited child parses that exact file, without evaluating it.
struct ScriptSyntax: Codable {
    let syntax: ScriptID
    let digest: String
    let notesDirectory: URL

    struct Result: Codable {
        let issue: ScriptIssue?
        let checked: Bool
    }

    private static let cache = NSCache<NSString, NSData>()

    func check() -> ScriptIssue? {
        if let hit = Self.cache.object(forKey: digest as NSString),
           let result = try? JSONDecoder().decode(Result.self, from: hit as Data) { return result.issue }
        do {
            guard let executable = Bundle.main.executableURL else { throw ScriptFailure.launch }
            let data = try ScriptProcess.exchange(executable, input: JSONEncoder().encode(self),
                                                  cancellation: ScriptCancellation())
            let result = try JSONDecoder().decode(Result.self, from: data)
            guard result.checked else { throw ScriptFailure.invalidResponse }
            Self.cache.countLimit = ScriptLimits.items
            Self.cache.setObject(data as NSData, forKey: digest as NSString)
            return result.issue
        } catch { return ScriptIssue(.validation) }
    }

    /// Runner only. Keep exception messages, token text and paths off the pipe.
    func parse(in resources: URL) throws -> Result {
        let files = ScriptFiles(notesDirectory: notesDirectory, resources: resources)
        let source = try files.entrySource(syntax)
        guard ScriptListing.digest(source.code) == digest, let context = JSContext() else {
            throw ScriptFailure.invalidSource
        }
        let units = Array(source.code.utf16)
        let text = units.withUnsafeBufferPointer { JSStringCreateWithCharacters($0.baseAddress, $0.count)! }
        defer { JSStringRelease(text) }
        var error: JSValueRef?
        if JSCheckScriptSyntax(context.jsGlobalContextRef, text, nil, 1, &error) {
            return Result(issue: nil, checked: true)
        }
        let exception = error.flatMap { JSValue(jsValueRef: $0, in: context) }
        let line = Int(exception?.forProperty("line")?.toInt32() ?? 0)
        let message = exception?.forProperty("message")?.toString() ?? ""
        let reason: ScriptIssue.Reason = message.contains("Unexpected end") ? .end :
            message.contains("Unexpected token") ? .token : .syntax
        return Result(issue: ScriptIssue(reason, line > 0 ? line : nil), checked: true)
    }
}

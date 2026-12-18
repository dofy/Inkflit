import Foundation

enum ScriptLimits {
    static let bytes = 5 * 1024 * 1024
    static let memory: UInt64 = 256 * 1024 * 1024
    static let items = 4096
    static let timeoutSeconds: UInt32 = 3
    static let diagnosticLength = 500

    static func read(_ file: FileHandle, overflow: ScriptFailure) throws -> Data {
        var data = Data()
        while let chunk = try file.read(upToCount: min(65536, bytes + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= bytes else { throw overflow }
        }
        return data
    }
}

enum ScriptFailure: String, Error, Codable {
    case invalidMetadata, unsupportedAPI, invalidPath, invalidSource, sourceTooLarge
    case invalidRequest, inputTooLarge, outputTooLarge, invalidResponse
    case missingMain, exception, asynchronous, moduleLimit
    case launch, transport, runnerExited, timeout, memoryLimit, monitorUnavailable
}

/// CodeMirror offsets are UTF-16. A collapsed range supplies the caret for insert().
struct ScriptRange: Codable, Sendable {
    let from: Int
    let to: Int
}

struct ScriptResult: Codable, Equatable, Sendable {
    let results: [String]
    let infos: [String]
    let errors: [String]
}

enum ScriptResponse: Codable {
    case success(ScriptResult)
    case failure(ScriptFailure, diagnostic: ScriptDiagnostic? = nil)
}

struct ScriptRequest: Codable {
    let notesDirectory: URL
    let script: ScriptID
    let fullText: String
    let ranges: [ScriptRange]
    var expectedVersion: String? = nil

    var hasSelection: Bool { ranges.contains { $0.from != $0.to } }
    var resultCount: Int { hasSelection ? ranges.count : 1 }

    func validate() throws {
        guard fullText.utf8.count <= ScriptLimits.bytes, ranges.count <= ScriptLimits.items else {
            throw ScriptFailure.inputTooLarge
        }
        let text = fullText as NSString
        func valid(_ offset: Int) -> Bool {
            offset >= 0 && offset <= text.length &&
                (offset == text.length || !CFStringIsSurrogateLowCharacter(text.character(at: offset)))
        }
        var end = 0
        for range in ranges.sorted(by: { $0.from < $1.from }) {
            guard valid(range.from), valid(range.to), range.from >= end, range.to >= range.from else {
                throw ScriptFailure.invalidRequest
            }
            end = range.to
        }
    }
}

/// No window, note store or application lifetime dependency. Cancelling the caller's
/// Task also waits for the child to be reaped before throwing CancellationError.
struct ScriptManager: Sendable {
    let notesDirectory: URL

    func metadata(for script: ScriptID) throws -> ScriptMetadata {
        guard let resources = Bundle.main.resourceURL else { throw ScriptFailure.invalidPath }
        let files = ScriptFiles(notesDirectory: notesDirectory, resources: resources)
        return try files.entry(script).metadata
    }

    /// Pass the editor's UTF-16 ranges, including collapsed carets, in result order.
    /// With any selection, each range gets one replacement (even an empty selection).
    /// Otherwise replace the whole document once. The first caret positions insert().
    /// An empty array means no known caret: Boop's insert() then replaces all text.
    /// Editor callers must preserve the caret even for a whole-document operation.
    func run(_ script: ScriptID, fullText: String, ranges: [ScriptRange] = [], expectedVersion: String? = nil) async throws -> ScriptResult {
        let request = ScriptRequest(notesDirectory: notesDirectory, script: script, fullText: fullText, ranges: ranges, expectedVersion: expectedVersion)
        let cancellation = ScriptCancellation()
        let result: ScriptResult = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Keep both JSON work and the blocking process monitor off the UI
                // thread and Swift's cooperative executor.
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try cancellation.check()
                        try request.validate()
                        let input = try JSONEncoder().encode(request)
                        guard let executable = Bundle.main.executableURL else { throw ScriptFailure.launch }
                        let output = try ScriptProcess.exchange(executable, input: input, cancellation: cancellation)
                        try cancellation.check()
                        return try Self.decode(output, expectedCount: request.resultCount)
                    })
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
        try Task.checkCancellation()
        return result
    }

    static func decode(_ data: Data, expectedCount: Int) throws -> ScriptResult {
        guard data.count <= ScriptLimits.bytes,
              let response = try? JSONDecoder().decode(ScriptResponse.self, from: data) else {
            throw ScriptFailure.invalidResponse
        }
        switch response {
        case .failure(let error, let diagnostic):
            if let diagnostic {
                guard error == .exception, diagnostic.isValid else { throw ScriptFailure.invalidResponse }
                throw ScriptException(forUnlockedNote: diagnostic)
            }
            throw error
        case .success(let result):
            guard result.results.count == expectedCount,
                  result.infos.count + result.errors.count <= ScriptLimits.items else {
                throw ScriptFailure.invalidResponse
            }
            return result
        }
    }
}

final class ScriptCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() { lock.withLock { cancelled = true } }

    func check() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }
}

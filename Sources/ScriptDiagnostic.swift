import Foundation
import JavaScriptCore

/// Display only as plain text inside the original, still-unlocked note. A script
/// can put note text in any field. Neither logs nor notifications may use them.
struct ScriptDiagnostic: Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let name: String
    let reason: String
    let line: Int?

    var description: String { "ScriptDiagnostic(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }

    var isValid: Bool {
        !name.isEmpty && !reason.isEmpty && (line ?? 1) > 0 &&
            name.utf16.count + reason.utf16.count + (line.map { String($0).count } ?? 0) <= ScriptLimits.diagnosticLength
    }

    static let fallback = ScriptDiagnostic(name: "Error", reason: "Script failed", line: nil)

    /// Capture the intrinsics before the script runs. Never stringify the thrown
    /// object, invoke a getter, walk an unbounded prototype chain or read a stack.
    /// Slice primitive strings before asking JavaScriptCore to bridge them.
    static let extractor = """
    (() => {
        'use strict'
        const descriptor = Object.getOwnPropertyDescriptor, prototype = Object.getPrototypeOf
        const has = Object.hasOwn, integer = Number.isSafeInteger, string = String
        const slice = Function.prototype.call.bind(String.prototype.slice)
        function data(object, key) {
            const field = descriptor(object, key)
            return field && has(field, 'value') ? field.value : undefined
        }
        function text(value, limit, fallback) {
            return typeof value === 'string' && value.length ? slice(value, 0, limit) : fallback
        }
        return (error, limit) => {
            try {
                const type = data(error, 'name') ?? data(prototype(error), 'name')
                const name = text(type, 64, 'Error')
                const message = typeof error === 'string' ? error : data(error, 'message')
                const number = data(error, 'line')
                const line = integer(number) && number > 0 && number <= 0x7fffffff ? number : 0
                const budget = limit - name.length - (line ? string(line).length : 0)
                return [name, text(message, budget, 'Script failed'), line]
            } catch {
                return null
            }
        }
    })()
    """

    static func capture(_ exception: JSValue?, using extractor: JSValue) -> Self {
        guard let exception,
              let fields = extractor.call(withArguments: [exception, ScriptLimits.diagnosticLength]),
              fields.isArray, let name = fields.atIndex(0)?.toString(),
              let reason = fields.atIndex(1)?.toString(), let number = fields.atIndex(2)?.toInt32() else {
            return .fallback
        }
        let result = Self(name: name, reason: reason, line: number > 0 ? Int(number) : nil)
        return result.isValid ? result : .fallback
    }
}

struct ScriptException: Error, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let category = ScriptFailure.exception
    let forUnlockedNote: ScriptDiagnostic

    var description: String { category.rawValue }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

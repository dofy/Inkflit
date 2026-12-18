import Foundation

/// Validate the composed document on the trusted side before touching storage.
/// CodeMirror uses LF and UTF-16 offsets even for imported CRLF files.
struct TextScriptEdit {
    let content: String
    let results: [String]

    static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func markers(_ text: String) -> [Substring.UTF8View] {
        text.split(separator: "\n").compactMap { line in
            let bytes = line.utf8
            return bytes.starts(with: ":::inkflit".utf8) || bytes.starts(with: ":::end".utf8) ? bytes : nil
        }
    }

    init?(request: ScriptRequest, result: ScriptResult, source: String) {
        guard !request.ranges.isEmpty, result.results.count == request.resultCount else { return nil }
        let before = request.fullText
        let ranges = request.hasSelection ? request.ranges : [ScriptRange(from: 0, to: before.utf16.count)]
        results = result.results.map(Self.normalize)
        // Map only the edit boundaries back to stored UTF-16. Keep all original
        // line endings outside the replacements, including mixed CR/LF files.
        let text = source as NSString
        let crlf = text.range(of: "\r\n").location != NSNotFound
        var offset = 0, start = 0, previous = 0
        func stored(_ pos: Int) -> Int {
            if crlf {
                while start < pos {
                    if text.character(at: start + offset) == 13, start + offset + 1 < text.length,
                       text.character(at: start + offset + 1) == 10 { offset += 1 }
                    start += 1
                }
            }
            return pos + offset
        }
        var output = "", candidate = ""
        let doc = before as NSString
        var last = 0
        for (range, replacement) in zip(ranges, results).sorted(by: { $0.0.from < $1.0.from }) {
            candidate += doc.substring(with: NSRange(location: last, length: range.from - last)) + replacement
            last = range.to
            let from = stored(range.from), to = stored(range.to)
            output += text.substring(with: NSRange(location: previous, length: from - previous))
            output += crlf ? replacement.replacingOccurrences(of: "\n", with: "\r\n") : replacement
            previous = to
        }
        output += text.substring(from: previous)
        candidate += doc.substring(from: last)
        guard !candidate.utf8.starts(with: NoteCipher.prefix.utf8),
              Self.markers(before).elementsEqual(Self.markers(candidate), by: { $0.elementsEqual($1) }) else { return nil }
        // A CR next to an inserted LF could become one newline on the next open.
        if !Self.normalize(output).utf8.elementsEqual(candidate.utf8) { output = candidate }
        content = candidate.utf8.elementsEqual(before.utf8) ? source : output
    }
}

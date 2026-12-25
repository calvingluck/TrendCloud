import Foundation
import NaturalLanguage

extension PostVisibility {
    /// For the posts after the first of a thread: quiet public, so a thread doesn't fill public timelines
    /// (user, 2026-12-24). A more private thread stays as private as its first post.
    public var continued: PostVisibility { self == .everyone ? .quiet : self }
}

/// Breaks a text that's too long for one post into a thread.
public enum PostThread {
    /// Each post ends with a whole sentence; one that's too long by itself is broken between words. The first web address is
    /// in the first post, for its link preview: moved there when it has a line to itself, else repeated.
    /// `namesInEach`: every post starts with all @names (private mentions, which only those people get).
    /// Empty when the content warning leaves no room.
    public static func split(_ text: String, warning: String = "", limits: PostLimits = .init(), firstLink: Bool = true, namesInEach: Bool = false) -> [String] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func fits(_ s: String) -> Bool { ReplyText.length(trimmed(s), warning: warning, limits: limits) <= limits.characters }
        guard !text.isEmpty, limits.characters - warning.count >= 60 else { return [] }
        if fits(text) { return [text] }
        let names = namesInEach ? Self.names(in: text) : []
        let plain = parts(of: text, end: "", names: names, fits: fits)
        guard firstLink, let link = links(in: text).first.map({ String(text[$0]) }), let first = plain.first, !first.contains(link) else { return plain }
        // On a line of its own it only moves.
        let lines = text.components(separatedBy: "\n")
        var rest = text
        if let own = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == link }) {
            var kept = lines
            kept.remove(at: own)
            rest = kept.joined(separator: "\n").replacing(/\n{3,}/, with: "\n\n")
        }
        return parts(of: rest, end: "\n\n" + link, names: names, fits: fits)
    }

    /// `end`: goes under the first post.
    private static func parts(of text: String, end: String, names: [String], fits: (String) -> Bool) -> [String] {
        var out: [String] = [], now = ""
        func whole(_ s: String) -> String {
            // Names the part has already aren't repeated.
            let missing = out.isEmpty ? [] : names.filter { !s.contains($0) }
            return missing.map { $0 + " " }.joined() + trimmed(s) + (out.isEmpty ? end : "")
        }
        func close() {
            if !trimmed(now).isEmpty { out.append(whole(now)) }
            now = ""
        }
        func add(_ piece: String, smaller: ((String) -> [String])?) {
            if fits(whole(now + piece)) { now += piece; return }
            // A sentence that fits a post by itself starts the next one.
            if !trimmed(now).isEmpty { close() }
            if fits(whole(piece)) { now = piece; return }
            guard let smaller else { now = piece; return close() }
            for one in smaller(piece) { add(one, smaller: smaller(one).count > 1 ? smaller : nil) }
        }
        for sentence in sentences(in: text) {
            add(sentence) { piece in
                let words = piece.matches(of: /\S+\s*/).map { String($0.output) }
                if words.count > 1 { return words }
                // One endless word.
                return stride(from: 0, to: piece.count, by: 50).map { String(piece.dropFirst($0).prefix(50)) }
            }
        }
        close()
        return out
    }

    /// With the spaces after them. Never cut inside a web address, or after a quote's own mark ("Really?" she asked).
    static func sentences(in text: String) -> [String] {
        let links = links(in: text)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var cuts: [String.Index] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let end = range.upperBound
            let last = text[range].last { !$0.isWhitespace }
            let goesOn = end < text.endIndex && text[end].isLowercase && last.map { "\"”»’'".contains($0) } == true && !text[range].hasSuffix("\n")
            if !goesOn, !links.contains(where: { $0.lowerBound < end && end < $0.upperBound }) { cuts.append(end) }
            return true
        }
        if cuts.last != text.endIndex { cuts.append(text.endIndex) }
        var from = text.startIndex
        return cuts.map { cut in defer { from = cut }; return String(text[from..<cut]) }.filter { !$0.isEmpty }
    }

    /// Web addresses, without the full stop or bracket after them.
    static func links(in text: String) -> [Range<String.Index>] {
        text.ranges(of: /https?:\/\/[^\s<>"“”]+/).map { range in
            var range = range
            while let last = text[range].last, ".,;:!?'’…".contains(last) || (last == ")" && !text[range].contains("(")) {
                range = range.lowerBound..<text.index(before: range.upperBound)
            }
            return range
        }
    }

    static func names(in text: String) -> [String] {
        var seen: Set<String> = []
        return text.matches(of: /(?:^|[^\w\/])(@\w[\w.\-]*(?:@[\w.\-]*\w)?)/).map { String($0.output.1) }.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
}

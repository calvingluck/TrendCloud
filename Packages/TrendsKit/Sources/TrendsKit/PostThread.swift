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
    /// Every post of a thread ends with its number, " 1/3" (user, 2026-12-24).
    /// `sent`: posts of this thread that are out already; the numbers go on from there, and the link was in the first.
    /// Empty when the content warning leaves no room.
    public static func split(_ text: String, warning: String = "", limits: PostLimits = .init(), sent: Int = 0, namesInEach: Bool = false) -> [String] {
        let text = trimmed(text)
        guard !text.isEmpty, limits.characters - warning.count >= 60 else { return [] }
        if sent == 0, ReplyText.length(text, warning: warning, limits: limits) <= limits.characters { return [text] }
        // Room for the numbers, which take more once there are 10 posts, or 100.
        for digits in 1...3 {
            let room = limits.characters - 2 - 2 * digits
            let parts = split(text, firstLink: sent == 0, names: namesInEach ? names(in: text) : []) {
                ReplyText.length(trimmed($0), warning: warning, limits: limits) <= room
            }
            let total = sent + parts.count
            if String(total).count <= digits { return parts.enumerated().map { "\($1) \(sent + $0 + 1)/\(total)" } }
        }
        return []
    }

    /// Without its number, for the part of a thread that wasn't sent.
    public static func unnumbered(_ post: String) -> String { post.replacing(/\ \d+\/\d+$/, with: "") }

    private static func split(_ text: String, firstLink: Bool, names: [String], fits: (String) -> Bool) -> [String] {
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

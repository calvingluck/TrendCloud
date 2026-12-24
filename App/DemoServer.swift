#if DEBUG
import Foundation
import TrendsKit

/// Debug builds, `-demo YES`: a pretend Mastodon server with two logged-in accounts, so boosts,
/// follows and reports can be tried without touching real ones. Nothing goes over the network.
nonisolated final class DemoServer: URLProtocol {
    static let host = "demo.example"
    static let accounts = ["anna", "ben"].map { SavedAccount(host: host, userID: $0, username: $0, name: $0.capitalized, avatar: nil) }

    nonisolated(unsafe) private static var on: Set<String> = []   // "anna reblog 101"
    private static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!, path = url.path(), post = request.httpMethod == "POST"
        let me = (request.value(forHTTPHeaderField: "Authorization") ?? "").replacingOccurrences(of: "Bearer demo-", with: "")
        var body = ""
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            body = String(decoding: buffer.prefix(max(0, stream.read(&buffer, maxLength: 4096))), as: UTF8.self)
        }
        if post { print("DEMO", me, path, body) }
        let answer = Self.lock.withLock { url.host() == Self.host ? Self.answer(path, me: me, query: url.query() ?? "") : nil }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((answer ?? "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func answer(_ path: String, me: String, query: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        switch parts.dropFirst(2).first {
        case "timelines":
            return query.contains("max_id") || query.contains("min_id") ? "[]"
                : "[" + ["104", "103", "102", "101"].compactMap { status($0, me) }.joined(separator: ",") + "]"
        case "statuses" where parts.count == 4: return status(parts[3], me)
        case "statuses" where parts.last == "context": return #"{"ancestors":[],"descendants":[]}"#
        case "statuses":
            let undo = parts[4].hasPrefix("un"), key = "\(me) \(undo ? String(parts[4].dropFirst(2)) : parts[4]) \(parts[3])"
            if undo { on.remove(key) } else { on.insert(key) }
            return status(parts[3], me)
        case "accounts" where parts.last == "relationships": return "[\(relationship(query.components(separatedBy: "=").last!, me))]"
        case "accounts":
            let undo = parts[4].hasPrefix("un"), key = "\(me) \(undo ? String(parts[4].dropFirst(2)) : parts[4]) \(parts[3])"
            if undo { on.remove(key) } else { on.insert(key) }
            return relationship(parts[3], me)
        case "reports": return #"{"id":"1"}"#
        case "search": return #"{"statuses":[\#(status("101", me)!)]}"#
        default: return nil
        }
    }

    private static func relationship(_ id: String, _ me: String) -> String {
        func has(_ what: String) -> Bool { on.contains("\(me) \(what) \(id)") }
        return #"{"id":"\#(id)","following":\#(has("follow")),"requested":false,"muting":\#(has("mute")),"blocking":\#(has("block"))}"#
    }

    private static func status(_ id: String, _ me: String) -> String? {
        let posts = ["101": ("dana@far.example", "A walk by the river #Photography", "public"), "102": ("carl", "Quiet morning at the desk.", "public"),
                     "103": ("dana@far.example", "Second post by Dana.", "public"), "104": ("carl", "For followers only.", "private")]
        guard let (acct, text, visibility) = posts[id], !on.contains("\(me) mute \(acct)"), !on.contains("\(me) block \(acct)") else { return nil }
        func has(_ what: String) -> Bool { on.contains("\(me) \(what) \(id)") }
        let link = acct.contains("@") ? "https://far.example/@dana/\(id)" : "https://\(host)/@\(acct)/\(id)"
        return #"{"id":"\#(id)","created_at":"2026-12-24T10:00:00.000Z","content":"<p>\#(text)</p>","url":"\#(link)","visibility":"\#(visibility)","replies_count":0,"reblogs_count":\#(has("reblog") ? 6 : 5),"favourites_count":\#(has("favourite") ? 3 : 2),"reblogged":\#(has("reblog")),"favourited":\#(has("favourite")),"account":{"id":"\#(acct)","acct":"\#(acct)","display_name":"\#(acct.split(separator: "@")[0].capitalized)"}}"#
    }
}
#endif

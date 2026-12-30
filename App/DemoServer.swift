#if DEBUG
import Foundation
import ImageIO
import UniformTypeIdentifiers
import TrendsKit

/// Debug builds, `-demo YES`: a pretend Mastodon server with two logged-in accounts, so boosts,
/// follows and reports can be tried without touching real ones. Nothing goes over the network.
nonisolated final class DemoServer: URLProtocol {
    static let host = "demo.example"
    static let accounts = ["anna", "ben"].map { SavedAccount(host: host, userID: $0, username: $0, name: $0.capitalized, avatar: nil) }

    nonisolated(unsafe) private static var on: Set<String> = []   // "anna reblog 101"
    private static let lock = NSLock()
    private static let began = Date.now

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!, path = url.path(), post = ["POST", "PUT"].contains(request.httpMethod)
        let me = (request.value(forHTTPHeaderField: "Authorization") ?? "").replacingOccurrences(of: "Bearer demo-", with: "")
        var body = ""
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65536), all = Data()
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { all += buffer.prefix(n) }
            body = String(decoding: all, as: UTF8.self)
        }
        if post { print("DEMO", me, path, body.prefix(400)) }
        if path.hasPrefix("/img/") {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.picture(path))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        // Like Mastodon after 30 photos it had deleted its copies of.
        if path.hasPrefix("/media_proxy/") || path == "/video.mp4" {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: path == "/video.mp4" ? 200 : 429, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"error":"Too many requests"}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if request.httpMethod == "DELETE" { print("DEMO", me, "DELETE", path); Self.lock.withLock { Self.made.removeAll { $0.id == url.lastPathComponent } } }
        let answer = Self.lock.withLock { url.host() != Self.host ? Self.elsewhere(url) : request.httpMethod == "DELETE" ? "{}" : request.httpMethod == "PUT" ? Self.change(url.lastPathComponent, body, me) : Self.answer(path, me: me, query: url.query() ?? "", body: body) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: Self.link(url))!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((answer ?? "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// Lists that go on: the next page starts where the header says.
    private static func link(_ url: URL) -> [String: String]? {
        let next: String? = url.query()?.contains("max_id") == true ? nil
            : url.path().hasSuffix("/notifications") ? "500" : url.host() == "far.example" && url.path().hasSuffix("/followers") ? "7" : nil
        return next.map { ["Link": "<https://\(url.host()!)\(url.path())?max_id=\($0)>; rel=\"next\""] }
    }

    /// Read up to here: anna has four unread notifications (600-597).
    nonisolated(unsafe) private static var bookmarks = ["anna": "596"]

    /// What happened to anna's posts, newest first; "types[]" picks kinds.
    private static func notifications(_ query: String, _ me: String) -> String {
        guard me == "anna" else { return "[]" }
        let asked = (query.removingPercentEncoding ?? "").split(separator: "&").filter { $0.hasPrefix("types[]=") }.map { String($0.dropFirst(8)) }
        let later = query.contains("max_id")
        let first: [(String, String, String?)] = [
            ("follow_request", "carl", nil), ("mention", "ben", "92"), ("reblog", "dana@far.example", "90"), ("favourite", "ben", "90"), ("reblog", "ben", "90"),
            ("follow", "dana@far.example", nil), ("follow", "ben", nil), ("follow", "carl", nil), ("poll", "carl", "97"), ("quote", "dana@far.example", "101"),
            ("severed_relationships", "anna", nil), ("something_new", "anna", nil)]
        let list = later ? [("reblog", "carl", "90"), ("mention", "dana@far.example", "93")] : first
        return "[" + list.enumerated().filter { asked.isEmpty || asked.contains($0.element.0) }.map { n, one in
            let date = ISO8601DateFormatter().string(from: began - Double(n * 60 + (later ? 90000 : 60))).replacing("Z", with: ".000Z")
            let more = one.2.flatMap { status($0, me) }.map { #","status":\#($0)"# } ?? (one.0 == "severed_relationships" ? #","event":{"id":"1","type":"domain_block","target_name":"bad.example"}"# : "")
            return #"{"id":"\#((later ? 400 : 600) - n)","type":"\#(one.0)","created_at":"\#(date)","account":\#(profile(one.1)!)\#(more)}"#
        }.joined(separator: ",") + "]"
    }

    /// far.example shows who follows Dana, but not whom Dana follows.
    private static func far(_ url: URL) -> String? {
        func one(_ name: String) -> String { #"{"id":"far-\#(name)","acct":"\#(name)","display_name":"\#(name.capitalized)","url":"https://far.example/@\#(name)","followers_count":789,"following_count":56}"# }
        switch url.path() {
        case "/api/v1/accounts/lookup": return one("dana")
        case "/api/v1/accounts/far-eva": return one("eva")
        case "/api/v1/accounts/far-dana/followers": return "[" + (url.query()?.contains("max_id") == true ? ["gus"] : ["eva", "fay"]).map(one).joined(separator: ",") + "]"
        default: return nil
        }
    }

    /// joinmastodon.org's list with three servers: demo.example, one without trends, one in German.
    private static func elsewhere(_ url: URL) -> String? {
        if url.host() == "quiet.example" { return "[]" }
        if url.host() == "far.example" { return far(url) }
        // friend.example runs Friendica: a titled post, and trends that only cover the last 24 hours.
        if url.host() == "friend.example" {
            let history = #""history":[{"day":"\#(Int(Date.now.timeIntervalSince1970))","uses":"9","accounts":"8"}]"#
            switch url.path() {
            case "/.well-known/nodeinfo": return #"{"links":[{"rel":"http://nodeinfo.diaspora.software/ns/schema/2.0","href":"https://friend.example/nodeinfo/2.0"}]}"#
            case "/nodeinfo/2.0": return #"{"version":"2.0","software":{"name":"friendica","version":"2026.05"},"usage":{"users":{"activeMonth":20}},"openRegistrations":true}"#
            case "/api/v1/trends/tags": return #"[{"name":"gardening","url":"https://friend.example/search?tag=gardening",\#(history)},{"name":"NoBot","url":"https://friend.example/search?tag=nobot",\#(history)}]"#
            case "/api/v1/trends/links": return #"[{"url":"https://news.example/garden","title":"Garden show opens in Oslo",\#(history)}]"#
            case "/api/v1/timelines/public": return url.query()?.contains("_id=") == true ? "[]"
                : #"[{"id":"9","created_at":"2026-12-24T10:00:00.000Z","content":"Tomatoes on the balcony.","sensitive":false,"spoiler_text":"My small garden","url":"https://friend.example/display/9","friendica":{"title":"My small garden"},"account":{"id":"f","acct":"frida","display_name":"Frida"}}]"#
            default: return nil
            }
        }
        // Trend Cloud's own list of servers that aren't on joinmastodon.org (CK).
        if url.host() == "raw.githubusercontent.com" {
            return #"{"date":"2026-12-25","servers":[{"domain":"hams.example","title":"Hams","description":"A home for Amateur Radio operators.","languages":["en"],"last_week_users":116,"total_users":840,"approval_required":false,"closed":true,"blocked_by":{"mastodon.social":{"severity":"suspend","reason":"Too much static"}}},{"domain":"funk.example","description":"Amateurfunk und Radio.","languages":["de"],"last_week_users":50,"total_users":90,"approval_required":false,"closed":false}]}"#
        }
        guard url.host() == "api.joinmastodon.org" else { return nil }
        func one(_ host: String, _ about: String, _ language: String, _ topic: String, _ week: Int, _ approval: Bool) -> String {
            #"{"domain":"\#(host)","description":"\#(about)","languages":["\#(language)"],"region":"europe","categories":["\#(topic)"],"total_users":\#(week * 3),"last_week_users":\#(week),"approval_required":\#(approval)}"#
        }
        return "[" + [one("quiet.example", "A quiet place for books.", "en", "books", 40, true), one(host, "Rivers and photography.", "en", "general", 2500, false),
                      one("mastodon.social", "The original server.", "en", "general", 300000, false), one("fluss.example", "Flüsse und Fotos.", "de", "regional", 900, true)].joined(separator: ",") + "]"
    }

    private static func answer(_ path: String, me: String, query: String, body: String) -> String? {
        if path == "/api/v2/instance" { return #"{"configuration":{"statuses":{"max_characters":500,"max_media_attachments":4},"media_attachments":{"description_limit":1500}}}"# }
        if path == "/api/v2/media" {
            films.append(body.contains("Content-Type: video/mp4"))
            alts.append(body.components(separatedBy: "name=\"description\"\r\n\r\n").dropFirst().first?.components(separatedBy: "\r\n").first ?? "")
            return #"{"id":"m\#(alts.count - 1)","url":null}"#   // still processing, like a real server
        }
        if path.hasPrefix("/api/v1/polls/"), let choices = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: [Int]])?["choices"] {
            let id = path.split(separator: "/").map(String.init)[3]
            guard polls[id] != nil, ballots[id]?[me] == nil else { return nil }
            ballots[id, default: [:]][me] = choices
            return poll(id, me)
        }
        if path.hasPrefix("/api/v1/media/") { return #"{"id":"\#(path.dropFirst(14))","url":"https://\#(host)/img/1200x900.png"}"# }
        if path == "/api/v1/statuses" { return reply(body, me) }
        if path == "/api/v1/trends/tags" { return #"[{"name":"RiverWalk","url":"https://\#(host)/tags/riverwalk","history":[{"day":"1798156800","uses":"30","accounts":"21"},{"day":"1798070400","uses":"12","accounts":"9"}]}]"# }
        if path == "/api/v1/trends/links" { return #"[{"url":"https://news.example/river","title":"River festival opens","provider_name":"Example News","history":[{"day":"1798156800","uses":"8","accounts":"7"}]}]"# }
        if path == "/api/v1/followed_tags" { return #"[{"name":"photography"},{"name":"rivers"}]"# }
        if path == "/api/v1/accounts/verify_credentials" { return #"{"id":"\#(me)","acct":"\#(me)","source":{"privacy":"\#(me == "ben" ? "private" : "public")"}}"# }
        if path == "/api/v1/markers" {
            if let new = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: [String: String]])?["notifications"]?["last_read_id"] { bookmarks[me] = new }
            return bookmarks[me].map { #"{"notifications":{"last_read_id":"\#($0)","version":1}}"# } ?? "{}"
        }
        if path == "/api/v1/notifications" { return notifications(query, me) }
        if path == "/api/v1/favourites" { return "[\(status("102", me)!)]" }
        if path.hasPrefix("/api/v1/follow_requests/") { return "{}" }
        let parts = path.split(separator: "/").map(String.init)
        switch parts.dropFirst(2).first {
        case "accounts" where parts.last == "following": return "[\(profile("carl")!)]"
        case "accounts" where parts.last == "followers": return "[]"
        // anna's own posts to look through: 91 and 88 mention Dana, 89 nobody.
        case "accounts" where parts.last == "statuses" && query.contains("exclude_reblogs") && me == "anna":
            let from = query.split(separator: "&").first { $0.hasPrefix("max_id=") }.flatMap { Int($0.dropFirst(7)) } ?? 99
            return "[" + (["91", "89", "88"].first { Int($0)! < from }.flatMap { status($0, me) } ?? "") + "]"
        case "accounts" where parts.last == "statuses" && query.contains("exclude_replies") && !query.contains("limit=20") && me == "anna":
            return query.contains("max_id") ? "[]" : #"[{"id":"95","created_at":"2026-12-24T11:00:00.000Z","content":"","account":\#(profile("anna")!),"reblog":\#(status("101", me)!)},\#(status("90", me)!)]"#
        case "statuses" where parts.last == "reblogged_by": return "[" + ["dana@far.example", "ben", "carl"].compactMap(profile).joined(separator: ",") + "]"
        case "timelines" where query.contains("local=true"):
            let items = Dictionary(uniqueKeysWithValues: query.split(separator: "&").map { $0.split(separator: "=") }.filter { $0.count == 2 }.map { ($0[0], $0[1]) })
            // `-laterPosts 10`: three more posts, 10 seconds after the first request.
            let later = UserDefaults.standard.double(forKey: "laterPosts")
            var ids = Array(300...(later > 0 && Date.now.timeIntervalSince(began) > later ? 382 : 379))
            if let after = items["min_id"].flatMap({ UInt64($0) }) { ids = Array(ids.filter { $0 > after }.prefix(40)) }
            if let before = items["max_id"].flatMap({ UInt64($0) }) { ids = ids.filter { $0 < before } }
            // `-demoPage 10`: smaller pages of earlier posts.
            let page = UserDefaults.standard.integer(forKey: "demoPage")
            return "[" + ids.suffix(page > 0 && items["max_id"] != nil ? page : 40).reversed().compactMap { status("\($0)", me) }.joined(separator: ",") + "]"
        case "timelines":
            return query.contains("max_id") || query.contains("min_id") ? "[]"
                : "[" + (made.filter { $0.parent.isEmpty }.reversed().map { voted($0, me) } + ["104", "103", "102", "101", "99", "98", "97", "96", "94"].compactMap { status($0, me) }).joined(separator: ",") + "]"
        case "statuses" where parts.count == 4: return made.first { $0.id == parts[3] }.map { voted($0, me) } ?? status(parts[3], me)
        case "statuses" where parts.last == "source":
            guard let one = made.first(where: { $0.id == parts[3] }), let s = try? JSONSerialization.jsonObject(with: Data(one.json.utf8)) as? [String: Any] else { return nil }
            let text = (s["content"] as! String).dropFirst(3).dropLast(4)
            return String(decoding: try! JSONSerialization.data(withJSONObject: ["id": parts[3], "text": String(text), "spoiler_text": s["spoiler_text"]!]), as: UTF8.self)
        case "statuses" where parts.last == "context": return #"{"ancestors":[],"descendants":[\#(made.filter { $0.parent == parts[3] }.map { voted($0, me) }.joined(separator: ","))]}"#
        case "statuses":
            let undo = parts[4].hasPrefix("un"), key = "\(me) \(undo ? String(parts[4].dropFirst(2)) : parts[4]) \(parts[3])"
            if undo { on.remove(key) } else { on.insert(key) }
            return status(parts[3], me)
        case "accounts" where parts.last == "relationships": return "[" + query.split(separator: "&").compactMap { $0.split(separator: "=").last }.map { relationship(String($0), me) }.joined(separator: ",") + "]"
        case "accounts" where parts.last == "lookup": return profile(query.components(separatedBy: "acct=").last!)
        case "accounts" where parts.count == 4: return profile(parts[3])
        case "accounts" where parts.last == "statuses":
            // Pinned: the first post; then two pages of made-up posts.
            if query.contains("pinned") { return parts[3].hasPrefix("dana") ? "[\(status("101", me)!)]" : "[]" }
            let page: ClosedRange<Int>? = query.contains("max_id") ? (query.contains("max_id=320") ? 301...319 : nil) : 320...339
            guard parts[3].hasPrefix("dana") else { return "[" + ["104", "102"].compactMap { query.contains("max_id") ? nil : status($0, me) }.joined(separator: ",") + "]" }
            return "[" + (page.map(Array.init) ?? []).reversed().compactMap { status("\($0)", me) }.joined(separator: ",") + "]"
        case "accounts":
            let undo = parts[4].hasPrefix("un"), key = "\(me) \(undo ? String(parts[4].dropFirst(2)) : parts[4]) \(parts[3])"
            if undo { on.remove(key) } else { on.insert(key) }
            return relationship(parts[3], me)
        case "reports": return #"{"id":"1"}"#
        case "search" where query.contains("type=accounts"): return #"{"accounts":[\#(query.contains("dana") ? profile("dana@far.example")! : "")]}"#
        case "search": return #"{"statuses":[\#(status("101", me)!)]}"#
        default: return nil
        }
    }

    /// /img/1600x900.png: colored stripes of that size, with a border to show nothing is cut off.
    private static func picture(_ path: String) -> Data {
        let size = path.dropFirst(5).dropLast(4).split(separator: "x").compactMap { Int($0) }
        let w = size[0], h = size[1]
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<8 {
            c.setFillColor(CGColor(red: CGFloat(i) / 8, green: 0.5, blue: CGFloat(w % 700) / 700, alpha: 1))
            c.fill(CGRect(x: w * i / 8, y: 0, width: w / 8 + 1, height: h))
        }
        c.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        c.stroke(CGRect(x: 0, y: 0, width: w, height: h), width: 30)
        let data = NSMutableData()
        let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(out, c.makeImage()!, nil)
        CGImageDestinationFinalize(out)
        return data as Data
    }

    nonisolated(unsafe) private static var alts: [String] = []
    nonisolated(unsafe) private static var films: [Bool] = []
    nonisolated(unsafe) private static var made: [(id: String, parent: String, json: String)] = []

    nonisolated(unsafe) private static var refused = false

    private static func reply(_ body: String, _ me: String) -> String? {
        // A thread that stops partway: a post with this word is refused the first time.
        if body.contains("Stumble"), !refused { refused = true; return nil }
        guard let new = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any], let text = new["status"] as? String else { return nil }
        let id = "\(200 + made.count)", parent = new["in_reply_to_id"] as? String ?? ""
        let media = attachments(new["media_ids"])
        var status: [String: Any] = [
            "id": id, "created_at": ISO8601DateFormatter().string(from: .now).replacing("Z", with: ".000Z"), "content": "<p>\(text)</p>",
            "url": "https://\(host)/@\(me)/\(id)", "visibility": new["visibility"] ?? "public", "spoiler_text": new["spoiler_text"] ?? "", "language": new["language"] ?? "en",
            "in_reply_to_id": parent, "in_reply_to_account_id": "x", "media_attachments": media,
            "account": ["id": me, "acct": me, "display_name": me.capitalized]]
        if parent.isEmpty { status["in_reply_to_id"] = nil; status["in_reply_to_account_id"] = nil }
        keep(new["poll"], id)
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: status), as: UTF8.self)
        made.append((id, parent, json))
        return voted(made.last!, me)
    }

    private typealias DemoPoll = (options: [String], multiple: Bool, hidden: Bool, end: Date)
    /// By the post's ID, which is the poll's too. 97 takes one choice, 96 several and hides its results.
    nonisolated(unsafe) private static var polls: [String: DemoPoll] = [
        "97": (["Tea", "Coffee", "Water"], false, false, began + 2 * 86400), "96": (["Rivers", "Lakes"], true, true, began + 3600)]
    nonisolated(unsafe) private static var ballots: [String: [String: [Int]]] = ["97": ["x": [0], "y": [1], "z": [1]], "96": ["x": [0, 1]]]

    /// Like Mastodon: other choices start the votes over; no poll sent, no poll left.
    private static func keep(_ sent: Any?, _ id: String) {
        guard let sent = sent as? [String: Any], let options = sent["options"] as? [String] else { polls[id] = nil; ballots[id] = nil; return }
        let new: DemoPoll = (options, sent["multiple"] as? Bool ?? false, sent["hide_totals"] as? Bool ?? false, .now + Double(sent["expires_in"] as? Int ?? 0))
        if let old = polls[id], old.options != new.options || old.multiple != new.multiple { ballots[id] = nil }
        // A post with this word gets a vote at once.
        if polls[id] == nil, options.contains("Voted") { ballots[id] = ["x": [0]] }
        polls[id] = new
    }

    private static func poll(_ id: String, _ me: String) -> String? {
        guard let poll = polls[id] else { return nil }
        let votes = ballots[id] ?? [:], ended = poll.end < .now, own = made.first { $0.id == id }?.json.replacing("\\/", with: "/").contains("/@\(me)/") == true
        let options = poll.options.enumerated().map { n, title in
            ["title": title, "votes_count": poll.hidden && !ended ? NSNull() : votes.values.count { $0.contains(n) } as Any]
        }
        var out: [String: Any] = ["id": id, "options": options, "multiple": poll.multiple, "expired": ended, "votes_count": votes.values.reduce(0) { $0 + $1.count },
                                  "voters_count": votes.count, "expires_at": ISO8601DateFormatter().string(from: poll.end).replacing("Z", with: ".000Z")]
        if !me.isEmpty { out["voted"] = own || votes[me] != nil; out["own_votes"] = votes[me] ?? [] }
        return String(decoding: try! JSONSerialization.data(withJSONObject: out), as: UTF8.self)
    }

    private static func voted(_ one: (id: String, parent: String, json: String), _ me: String) -> String {
        poll(one.id, me).map { one.json.dropLast() + #","poll":\#($0)}"# } ?? one.json
    }

    /// An edit, like Mastodon's: everything that isn't sent again is gone.
    private static func change(_ id: String, _ body: String, _ me: String) -> String? {
        guard let i = made.firstIndex(where: { $0.id == id }), let new = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              var status = try? JSONSerialization.jsonObject(with: Data(made[i].json.utf8)) as? [String: Any] else { return nil }
        for one in new["media_attributes"] as? [[String: String]] ?? [] { alts[Int(one["id"]!.dropFirst())!] = one["description"]! }
        status["content"] = "<p>\(new["status"] ?? "")</p>"
        status["spoiler_text"] = new["spoiler_text"] ?? ""
        status["sensitive"] = new["sensitive"] ?? false
        status["language"] = new["language"] ?? status["language"]
        status["media_attachments"] = attachments(new["media_ids"])
        status["edited_at"] = ISO8601DateFormatter().string(from: .now).replacing("Z", with: ".000Z")
        made[i].json = String(decoding: try! JSONSerialization.data(withJSONObject: status), as: UTF8.self)
        keep(new["poll"], id)
        return voted(made[i], me)
    }

    private static func attachments(_ ids: Any?) -> [[String: Any]] {
        (ids as? [String] ?? []).map {
            ["id": $0, "type": films[Int($0.dropFirst())!] ? "video" : "image",
             "url": "https://\(host)/" + (films[Int($0.dropFirst())!] ? "video.mp4" : "img/1200x900.png"), "preview_url": "https://\(host)/img/400x300.png",
             "description": alts[Int($0.dropFirst())!], "meta": ["small": ["aspect": 1.33]]]
        }
    }

    private static func relationship(_ id: String, _ me: String) -> String {
        func has(_ what: String) -> Bool { on.contains("\(me) \(what) \(id)") }
        return #"{"id":"\#(id)","following":\#(has("follow")),"requested":false,"followed_by":\#(id.hasPrefix("dana")),"muting":\#(has("mute")),"blocking":\#(has("block"))}"#
    }

    private static func profile(_ acct: String) -> String? {
        let name = String(acct.split(separator: "@")[0]), far = acct.contains("@")
        guard ["anna", "ben", "carl", "dana"].contains(name), far == (name == "dana") else { return nil }
        let mention = #"<a href=\"https://\#(host)/@carl\" class=\"u-url mention\">@<span>carl</span></a>"#
        let bio = far ? #"<p>Photos of rivers. Often with \#(mention). <a href=\"https://far.example/tags/photography\" class=\"mention hashtag\">#<span>Photography</span></a></p>"# : ""
        let fields = far ? #"{"name":"Website","value":"<a href=\"https://dana.example\">dana.example</a>","verified_at":"2026-12-23T07:52:19.496+00:00"},{"name":"Lives in","value":"Rivertown","verified_at":null}"# : ""
        return #"{"id":"\#(acct)","acct":"\#(acct)","display_name":"\#(name.capitalized)","url":"https://\#(far ? "far.example" : host)/@\#(name)","avatar_static":"https://\#(host)/img/400x400.png","avatar_description":"Colored stripes","note":"\#(bio)","fields":[\#(fields)],"locked":\#(name == "carl"),"hide_collections":\#(name == "carl"),"statuses_count":1234,"following_count":56,"followers_count":\#(name == "carl" ? 1 : 789)}"#
    }

    private static func status(_ id: String, _ me: String) -> String? {
        let posts = ["101": ("dana@far.example", "A walk by the river #Photography", "public"), "102": ("carl", "Quiet morning at the desk.", "public"),
                     "103": ("dana@far.example", "Second post by Dana.", "public"), "104": ("carl", #"For followers only, and <a href=\"https://far.example/@dana\" class=\"u-url mention\">@<span>dana</span></a>."#, "private"),
                     "99": ("carl", "Soup with a tall ladle.", "public"), "98": ("carl", "A post about marmalade.", "public"),
                     "97": ("carl", "What do you drink in the morning?", "public"), "96": ("dana@far.example", "Rivers or lakes?", "public"),
                     "94": ("weather", "Rain until noon.", "public"),   // a bot
                     "93": ("dana@far.example", "Hello @anna, see you at the river.", "public"), "92": ("ben", "@anna A quiet word with you.", "direct"),
                     "91": ("anna", "Walking with @dana today.", "public"), "90": ("anna", "My photo of the old bridge.", "public"),
                     "89": ("anna", "Just me and the rain.", "public"), "88": ("anna", "Thanks for the map, @dana.", "public")]
        let made300 = id.hasPrefix("3") && id.count == 3 ? ("dana@far.example", "River note \(id).", "public") : nil
        guard let (acct, text, visibility) = posts[id] ?? made300, !on.contains("\(me) mute \(acct)"), !on.contains("\(me) block \(acct)") else { return nil }
        func has(_ what: String) -> Bool { on.contains("\(me) \(what) \(id)") }
        func image(_ w: Int, _ h: Int, _ alt: String) -> String {
            #"{"type":"image","url":"https://\#(host)/img/\#(w)x\#(h).png","preview_url":"https://\#(host)/img/\#(w / 4)x\#(h / 4).png","description":\#(alt),"meta":{"small":{"aspect":\#(Double(w) / Double(h))}}}"#
        }
        // Plays the file given with `-demoVideo <path>`.
        let film = #"{"type":"video","url":"https://\#(host)/video.mp4","preview_url":"https://\#(host)/img/640x360.png","description":"Waves on a beach.","meta":{"original":{"duration":12.4},"small":{"aspect":1.7778}}}"#
        // 90's photos: the first is only left on the author's own server, the second nowhere.
        func cleared(_ n: Int, _ remote: String) -> String {
            #"{"type":"image","url":"https://\#(host)/media_proxy/\#(n)/original","preview_url":"https://\#(host)/media_proxy/\#(n)/small","remote_url":\#(remote),"description":"Old bridge \#(n)","meta":{"small":{"aspect":1.5}}}"#
        }
        let media = id == "90" ? [cleared(1, #""https://far.example/img/1200x800.png""#), cleared(2, "null")] : id == "102" ? [image(1600, 900, #""A desk by the window with a cup of tea.""#), image(900, 1600, "null"), image(1200, 1200, #""A cat asleep on the keyboard.""#)] : id == "103" ? [film] : id == "99" ? [image(600, 2400, #""A very tall ladle.""#)] : []
        // 99 has a subject and a sensitive photo; 98 is left out by a filter of the account.
        let covered = id == "99" ? #""spoiler_text":"Dinner","sensitive":true,"# : id == "98" && !me.isEmpty ? #""filtered":[{"filter":{"title":"Marmalade","filter_action":"hide","context":["home","thread"]}}],"# : ""
        // 103 gives no language.
        let language = id == "103" ? "null" : id == "102" || made300 != nil && id.hasSuffix("0") ? #""de""# : id == "96" ? #""fr""# : #""en""#
        let link = acct.contains("@") ? "https://far.example/@dana/\(id)" : "https://\(host)/@\(acct)/\(id)"
        // `-bigCounts YES`: popular, already boosted posts among 300-382, whose buttons are wide.
        let big = !UserDefaults.standard.bool(forKey: "bigCounts") || !id.hasPrefix("3") ? nil : [(52, 1025, 967), (10, 764, 536), (3, 35, 82), (12_345, 123_456, 98_765)][Int(id)! % 4]
        let asked = poll(id, me).map { #""poll":\#($0),"# } ?? ""
        return #"{"id":"\#(id)","language":\#(language),\#(covered)\#(asked)"created_at":"2026-12-24T10:00:00.000Z","tags":[\#(id == "101" ? #"{"name":"photography"}"# : "")],"content":"<p>\#(text)</p>","mentions":[\#(["92", "93"].contains(id) ? #"{"id":"anna","acct":"anna","url":"https://\#(host)/@anna"}"# : ["104", "91", "88"].contains(id) ? #"{"id":"dana@far.example","acct":"dana@far.example","url":"https://far.example/@dana"}"# : "")],"url":"\#(link)","visibility":"\#(visibility)","media_attachments":[\#(media.joined(separator: ","))],"replies_count":\#(big?.0 ?? made.count { $0.parent == id }),"reblogs_count":\#(big?.1 ?? (has("reblog") ? 6 : 5)),"favourites_count":\#(big?.2 ?? (has("favourite") ? 3 : 2)),"reblogged":\#(big != nil || has("reblog")),"favourited":\#(has("favourite")),"account":{"id":"\#(acct)","bot":\#(acct == "weather"),"acct":"\#(acct)","display_name":"\#(acct.split(separator: "@")[0].capitalized)","url":"https://\#(acct.contains("@") ? "far.example" : host)/@\#(acct.split(separator: "@")[0])"}}"#
    }
}
#endif

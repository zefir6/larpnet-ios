import Foundation

/// Someone in the room who can be @mentioned: `localpart` is their Larpnet login.
struct MentionCandidate: Identifiable, Sendable, Hashable {
    let userId: String
    let name: String
    let localpart: String
    var id: String { userId }
}

/// A mention link in a received message's HTML: who, and the text it shows.
struct ChatMentionLink: Sendable, Hashable {
    let userId: String
    let text: String
}

/// A piece of a message body: plain text, or a mention of `userId`.
struct ChatTextSegment: Sendable, Hashable {
    let text: String
    var userId: String? = nil
}

/// What `ChatMentions.build` found in a message about to be sent.
struct OutgoingMentions: Sendable, Hashable {
    let html: String
    let userIds: [String]
}

/// @mentions in chat (tracker #20) -- the same rules and wire format as the web client's
/// `mentions.js` and Android's `ChatMentions.kt`: the body keeps "@Name", `formatted_body` links
/// it to `https://matrix.to/#/<mxid>`, and `m.mentions.user_ids` lists who was meant.
enum ChatMentions {
    // swiftlint:disable force_try
    /// "@" at the start or after whitespace, then what has been typed so far (end of the text).
    private static let openMention = try! NSRegularExpression(pattern: #"(^|\s)@([^\s@]{0,30})$"#)
    private static let typedLocalpart = try! NSRegularExpression(pattern: #"(^|\s)@([A-Za-z0-9._=\-/]+)"#)
    private static let link = try! NSRegularExpression(
        pattern: #"<a\s[^>]*href=["']https://matrix\.to/#/((?:@|%40)[^"'?]+)[^"']*["'][^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let mxReply = try! NSRegularExpression(pattern: #"<mx-reply>.*?</mx-reply>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let tags = try! NSRegularExpression(pattern: #"<[^>]*>"#)
    // swiftlint:enable force_try
    private static let maxSuggestions = 8

    static func localpart(of userId: String) -> String {
        let trimmed = userId.hasPrefix("@") ? String(userId.dropFirst()) : userId
        return trimmed.split(separator: ":", maxSplits: 1).first.map(String.init) ?? trimmed
    }

    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "ł", with: "l").replacingOccurrences(of: "Ł", with: "L")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func candidates(_ members: [ChatRoomMember]) -> [MentionCandidate] {
        let pl = Locale(identifier: "pl")
        return members
            .map { MentionCandidate(userId: $0.userId, name: $0.displayName, localpart: localpart(of: $0.userId)) }
            .sorted { $0.name.compare($1.name, locale: pl) == .orderedAscending }
    }

    /// The open "@query" at the end of `text`: the "@"'s UTF-16 offset and the query.
    static func openQuery(_ text: String) -> (start: Int, query: String)? {
        let ns = text as NSString
        guard let m = openMention.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let query = ns.substring(with: m.range(at: 2))
        return (ns.length - (query as NSString).length - 1, query)
    }

    /// Matches the start of any word of the name, or of the login.
    static func search(_ candidates: [MentionCandidate], query: String) -> [MentionCandidate] {
        let q = fold(query)
        return Array(candidates.filter { c in
            let name = fold(c.name)
            return q.isEmpty || fold(c.localpart).hasPrefix(q) || name.hasPrefix(q) ||
                name.split(whereSeparator: \.isWhitespace).contains { $0.hasPrefix(q) }
        }.prefix(maxSuggestions))
    }

    /// `text` with the open "@query" at its end replaced by "@Name ".
    static func accept(_ candidate: MentionCandidate, in text: String) -> String? {
        guard let open = openQuery(text) else { return nil }
        return (text as NSString).substring(to: open.start) + "@" + candidate.name + " "
    }

    private static func escapeHtml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private struct Found { let range: NSRange; let userId: String }

    /// Mentions in `body`: names `picked` from the suggestions (still in the text) and "@login"
    /// typed by hand. Nil when there are none.
    static func build(_ body: String, picked: [MentionCandidate], candidates: [MentionCandidate]) -> OutgoingMentions? {
        let ns = body as NSString
        let all = NSRange(location: 0, length: ns.length)
        let ids = Set(candidates.map(\.userId))
        var byLocalpart: [String: MentionCandidate] = [:]
        for c in candidates { byLocalpart[c.localpart.lowercased()] = c }
        var found: [Found] = []
        func taken(_ r: NSRange) -> Bool { found.contains { NSIntersectionRange($0.range, r).length > 0 } }

        // Longest names first, so "@Ania Nowak" wins over a picked "@Ania".
        var seen = Set<String>()
        let pickedValid = picked.filter { ids.contains($0.userId) && seen.insert($0.userId).inserted }
            .sorted { $0.name.count > $1.name.count }
        for p in pickedValid {
            let pattern = #"(^|\s)(@"# + NSRegularExpression.escapedPattern(for: p.name) + #")(?=$|[\s.,!?;:)])"#
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            for m in re.matches(in: body, range: all) where !taken(m.range(at: 2)) {
                found.append(Found(range: m.range(at: 2), userId: p.userId))
            }
        }
        for m in typedLocalpart.matches(in: body, range: all) {
            guard let c = byLocalpart[ns.substring(with: m.range(at: 2)).lowercased()] else { continue }
            let r = NSRange(location: m.range(at: 2).location - 1, length: m.range(at: 2).length + 1)
            if !taken(r) { found.append(Found(range: r, userId: c.userId)) }
        }
        guard !found.isEmpty else { return nil }
        found.sort { $0.range.location < $1.range.location }
        var html = ""
        var at = 0
        var userIds: [String] = []
        for f in found {
            html += escapeHtml(ns.substring(with: NSRange(location: at, length: f.range.location - at)))
            html += "<a href=\"https://matrix.to/#/\(escapeHtml(f.userId))\">\(escapeHtml(ns.substring(with: f.range)))</a>"
            at = f.range.location + f.range.length
            if !userIds.contains(f.userId) { userIds.append(f.userId) }
        }
        html += escapeHtml(ns.substring(from: at))
        return OutgoingMentions(html: html.replacingOccurrences(of: "\n", with: "<br>"), userIds: userIds)
    }

    private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Mention links in a received message's `formatted_body` (a reply's quoted fallback left out).
    static func links(_ html: String?) -> [ChatMentionLink] {
        guard let html, !html.isEmpty else { return [] }
        let own = mxReply.stringByReplacingMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length), withTemplate: "")
        let ns = own as NSString
        return link.matches(in: own, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let userId = ns.substring(with: m.range(at: 1)).removingPercentEncoding else { return nil }
            let inner = ns.substring(with: m.range(at: 2))
            let stripped = tags.stringByReplacingMatches(in: inner, range: NSRange(location: 0, length: (inner as NSString).length), withTemplate: "")
            let text = decodeEntities(stripped).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : ChatMentionLink(userId: userId, text: text)
        }
    }

    /// `body` split into text and mention segments, following `links` in order. Element writes
    /// the name without "@", Larpnet clients with it; both are found.
    static func split(_ body: String, links: [ChatMentionLink]) -> [ChatTextSegment] {
        guard !links.isEmpty else { return [ChatTextSegment(text: body)] }
        let ns = body as NSString
        var segments: [ChatTextSegment] = []
        var at = 0
        for link in links {
            let name = link.text.hasPrefix("@") ? String(link.text.dropFirst()) : link.text
            let rest = NSRange(location: at, length: ns.length - at)
            var r = ns.range(of: "@" + name, range: rest)
            if r.location == NSNotFound { r = ns.range(of: name, range: rest) }
            if r.location == NSNotFound { continue }
            if r.location > at { segments.append(ChatTextSegment(text: ns.substring(with: NSRange(location: at, length: r.location - at)))) }
            segments.append(ChatTextSegment(text: ns.substring(with: r), userId: link.userId))
            at = r.location + r.length
        }
        if at < ns.length { segments.append(ChatTextSegment(text: ns.substring(from: at))) }
        return segments
    }
}

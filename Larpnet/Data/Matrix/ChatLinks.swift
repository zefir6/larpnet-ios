import Foundation

/// Web addresses in plain message text, so the chat can show them as links: `http(s)://...` and
/// `www....`. Punctuation that ends a sentence and a closing bracket without its opening one stay
/// outside the link. Same rules as the web chat's `client/src/links.js` (friendica-larpnet) and
/// Android's `ChatLinks.kt`.
enum ChatLinks {
    struct Segment: Equatable {
        let text: String
        var url: URL?
    }

    private static let urlRegex = try! NSRegularExpression(pattern: #"\b(?:https?://|www\.)[^\s<>"]+"#, options: [.caseInsensitive])
    private static let validRegex = try! NSRegularExpression(pattern: #"^(?:https?://|www\.)[^./\s]+\S*$"#, options: [.caseInsensitive])
    private static let trailing: Set<Character> = [".", ",", ";", ":", "!", "?", "'", "\"", "»", "”", "’", "…", "*", "_", "~"]
    private static let brackets: [(Character, Character)] = [("(", ")"), ("[", "]"), ("{", "}")]

    static func split(_ text: String) -> [Segment] {
        let ns = text as NSString
        var segments: [Segment] = []
        var at = 0
        for match in urlRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard match.range.location >= at else { continue }
            let url = trim(ns.substring(with: match.range))
            let urlLength = (url as NSString).length
            guard validRegex.firstMatch(in: url, range: NSRange(location: 0, length: urlLength)) != nil else { continue }
            let href = url.lowercased().hasPrefix("www.") ? "https://" + url : url
            guard let link = URL(string: href) else { continue }
            if match.range.location > at {
                segments.append(Segment(text: ns.substring(with: NSRange(location: at, length: match.range.location - at))))
            }
            segments.append(Segment(text: url, url: link))
            at = match.range.location + urlLength
        }
        if at < ns.length {
            segments.append(Segment(text: ns.substring(from: at)))
        }
        return segments.isEmpty ? [Segment(text: text)] : segments
    }

    private static func trim(_ value: String) -> String {
        var url = value
        while let last = url.last {
            if trailing.contains(last) {
                url.removeLast()
            } else if brackets.contains(where: { open, close in
                last == close && url.filter { $0 == open }.count < url.filter { $0 == close }.count
            }) {
                url.removeLast()
            } else {
                break
            }
        }
        return url
    }
}

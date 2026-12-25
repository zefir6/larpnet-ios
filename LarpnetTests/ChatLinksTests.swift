import XCTest
@testable import Larpnet

final class ChatLinksTests: XCTestCase {
    private func urls(_ text: String) -> [String] {
        ChatLinks.split(text).compactMap { $0.url?.absoluteString }
    }

    func testSentencePunctuationStaysOutside() {
        XCTAssertEqual(urls("zobacz https://larpnet.pl/profile/x."), ["https://larpnet.pl/profile/x"])
    }

    func testBalancedBracketsStayInside() {
        XCTAssertEqual(urls("(https://pl.wikipedia.org/wiki/Larp_(gra))"), ["https://pl.wikipedia.org/wiki/Larp_(gra)"])
    }

    func testWwwGetsHttps() {
        XCTAssertEqual(urls("www.larpnet.pl, i http://a.pl/?q=1&b=2!"), ["https://www.larpnet.pl", "http://a.pl/?q=1&b=2"])
    }

    func testNoFalseLinks() {
        XCTAssertEqual(urls("brak: https:// i www. oraz javascript:alert(1)"), [])
    }

    func testUnmatchedClosingBracket() {
        XCTAssertEqual(urls("(zob. https://a.pl/x))."), ["https://a.pl/x"])
    }

    func testTextIsKept() {
        XCTAssertEqual(ChatLinks.split("zażółć https://x.pl b").map(\.text).joined(), "zażółć https://x.pl b")
    }
}

final class FullSizeAvatarURLTests: XCTestCase {
    func testDropsTheSizeSegment() {
        XCTAssertEqual(
            ProfileView.fullSizeAvatarURL("https://larpnet.pl/photo/contact/320/abc-123?ts=1"),
            "https://larpnet.pl/photo/contact/abc-123?ts=1"
        )
        XCTAssertEqual(ProfileView.fullSizeAvatarURL("https://x.social/a.png"), "https://x.social/a.png")
    }
}

final class ChatReactionRowTests: XCTestCase {
    private let reactions = [
        ChatReaction(key: "👍", count: 2, mine: false, others: ["Ania", "Jan"]),
        ChatReaction(key: "❤️", count: 2, mine: true, others: ["Ola"]),
    ]

    func testAllTabListsEveryoneYouFirst() {
        let rows = ChatReactionRow.rows(reactions, you: "Ty")
        XCTAssertEqual(rows.map(\.name), ["Ty", "Ania", "Jan", "Ola"])
        XCTAssertEqual(rows.map(\.key), ["❤️", "👍", "👍", "❤️"])
        XCTAssertEqual(rows.map(\.mine), [true, false, false, false])
    }

    func testEmojiTabListsOnlyThatEmoji() {
        XCTAssertEqual(ChatReactionRow.rows(reactions, you: "Ty", onlyKey: "👍").map(\.name), ["Ania", "Jan"])
        XCTAssertEqual(ChatReactionRow.rows(reactions, you: "Ty", onlyKey: "❤️").map(\.name), ["Ty", "Ola"])
    }
}

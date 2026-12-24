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

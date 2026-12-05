import XCTest
@testable import Larpnet

final class ChatMentionsTests: XCTestCase {
    private let borsuk = MentionCandidate(userId: "@borsuk:larpnet.pl", name: "Borsuk Łąkowy", localpart: "borsuk")
    private let ania = MentionCandidate(userId: "@ania:larpnet.pl", name: "Ania", localpart: "ania")
    private var all: [MentionCandidate] { [borsuk, ania] }

    func testSearchIgnoresDiacriticsAndMatchesWordsAndLogin() {
        XCTAssertEqual(ChatMentions.search(all, query: "lak"), [borsuk])
        XCTAssertEqual(ChatMentions.search(all, query: "bor"), [borsuk])
        XCTAssertEqual(ChatMentions.search(all, query: "").count, 2)
    }

    func testOpenQueryOnlyAfterWhitespace() {
        XCTAssertEqual(ChatMentions.openQuery("hej @bo")?.start, 4)
        XCTAssertEqual(ChatMentions.openQuery("hej @bo")?.query, "bo")
        XCTAssertNil(ChatMentions.openQuery("mail@bo"))
        XCTAssertEqual(ChatMentions.accept(borsuk, in: "hej @bo"), "hej @Borsuk Łąkowy ")
    }

    func testBuildLinksPickedNamesAndTypedLogins() throws {
        let body = "Hej @Borsuk Łąkowy, i @ania <b> oraz @nikt"
        let out = try XCTUnwrap(ChatMentions.build(body, picked: [borsuk], candidates: all))
        XCTAssertEqual(out.userIds, ["@borsuk:larpnet.pl", "@ania:larpnet.pl"])
        XCTAssertEqual(
            out.html,
            "Hej <a href=\"https://matrix.to/#/@borsuk:larpnet.pl\">@Borsuk Łąkowy</a>, i " +
                "<a href=\"https://matrix.to/#/@ania:larpnet.pl\">@ania</a> &lt;b&gt; oraz @nikt"
        )
        XCTAssertEqual(ChatMentions.split(body, links: ChatMentions.links(out.html)), [
            ChatTextSegment(text: "Hej "),
            ChatTextSegment(text: "@Borsuk Łąkowy", userId: "@borsuk:larpnet.pl"),
            ChatTextSegment(text: ", i "),
            ChatTextSegment(text: "@ania", userId: "@ania:larpnet.pl"),
            ChatTextSegment(text: " <b> oraz @nikt"),
        ])
    }

    func testNoMentionsGivesNil() {
        XCTAssertNil(ChatMentions.build("zwykła wiadomość", picked: [], candidates: all))
    }

    func testElementStyleEncodedLinkWithoutAt() {
        let links = ChatMentions.links("<a href=\"https://matrix.to/#/%40borsuk%3Alarpnet.pl\">Borsuk</a>: hi")
        XCTAssertEqual(ChatMentions.split("Borsuk: hi", links: links), [
            ChatTextSegment(text: "Borsuk", userId: "@borsuk:larpnet.pl"),
            ChatTextSegment(text: ": hi"),
        ])
    }
}

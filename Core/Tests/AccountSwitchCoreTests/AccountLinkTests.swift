import Foundation
import Testing
@testable import AccountSwitchCore

struct AccountLinkTests {
    /// Real links that a URL parser, or a comparison by characters, could change.
    static let realLinks = [
        "claude://claude.ai/epitaxy/local_1a-2b",
        "claude://claude.ai/chat/a%2Fb%20c%c3%a9%",
        "claude://claude.ai/magic-link#code:with/slashes?and=more#again",
        "claude://resume?session=1&next=https://example.com//x//",
        "claude://claude.ai//double//slashes/",
        "claude://claude.ai/chat/ação-日本-🙂",
        "claude://claude.ai/chat/e\u{301}-and-\u{e9}",
        "\u{301}starts-with-a-combining-mark",
        "/", "//", "?", "#", " leading and trailing ", "claude://x/../y/./z", "CLAUDE://Claude.AI/Chat",
        "ai-account-switch://open/work/claude://code", "tab\tand\nline break",
    ]

    @Test(arguments: realLinks)
    func realLinkIsPassedOnByteForByte(_ real: String) throws {
        let link = try #require(AccountLink(RawLink("ai-account-switch://open/work/" + real)))
        #expect(link.accountID == AccountID("work"))
        #expect(Array(try #require(link.realLink).text.utf8) == Array(real.utf8))
    }

    @Test(arguments: ["ai-account-switch://open/work", "ai-account-switch://open/work/"])
    func emptyRealLinkIsNoRealLink(_ text: String) throws {
        let link = try #require(AccountLink(RawLink(text)))
        #expect(link.accountID == AccountID("work"))
        #expect(link.realLink == nil)
    }

    @Test func schemeAndActionIgnoreLetterCase() throws {
        let link = try #require(AccountLink(RawLink("AI-Account-Switch://OPEN/work/claude://code")))
        #expect(link.realLink == RawLink("claude://code"))
    }

    @Test(arguments: [
        "", "work", "claude://open/work", "ai-account-switch:open/work", "ai-account-switch:/open/work",
        "ai-account-switch://", "ai-account-switch://open", "ai-account-switch://open/",
        "ai-account-switch://open//claude://code", "ai-account-switch://close/work",
        "ai-account-switch://openwork/x", "ai-account-switch://open?x/work", " ai-account-switch://open/work",
    ])
    func refusesOtherText(_ text: String) { #expect(AccountLink(RawLink(text)) == nil) }

    @Test(arguments: ["Work", "work?x", "w%6Frk", "claude:"])
    func invalidIDNamesNoAccount(_ id: String) throws {
        let link = try #require(AccountLink(RawLink("ai-account-switch://open/\(id)/claude://code")))
        #expect(link.accountID == nil)
    }

    @Test func accountGivesItsOwnLink() throws {
        #expect(account("work").link == "ai-account-switch://open/work")
        #expect(AccountLink(RawLink(account("work").link))?.accountID == AccountID("work"))
    }

    @Test func foundationKeepsAnAccountLinkUnchanged() throws {
        let text = "ai-account-switch://open/work/claude://claude.ai/chat/a%2Fb?x=1#y"
        #expect(try #require(URL(string: text)).absoluteString == text)
    }
}

import Testing
@testable import AccountSwitchCore

/// Every row of the results table in `docs/design.md`.
struct DecisionTests {
    let accounts = [account("home"), account("work"), account("else", app: "other")]

    func decide(
        _ text: String, open: Set<String> = [], accounts: [Account]? = nil, marked: [String: AccountID] = [:]
    ) throws -> Decision {
        let link = try #require(AccountLink(RawLink("ai-account-switch://open/" + text)))
        return .decide(link, in: DecisionContext(
            catalog: catalog, accounts: accounts ?? self.accounts, open: Set(open.compactMap { AccountID($0) }),
            defaultAccounts: marked))
    }

    let home = AccountID("home")!, work = AccountID("work")!, other = AccountID("else")!

    @Test(arguments: [
        "claude://claude.ai/chat/1", "claude://claude.ai/project/1", "claude://claude.ai/new",
        "claude://claude.ai/epitaxy/local_1", "claude://code", "claude://resume?session=1", "claude://cowork/1",
    ])
    func openAccountGetsTheLinkWithoutAQuestion(_ link: String) throws {
        #expect(try decide("work/" + link, open: ["work", "home"]) == .send(work))
    }

    @Test func closedAccountIsOpenedFirst() throws {
        #expect(try decide("work/claude://claude.ai/chat/1", open: ["home"]) == .openThenSend(work))
    }

    @Test(arguments: ["work", "work/"], [[], ["work"]] as [Set<String>])
    func withoutARealLinkTheAccountIsShown(_ text: String, open: Set<String>) throws {
        #expect(try decide(text, open: open) == .show(work))
    }

    @Test func unknownAccountAsks() throws {
        let kind = SupportedApp.claude.kind(of: RawLink("claude://claude.ai/chat/1"))
        #expect(try decide("nobody/claude://claude.ai/chat/1") == .ask(
            Question(kind: kind, accounts: [home, work], notice: .unknownAccount)))
        #expect(try decide("nobody") == .ask(
            Question(kind: nil, accounts: [home, work, other], notice: .unknownAccount)))
    }

    @Test func defaultNamesTheDefaultAccountWhateverItsID() throws {
        let accounts = [account("home"), originalAccount("work")]
        let chat = "claude://claude.ai/chat/1"
        for name in ["default", "work"] {
            #expect(try decide("\(name)/\(chat)", open: ["work"], accounts: accounts) == .send(work))
            #expect(try decide("\(name)/\(chat)", accounts: accounts) == .openThenSend(work))
            #expect(try decide(name, accounts: accounts) == .show(work))
        }
        let signIn = "claude://claude.ai/magic-link"
        #expect(try decide("default/" + signIn, open: ["work"], accounts: accounts) == .ask(Question(
            kind: SupportedApp.claude.kind(of: RawLink(signIn)), accounts: [home, work],
            preselection: Preselection(account: work, reason: .namedByLink))))
    }

    @Test func markedAccountIsTheDefault() throws {
        let accounts = [account("home"), originalAccount("work")]
        let chat = "claude://claude.ai/chat/1"
        #expect(try decide("default/" + chat, accounts: accounts, marked: ["claude": home]) == .openThenSend(home))
        #expect(try decide("work/" + chat, accounts: accounts, marked: ["claude": home]) == .openThenSend(work))
        let gone = ["claude": AccountID("gone")!]
        #expect(try decide("default/" + chat, accounts: accounts, marked: gone) == .openThenSend(work))
        // A mark of one app doesn't count for another.
        #expect(try decide("default/" + chat, accounts: accounts, marked: ["other": home]) == .openThenSend(work))
    }

    @Test func defaultFollowsTheAppOfTheLink() throws {
        let accounts = [originalAccount("work"), originalAccount("else", app: otherApp)]
        #expect(try decide("default/claude://claude.ai/chat/1", accounts: accounts) == .openThenSend(work))
        #expect(try decide("default/other://threads/1", accounts: accounts) == .openThenSend(other))
        #expect(try decide("default", accounts: accounts) == .show(work))
    }

    @Test func defaultWithoutADefaultAccountAsks() throws {
        #expect(try decide("default") == .ask(
            Question(kind: nil, accounts: [home, work, other], notice: .unknownAccount)))
    }

    @Test func anAccountThatAlreadyHasTheIDDefaultKeepsItsLinks() throws {
        let accounts = [originalAccount("work"), account("default")]
        #expect(try decide("default", accounts: accounts) == .show(.default))
        #expect(try decide("default", accounts: accounts, marked: ["claude": work]) == .show(.default))
    }

    @Test func linkOfAnotherAppAsksForThatApp() throws {
        let kind = SupportedApp.claude.kind(of: RawLink("claude://claude.ai/chat/1"))
        #expect(try decide("else/claude://claude.ai/chat/1", open: ["else"]) == .ask(
            Question(kind: kind, accounts: [home, work], notice: .otherApp(named: other))))
        #expect(try decide("work/other://threads/1") == .ask(
            Question(kind: otherApp.kind(of: RawLink("other://threads/1")), accounts: [other],
                     notice: .otherApp(named: work))))
    }

    @Test(arguments: [
        "claude://claude.ai/mcp-auth-callback/x", "claude://login/google-auth", "claude://claude.ai/magic-link#x",
        "claude://claude.ai/sso-callback", "claude://claude.ai/something-new", "claude://claude.ai/chat/../magic-link",
    ], [[], ["work"]] as [Set<String>])
    func signInAndUnknownLinksAskWithTheNamedAccount(_ link: String, open: Set<String>) throws {
        #expect(try decide("work/" + link, open: open) == .ask(Question(
            kind: SupportedApp.claude.kind(of: RawLink(link)), accounts: [home, work],
            preselection: Preselection(account: work, reason: .namedByLink))))
    }

    @Test func signInAsksEvenWithOneAccount() throws {
        guard case .ask = try decide("work/claude://claude.ai/magic-link", accounts: [account("work")]) else {
            Issue.record("It must ask")
            return
        }
    }

    @Test(arguments: [
        "https://example.com/", "file:///etc/passwd", "claude", "no link", "javascript:alert(1)",
        "ai-account-switch://open/work/claude://code",
    ])
    func linksOfOtherAppsAreRefused(_ link: String) throws {
        #expect(try decide("work/" + link, open: ["work"]) == .refuse(.unsupportedLink))
        #expect(try decide("nobody/" + link) == .refuse(.unsupportedLink))
    }

    @Test func nothingToChooseFromIsRefused() throws {
        #expect(try decide("work/claude://code", accounts: []) == .refuse(.noAccounts))
        #expect(try decide("work", accounts: []) == .refuse(.noAccounts))
        #expect(try decide("else/claude://code", accounts: [account("else", app: "other")]) == .refuse(.noAccounts))
    }

    @Test func accountsOfAnAppThatWeDoNotKnowAreNotOffered() throws {
        let future = account("later", app: "future")
        #expect(try decide("later", accounts: [future, account("work")]) == .ask(
            Question(kind: nil, accounts: [work], notice: .unknownAccount)))
    }
}

struct WaitingListTests {
    @Test func ignoresExactCopiesOnly() throws {
        var list = WaitingList()
        let added = list.add(RawLink("claude://code/caf\u{e9}"))
        let first = try #require(added)
        let copy = list.add(RawLink("claude://code/caf\u{e9}"))
        #expect(copy == nil)
        // Equal as Swift strings, but different links.
        let decomposed = list.add(RawLink("claude://code/cafe\u{301}")), encoded = list.add(RawLink("claude://code/caf%C3%A9"))
        #expect(decomposed != nil && encoded != nil)
        #expect(list.entries.count == 3)

        list.remove(first.id)
        #expect(list.entries.count == 2)
        let later = list.add(RawLink("claude://code/caf\u{e9}"))
        let again = try #require(later)
        #expect(again.id != first.id)
        #expect(list.entries.last?.id == again.id)
    }
}

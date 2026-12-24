import Foundation
import Testing
@testable import AccountSwitchCore

/// The five rules in "Choosing the account" of `docs/design.md`, for links that name no account.
struct RuleTests {
    let home = AccountID("home")!, work = AccountID("work")!, other = AccountID("else")!
    let chat = "claude://claude.ai/chat/1", session = "claude://claude.ai/epitaxy/local_1"
    static let signIn = [
        "claude://claude.ai/mcp-auth-callback/x", "claude://login/google-auth", "claude://claude.ai/magic-link#x",
        "claude://claude.ai/sso-callback",
    ]
    static let unknown = ["claude://claude.ai/something-new", "claude://claude.ai/chat/../magic-link", "claude:x"]

    func context(
        _ accounts: [String] = ["home", "work"], open: [String] = ["home"], rules: [LinkGroup: LinkRule] = [:],
        clues: LinkClues = LinkClues(), unknown: Bool = false
    ) -> DecisionContext {
        var saved = LinkRules()
        for (group, rule) in rules { saved["claude", group] = rule }
        return DecisionContext(
            catalog: catalog, accounts: accounts.map { account($0) } + [account("else", app: "other")],
            open: Set(open.compactMap { AccountID($0) }), rules: saved, clues: clues, hasUnknownAccount: unknown)
    }

    func question(_ decision: Decision) throws -> Question {
        guard case .ask(let question) = decision else {
            Issue.record("It must ask, not \(decision)")
            throw CancellationError()
        }
        return question
    }

    @Test(arguments: signIn + unknown + ["claude://claude.ai/chat/1", "claude://code", "claude://cowork"])
    func rule1SingleAccountGetsEveryLink(_ link: String) {
        #expect(Decision.decide(RawLink(link), in: context(["home"])) == .send(home))
        #expect(Decision.decide(RawLink(link), in: context(["home"], open: [])) == .openThenSend(home))
    }

    @Test func rule1ComesBeforeASavedRule() {
        #expect(Decision.decide(RawLink(chat), in: context(["home"], rules: [.chats: .ask])) == .send(home))
        #expect(Decision.decide(RawLink(chat), in: context(["home"], rules: [.chats: .account(work)])) == .send(home))
    }

    @Test func rule1NeedsEveryOpenAppToBeRecognized() throws {
        let asked = try question(.decide(RawLink(Self.signIn[0]), in: context(["home"], unknown: true)))
        #expect(asked.accounts == [home] && asked.notice == .unrecognizedApp)
    }

    @Test(arguments: signIn + unknown)
    func rule2SignInAndUnknownLinksAskWhateverIsSaved(_ link: String) throws {
        // `LinkRules` refuses such a rule, so this also covers a settings file that was edited by hand.
        let rules = Dictionary(uniqueKeysWithValues: LinkGroup.allCases.map { ($0, LinkRule.account(work)) })
        let asked = try question(.decide(RawLink(link), in: context(
            rules: rules, clues: LinkClues(withSession: [work]))))
        #expect(asked.accounts == [home, work])
        #expect(!asked.canRemember)
    }

    @Test(arguments: [
        ("claude://claude.ai/chat/1", LinkGroup.chats), ("claude://claude.ai/project/1", .chats),
        ("claude://claude.ai/new", .chats), ("claude://code", .sessions), ("claude://cowork/1", .cowork),
    ])
    func rule3SavedAccountGetsItsGroup(_ link: String, _ group: LinkGroup) throws {
        #expect(Decision.decide(RawLink(link), in: context(rules: [group: .account(work)])) == .openThenSend(work))
        #expect(Decision.decide(RawLink(link), in: context(rules: [group: .account(home)])) == .send(home))
        for another in LinkGroup.allCases where another != group {
            _ = try question(.decide(RawLink(link), in: context(rules: [another: .account(work)])))
        }
    }

    @Test func rule3ComesBeforeTheSession() throws {
        let clues = LinkClues(withSession: [home])
        #expect(Decision.decide(RawLink(session), in: context(
            rules: [.sessions: .account(work)], clues: clues)) == .openThenSend(work))
        _ = try question(.decide(RawLink(session), in: context(rules: [.sessions: .ask], clues: clues)))
    }

    @Test(arguments: ["gone", "else"])
    func ruleForAMissingAccountAsks(_ id: String) throws {
        let rule = LinkRule.account(AccountID(id)!)
        let asked = try question(.decide(RawLink(session), in: context(
            rules: [.sessions: rule], clues: LinkClues(withSession: [work]))))
        #expect(asked.notice == .ruleWithoutAccount && asked.canRemember)
    }

    @Test func rule4OneAccountWithTheSessionGetsIt() throws {
        #expect(Decision.decide(RawLink(session), in: context(clues: LinkClues(withSession: [work])))
            == .openThenSend(work))
        for several in [[], [home, work], [other]] as [Set<AccountID>] {
            _ = try question(.decide(RawLink(session), in: context(clues: LinkClues(withSession: several))))
        }
        // The session of a chat link makes no sense.
        _ = try question(.decide(RawLink(chat), in: context(clues: LinkClues(withSession: [work]))))
    }

    @Test(arguments: ["claude://claude.ai/chat/1", "claude://code", "claude://cowork"])
    func rule5OtherwiseAsks(_ link: String) throws {
        let asked = try question(.decide(RawLink(link), in: context()))
        #expect(asked.accounts == [home, work])
        #expect(asked.canRemember && asked.preselection == nil && asked.notice == nil)
    }

    @Test func preselectionDependsOnTheGroup() throws {
        let clues = LinkClues(beforeBrowser: work, usedLast: home)
        for link in Self.signIn {
            #expect(try question(.decide(RawLink(link), in: context(clues: clues))).preselection
                == Preselection(account: work, reason: .beforeBrowser))
            #expect(try question(.decide(RawLink(link), in: context(clues: LinkClues(usedLast: home)))).preselection == nil)
        }
        var fromOtherApp = clues
        fromOtherApp.isFromOtherApp = true
        #expect(try question(.decide(RawLink(Self.signIn[0]), in: context(clues: fromOtherApp))).preselection
            == Preselection(account: work, reason: .beforeBrowser))
        for link in Self.unknown + [chat, session, "claude://cowork"] {
            // It can be the end of a connector sign-in.
            #expect(try question(.decide(RawLink(link), in: context(clues: clues))).preselection
                == Preselection(account: work, reason: .beforeBrowser))
            #expect(try question(.decide(RawLink(link), in: context(clues: fromOtherApp))).preselection
                == Preselection(account: home, reason: .usedLast))
            #expect(try question(.decide(RawLink(link), in: context(clues: LinkClues(usedLast: home)))).preselection
                == Preselection(account: home, reason: .usedLast))
            // A guess that isn't an account of the link's app doesn't hide the other one.
            let gone = LinkClues(beforeBrowser: other, usedLast: home)
            #expect(try question(.decide(RawLink(link), in: context(clues: gone))).preselection
                == Preselection(account: home, reason: .usedLast))
        }
        #expect(try question(.decide(RawLink(chat), in: context(clues: LinkClues(usedLast: other)))).preselection == nil)
    }

    @Test func onlyItsOwnAppGetsALink() {
        #expect(Decision.decide(RawLink("other://threads/1"), in: context()) == .openThenSend(other))
        #expect(Decision.decide(RawLink("https://example.com"), in: context()) == .refuse(.unsupportedLink))
        #expect(Decision.decide(RawLink(chat), in: context([])) == .refuse(.noAccounts))
    }

    @Test func rulesDoNotApplyToAccountLinks() throws {
        let link = try #require(AccountLink(RawLink("ai-account-switch://open/home/" + chat)))
        #expect(Decision.decide(link, in: context(rules: [.chats: .account(work)])) == .send(home))
        let missing = try #require(AccountLink(RawLink("ai-account-switch://open/nobody/" + chat)))
        let asked = try question(.decide(missing, in: context(rules: [.chats: .account(work)])))
        #expect(!asked.canRemember)
    }

    @Test func sessionIsOnlySearchedWhenItCanDecide() {
        func needed(_ link: String, _ context: DecisionContext) -> Bool {
            Decision.sessionToFind(for: RawLink(link), in: context) != nil
        }
        #expect(needed(session, context()))
        #expect(!needed(session, context(["home"])))
        #expect(!needed(session, context(rules: [.sessions: .account(work)])))
        #expect(!needed(session, context(rules: [.sessions: .account(AccountID("gone")!)])))
        #expect(!needed(session, context(rules: [.sessions: .ask])))
        #expect(!needed(chat, context()))
        #expect(!needed("claude://code", context()))
    }
}

struct SavedRulesTests {
    func rules(_ text: String) throws -> LinkRules {
        try JSONDecoder().decode(PrivateSettings.self, from: Data(#"{"rules": \#(text)}"#.utf8)).rules
    }

    @Test func survivesSaving() throws {
        var settings = PrivateSettings()
        settings.rules["claude", .chats] = .account(AccountID("ask")!)
        settings.rules["claude", .sessions] = .ask
        settings.rules["other", .cowork] = .account(AccountID("work")!)
        settings.colors["work"] = .pink
        var links = LinkReceiving()
        links.isOn = true
        links.previousApp = LinkApp(bundleID: "x", path: "/x.app")
        settings.links = ["claude": links, "chatgpt": LinkReceiving()]
        #expect(try JSONDecoder().decode(PrivateSettings.self, from: JSONEncoder().encode(settings)) == settings)
        settings.rules["claude", .chats] = .automatic
        settings.rules["claude", .sessions] = .automatic
        settings.rules["other", .cowork] = .automatic
        #expect(settings.rules == LinkRules())
    }

    @Test func signInAndUnknownLinksNeverGetARule() throws {
        let edited = try rules(#"{"claude": {"sign_in": "account:work", "unknown": "account:work", "chats": "account:work"}}"#)
        #expect(edited["claude", .signIn] == .automatic && edited["claude", .unknown] == .automatic)
        #expect(edited["claude", .chats] == .account(AccountID("work")!))
        var changed = LinkRules()
        changed["claude", .signIn] = .account(AccountID("work")!)
        changed["claude", .unknown] = .ask
        #expect(changed == LinkRules())
    }

    @Test(arguments: [
        "5", "[]", #"{"claude": 1}"#, #"{"claude": {"chats": 1}}"#, #"{"claude": {"chats": "work"}}"#,
        #"{"claude": {"later": "account:work"}}"#, "null",
    ])
    func valuesThatMakeNoSenseAreIgnored(_ text: String) throws {
        #expect(try rules(text) == LinkRules())
    }

    @Test func invalidAccountIDAsks() throws {
        #expect(try rules(#"{"claude": {"sessions": "account:../x"}}"#)["claude", .sessions] == .ask)
    }

    @Test func settingsOfStage1StillLoad() throws {
        let old = #"{"app_paths": {"work": "/Applications/Claude Work.app"}}"#
        let settings = try JSONDecoder().decode(PrivateSettings.self, from: Data(old.utf8))
        #expect(settings.appPaths == ["work": "/Applications/Claude Work.app"])
        #expect(settings.rules == LinkRules() && settings.colors.isEmpty && settings.links.isEmpty)
    }

    @Test func wrongValuesDoNotLoseTheRest() throws {
        let text = #"{"app_paths": {"a": "/a"}, "colors": {"a": "green", "b": "plaid"}, "links": {"receive": "yes"}}"#
        let settings = try JSONDecoder().decode(PrivateSettings.self, from: Data(text.utf8))
        #expect(settings.appPaths == ["a": "/a"] && settings.colors == ["a": .green] && settings.links.isEmpty)
    }

    /// Up to 0.4.0, the settings had only the links of Claude.
    @Test func linksOfVersion040BecomeThoseOfClaude() throws {
        let old = #"{"links": {"receive": true, "holding": true, "previous_app": {"bundle_id": "x", "path": "/x.app"}}}"#
        let settings = try JSONDecoder().decode(PrivateSettings.self, from: Data(old.utf8))
        let claude = try #require(settings.links["claude"])
        #expect(settings.links.count == 1)
        #expect(claude.isOn && claude.isHolding && claude.previousApp == LinkApp(bundleID: "x", path: "/x.app"))
        #expect(try JSONDecoder().decode(PrivateSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }

    @Test func oneWrongAppDoesNotLoseTheOthers() throws {
        let text = #"{"received_links": {"claude": 5, "chatgpt": {"receive": true}}, "links": {"receive": true}}"#
        let settings = try JSONDecoder().decode(PrivateSettings.self, from: Data(text.utf8))
        #expect(settings.links.keys.sorted() == ["chatgpt"])
    }
}

struct BrowserMemoryTests {
    @Test func forgetsAfter15Minutes() {
        var memory = BrowserMemory()
        let start = ContinuousClock.now, work = AccountID("work")!, home = AccountID("home")!
        #expect(memory.account(at: start) == nil)
        memory.browserCameForward(after: work, at: start)
        #expect(memory.account(at: start + .seconds(15 * 60 - 1)) == work)
        #expect(memory.account(at: start + .seconds(15 * 60)) == nil)
        memory.browserCameForward(after: home, at: start + .seconds(20 * 60))
        #expect(memory.account(at: start + .seconds(34 * 60)) == home)
    }
}

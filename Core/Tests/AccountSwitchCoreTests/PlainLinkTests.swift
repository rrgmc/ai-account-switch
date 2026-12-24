import Foundation
import Testing
@testable import AccountSwitchCore

@MainActor
final class FakeSessions: SessionFinding {
    var found: Set<AccountID> = []
    var searches = 0
    var whileSearching: (() -> Void)?

    func accounts(with session: SessionReference, among accounts: [Account]) async -> Set<AccountID> {
        searches += 1
        await Task.yield()
        whileSearching?()
        return found
    }
}

/// Links that name no account, from their arrival to their result.
@MainActor
struct PlainLinkTests {
    let temporary: TemporaryFolder
    let runtime = FakeRuntime()
    let presenter = FakePresenter()
    let sessions = FakeSessions()
    let clock = Clock()
    let log = FlowTests.Log()
    let directory: AccountDirectory
    let coordinator: LinkCoordinator
    let home = AccountID("home")!, work = AccountID("work")!

    final class Clock { var now = ContinuousClock.now }

    init() throws {
        temporary = try TemporaryFolder()
        // What stage 1 saved.
        let old = #"{"app_paths": {"home": "/Apps/Claude Home.app", "work": "/Apps/Claude Work.app"}}"#
        try Data(old.utf8).write(to: SettingsFile(folder: temporary.url).url)
        try AccountsFile(folder: temporary.url).write([account("home"), account("work")])
        let clock = clock, log = log
        directory = AccountDirectory(
            catalog: catalog, runtime: runtime, folder: temporary.url, now: { clock.now }, log: { log.lines.append($0) })
        coordinator = LinkCoordinator(directory: directory, runtime: runtime, sessions: sessions) { log.lines.append($0) }
        coordinator.presenter = presenter
        runtime.start("home")
        runtime.start("work")
    }

    func receive(_ link: String) { coordinator.receive(RawLink(link)) }

    func settle() async { for _ in 0..<100 { await Task.yield() } }

    func front(_ pid: Int32?) {
        runtime.frontProcess = pid
        directory.refresh()
    }

    @Test func askedChatGoesToTheChosenAccount() async throws {
        front(502)
        receive("claude://claude.ai/chat/1#\(fakeCode)")
        let chooser = try #require(presenter.chooser)
        #expect(chooser.title == "Open a chat" && chooser.highlighted == work)
        #expect(chooser.reason(for: chooser.rows[1]) == "Used last" && chooser.reason(for: chooser.rows[0]) == nil)
        #expect(chooser.rememberLabel == "Remember for chats and projects" && !chooser.remembers)
        #expect(runtime.sent.isEmpty)
        chooser.answer(.account(home))
        await settle()
        #expect(runtime.sent.map(\.link) == ["claude://claude.ai/chat/1#\(fakeCode)"])
        #expect(runtime.sent.map(\.pid) == [501])
        #expect(coordinator.lastResult == "chat, sent to Home")
        #expect(directory.settings.value.rules == LinkRules())
        // The account that got the link is now the one used last.
        #expect(directory.lastUsed["claude"] == home)
    }

    @Test func rememberedAnswerAppliesToTheLinksThatWait() async throws {
        receive("claude://claude.ai/chat/1")
        receive("claude://claude.ai/project/2")
        receive("claude://claude.ai/magic-link#3")
        let chooser = try #require(presenter.chooser)
        #expect(chooser.waiting == 2)
        chooser.remembers = true
        chooser.answer(.account(work))
        await settle()
        #expect(runtime.sent.map(\.link) == ["claude://claude.ai/chat/1", "claude://claude.ai/project/2"])
        #expect(presenter.messages.first?.detail == "Saved for chats and projects. You can change this in Settings.")
        let signIn = try #require(presenter.chooser)
        #expect(signIn.title == "Finish signing in" && signIn.rememberLabel == nil && signIn.waiting == 0)
        #expect(try SettingsFile(folder: temporary.url).read().rules["claude", .chats] == .account(work))
        #expect(presenter.choosers == 2)
    }

    @Test func cancelDoesNotSaveARule() throws {
        receive("claude://claude.ai/chat/1")
        let chooser = try #require(presenter.chooser)
        chooser.remembers = true
        chooser.answer(.cancel)
        #expect(directory.settings.value.rules == LinkRules())
        #expect(coordinator.unfinished == 0)
    }

    @Test func signInNeverBecomesARule() async throws {
        receive("claude://claude.ai/magic-link")
        let chooser = try #require(presenter.chooser)
        chooser.remembers = true
        chooser.answer(.account(work))
        await settle()
        #expect(directory.settings.value.rules == LinkRules())
    }

    @Test func signInPreselectsTheAccountBeforeTheBrowser() async throws {
        let link = "claude://claude.ai/mcp-auth-callback/x?code=\(fakeCode)"
        front(502)
        front(nil)
        directory.browserCameForward(after: 502)
        // The user looks at another account, and another app comes before the browser.
        front(501)
        directory.browserCameForward(after: 77)
        receive(link)
        var chooser = try #require(presenter.chooser)
        #expect(chooser.title == "Finish connecting a connector" && chooser.highlighted == work)
        #expect(chooser.reason(for: chooser.rows[1]) == "In front when your browser opened")
        await settle()
        #expect(runtime.sent.isEmpty)
        chooser.answer(.cancel)

        clock.now += BrowserMemory.lifetime
        receive(link)
        chooser = try #require(presenter.chooser)
        #expect(chooser.highlighted == nil)
    }

    @Test func newChatAfterABrowserPreselectsTheAccountBeforeIt() throws {
        front(502)
        directory.browserCameForward(after: 502)
        front(501)
        receive("claude://claude.ai/new")
        var chooser = try #require(presenter.chooser)
        #expect(chooser.highlighted == work)
        #expect(chooser.reason(for: chooser.rows[1]) == "In front when your browser opened")
        chooser.answer(.cancel)

        // A link that was opened in a mail app has nothing to do with the browser.
        runtime.isOtherAppInFront = true
        receive("claude://claude.ai/new")
        chooser = try #require(presenter.chooser)
        #expect(chooser.highlighted == home)
    }

    @Test func sessionGoesToTheAccountThatHasIt() async {
        sessions.found = [work]
        receive("claude://claude.ai/epitaxy/local_1")
        // A copy that arrives during the search is ignored.
        receive("claude://claude.ai/epitaxy/local_1")
        await settle()
        #expect(sessions.searches == 1 && presenter.choosers == 0)
        #expect(runtime.sent.map(\.pid) == [502])
        #expect(coordinator.lastResult == "Claude Code session, sent to Work")
    }

    @Test func sessionOfSeveralAccountsAsks() async throws {
        sessions.found = [home, work]
        receive("claude://claude.ai/epitaxy/local_1")
        await settle()
        #expect(try #require(presenter.chooser).rememberLabel == "Remember for Claude Code sessions")
        #expect(runtime.sent.isEmpty)
    }

    @Test func severalLinksOfBothTypesAtOnce() async throws {
        sessions.found = [home]
        receive("claude://claude.ai/chat/1")
        receive("ai-account-switch://open/work/claude://claude.ai/chat/2")
        receive("claude://claude.ai/epitaxy/local_3")
        receive("ai-account-switch://open/work/claude://claude.ai/magic-link#4")
        await settle()
        #expect(runtime.sent.map(\.link).sorted() == ["claude://claude.ai/chat/2", "claude://claude.ai/epitaxy/local_3"])
        #expect(presenter.choosers == 1)
        #expect(try #require(presenter.chooser).waiting == 1)
        try #require(presenter.chooser).answer(.account(home))
        try #require(presenter.chooser).answer(.account(work))
        await settle()
        #expect(runtime.sent.count == 4 && coordinator.unfinished == 0 && presenter.chooser == nil)
    }

    @Test func singleAccountGetsPlainLinksButNotAccountSignIns() async throws {
        let folder = try TemporaryFolder()
        try AccountsFile(folder: folder.url).write([account("work")])
        let runtime = FakeRuntime()
        runtime.start("work")
        let directory = AccountDirectory(catalog: catalog, runtime: runtime, folder: folder.url)
        let coordinator = LinkCoordinator(directory: directory, runtime: runtime, sessions: sessions) { _ in }
        coordinator.presenter = presenter
        coordinator.receive(RawLink("claude://claude.ai/magic-link#1"))
        coordinator.receive(RawLink("claude://claude.ai/epitaxy/local_1"))
        await settle()
        #expect(runtime.sent.count == 2 && presenter.choosers == 0 && sessions.searches == 0)
        coordinator.receive(RawLink("ai-account-switch://open/work/claude://claude.ai/magic-link#2"))
        #expect(presenter.choosers == 1)

        // A second Claude that we can't recognize could have started the sign-in.
        try #require(presenter.chooser).answer(.cancel)
        runtime.running.append(ObservedProcess(app: "claude", pid: 9, appPath: "/Applications/Claude.app", details: nil))
        coordinator.receive(RawLink("claude://claude.ai/magic-link#3"))
        #expect(presenter.choosers == 2 && presenter.chooser?.notice != nil)
    }

    @Test func accountThatClosesWhileTheChooserIsOpen() async throws {
        receive("claude://claude.ai/chat/1")
        let chooser = try #require(presenter.chooser)
        #expect(chooser.rows.map(\.id) == [home, work] && chooser.rows.map(\.isOpen) == [true, true])
        runtime.running.removeAll { $0.pid == 501 }
        directory.refresh()
        coordinator.accountsChanged()
        // The order stays, so that a key can't hit another account.
        #expect(chooser.rows.map(\.id) == [home, work] && chooser.rows.map(\.isOpen) == [false, true])
        #expect(chooser.state(of: chooser.rows[0]) == "Closed, opens first")
        chooser.answer(.account(home))
        await settle()
        #expect(runtime.opened.map(\.path) == ["/Apps/Claude.app"])
        #expect(runtime.sent.count == 1 && runtime.sent[0].pid == 503)
    }

    @Test func accountThatGetsAnotherIDWhileTheChooserIsOpen() async throws {
        front(501)
        receive("claude://claude.ai/chat/1")
        let chooser = try #require(presenter.chooser)
        directory.changeID(of: home, to: "house")
        coordinator.accountsChanged()
        #expect(chooser.highlighted?.text == "house" && chooser.reason(for: chooser.rows[0]) != nil)
        chooser.answer(.account(chooser.rows[0].id))
        await settle()
        #expect(runtime.sent.map(\.pid) == [501])
    }

    @Test func quittingDropsWhatWaits() async throws {
        receive("claude://claude.ai/chat/1")
        receive("claude://claude.ai/magic-link#\(fakeCode)")
        runtime.running.removeAll { $0.pid == 502 }
        receive("ai-account-switch://open/work/claude://claude.ai/chat/2")
        let chooser = try #require(presenter.chooser)
        coordinator.stop()
        #expect(presenter.chooser == nil && coordinator.unfinished == 0)
        chooser.answer(.account(home))
        receive("claude://claude.ai/chat/3")
        await settle()
        #expect(runtime.sent.isEmpty && presenter.chooser == nil)
        #expect(log.lines.contains("Dropped 3 waiting links"))
    }

    @Test func quittingDuringTheSearch() async {
        sessions.found = [work]
        let coordinator = coordinator
        sessions.whileSearching = { coordinator.stop() }
        receive("claude://claude.ai/epitaxy/local_1")
        await settle()
        #expect(runtime.sent.isEmpty && presenter.choosers == 0)
    }

    @Test func noCodeInLogMessagesResultsOrFiles() async throws {
        runtime.sendFailure = .notSent(-600)
        sessions.found = [work]
        for link in [
            "claude://claude.ai/chat/\(fakeCode)", "claude://claude.ai/mcp-auth-callback/\(fakeCode)?code=\(fakeCode)",
            "claude://claude.ai/magic-link#\(fakeCode)", "claude://claude.ai/epitaxy/\(fakeCode)",
            "claude://resume?session=\(fakeCode)", "claude://claude.ai/\(fakeCode)", "claude:\(fakeCode)",
            "claude://cowork/\(fakeCode)", "https://example.com/\(fakeCode)", "other://threads/\(fakeCode)",
        ] {
            receive(link)
            await settle()
            if let chooser = presenter.chooser {
                #expect(!"\(chooser.title)\(chooser.notice ?? "")\(chooser.rememberLabel ?? "")".contains(fakeCode))
                chooser.remembers = true
                chooser.answer(.account(work))
            }
            await settle()
            #expect(coordinator.lastResult?.contains(fakeCode) == false)
        }
        #expect(coordinator.unfinished == 0)
        #expect(!log.lines.joined().contains(fakeCode))
        #expect(!"\(presenter.messages)".contains(fakeCode))
        for name in try FileManager.default.contentsOfDirectory(atPath: temporary.url.path) {
            let text = try String(contentsOf: temporary.url.appendingPathComponent(name), encoding: .utf8)
            #expect(!text.contains(fakeCode))
        }
    }
}

@MainActor
struct AccountEditingTests {
    let temporary: TemporaryFolder
    let runtime = FakeRuntime()
    let directory: AccountDirectory
    let home = AccountID("home")!, work = AccountID("work")!

    init() throws {
        temporary = try TemporaryFolder()
        var settings = PrivateSettings()
        settings.appPaths = ["home": "/Apps/Claude Home.app", "work": "/Apps/Claude Work.app"]
        settings.rules["claude", .chats] = .account(AccountID("work")!)
        try SettingsFile(folder: temporary.url).write(settings)
        try AccountsFile(folder: temporary.url).write([account("home"), account("work")])
        directory = AccountDirectory(catalog: catalog, runtime: runtime, folder: temporary.url)
        runtime.start("work")
        runtime.frontProcess = 501
        directory.refresh()
    }

    func reloaded() -> AccountDirectory {
        AccountDirectory(catalog: catalog, runtime: runtime, folder: temporary.url)
    }

    @Test func nameChangesAlone() {
        directory.rename(work, to: "  Big\n client ")
        #expect(directory.account(work)?.name == "Big client")
        directory.rename(work, to: " \n ")
        #expect(directory.account(work)?.name == "Big client")
        directory.rename(work, to: String(repeating: "x", count: 200))
        #expect(directory.account(work)?.name.count == AccountDirectory.maximumNameLength)
        directory.refresh()
        #expect(reloaded().account(work)?.name.count == AccountDirectory.maximumNameLength)
    }

    @Test func everythingFollowsANewID() throws {
        directory.browserCameForward(after: 501)
        let color = directory.color(of: work)
        directory.changeID(of: work, to: "office")
        let office = try #require(AccountID("office"))
        #expect(directory.account(work) == nil && directory.account(office)?.name == "Work")
        #expect(directory.openAccounts[office]?.pid == 501 && directory.front == office)
        #expect(directory.lastUsed["claude"] == office && directory.accountBeforeBrowser(app: "claude") == office)
        #expect(directory.color(of: office) == color)
        directory.refresh()
        #expect(directory.accounts.count == 2)

        let next = reloaded()
        #expect(next.appPath(of: office) == directory.appPath(of: office) && next.color(of: office) == color)
        #expect(next.settings.value.rules["claude", .chats] == .account(office))
        #expect(next.settings.value.appPaths["work"] == nil)
    }

    @Test func idMustBeValidAndFree() {
        #expect(directory.problem(withID: "Work", for: work) == .invalid)
        #expect(directory.problem(withID: "", for: work) == .invalid)
        #expect(directory.problem(withID: "home", for: work) == .taken)
        #expect(directory.problem(withID: "work", for: work) == nil)
        directory.changeID(of: work, to: "home")
        directory.changeID(of: work, to: "no good")
        #expect(directory.accounts.map(\.id) == [home, work])
    }

    @Test func onlyTheDefaultAccountCanHaveTheIDDefault() throws {
        try AccountsFile(folder: temporary.url).write([account("home"), originalAccount("default")])
        let directory = reloaded()
        #expect(directory.problem(withID: "default", for: home) == .taken)
        directory.changeID(of: .default, to: "work")
        #expect(directory.account(work).map(directory.isDefaultForLinks) == true)
        #expect(directory.account(home).map(directory.isDefaultForLinks) == false)
        #expect(directory.problem(withID: "default", for: home) == .reserved)
        directory.changeID(of: home, to: "default")
        #expect(directory.account(home) != nil)
        directory.changeID(of: work, to: "default")
        #expect(directory.account(.default)?.name == "Default")
    }

    @Test func markFollowsTheAccount() throws {
        directory.makeDefault(work)
        #expect(directory.account(work).map(directory.isDefaultForLinks) == true)
        directory.changeID(of: work, to: "office")
        let office = try #require(AccountID("office"))
        let next = reloaded()
        #expect(next.account(office).map(next.isDefaultForLinks) == true)
        directory.makeDefault(home)
        #expect(directory.account(home).map(directory.isDefaultForLinks) == true)
        #expect(directory.account(office).map(directory.isDefaultForLinks) == false)
        #expect(directory.remove(home))
        #expect(directory.settings.value.defaultAccounts.isEmpty)
    }

    @Test func noAccountIsMarkedWhileAnotherHasTheIDDefault() throws {
        try AccountsFile(folder: temporary.url).write([account("home"), account("default")])
        let directory = reloaded(), waiting = try #require(directory.account(home))
        #expect(directory.accountBlockingDefault(waiting)?.id == .default)
        directory.makeDefault(home)
        #expect(directory.settings.value.defaultAccounts.isEmpty)
        // The account stays the default one when it gets another ID, until the user marks another.
        directory.changeID(of: .default, to: "work")
        #expect(directory.account(work).map(directory.isDefaultForLinks) == true)
        directory.makeDefault(home)
        #expect(directory.isDefaultForLinks(waiting))
    }

    @Test func colorIsSavedPrivately() throws {
        directory.setColor(.pink, of: work)
        #expect(reloaded().color(of: work) == .pink)
        let file = try String(contentsOf: temporary.url.appendingPathComponent("accounts.json"), encoding: .utf8)
        #expect(!file.contains("pink"))
    }

    @Test func changesThatCannotBeSavedAreNotShownAsDone() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: temporary.url.path)
        directory.setRule(.ask, for: .chats, app: "claude")
        #expect(directory.problem == .notSaved)
        #expect(directory.settings.value.rules["claude", .chats] == .account(work))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporary.url.path)
        directory.setRule(.ask, for: .chats, app: "claude")
        #expect(directory.problem == nil)
    }
}

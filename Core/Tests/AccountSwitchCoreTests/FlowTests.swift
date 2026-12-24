import Foundation
import Testing
@testable import AccountSwitchCore

@MainActor
final class FakeRuntime: AccountRuntime {
    var onChange: (() -> Void)?
    var onBrowserForward: ((Int32) -> Void)?
    var running: [ObservedProcess] = []
    var frontProcess: Int32?
    var isOtherAppInFront = false
    var permissionNow = ControlPermission.granted
    var permissionAfterAsking = ControlPermission.granted
    var openFailure: DeliveryFailure?
    var sendFailure: DeliveryFailure?
    var ready: DeliveryFailure?
    /// Runs while we wait for the account to be ready.
    var whileWaiting: (() -> Void)?
    var opened: [(path: String, settings: LaunchSettings)] = []
    var sent: [(link: String, pid: Int32)] = []
    var forward: [Int32] = []
    var stopped: [Int32] = []
    var asked = 0
    private var nextPID: Int32 = 500

    func start(_ id: String, app: String = "/Apps/Claude.app", settings: LaunchSettings? = nil) {
        nextPID += 1
        let settings = settings ?? LaunchSettings(account: account(id), app: .claude, catalog: catalog)
        running.append(ObservedProcess(app: "claude", pid: nextPID, appPath: app, details: details(
            pid: nextPID, started: Int64(nextPID), app: app, arguments: settings.arguments,
            environment: settings.environment.merging(["HOME": "/Users/you"]) { a, _ in a })))
    }

    /// Starts an app as the Dock does.
    @discardableResult
    func startWithoutFolder(_ app: String, startedAt: Int64? = nil) -> ProcessIdentity {
        nextPID += 1
        let details = details(pid: nextPID, started: startedAt ?? Int64(nextPID), app: app)
        running.append(ObservedProcess(app: "claude", pid: nextPID, appPath: app, details: details))
        return details.identity
    }

    func processes() -> [ObservedProcess] { running }

    func open(_ appPath: String, app: SupportedApp, settings: LaunchSettings) async throws(DeliveryFailure) {
        opened.append((appPath, settings))
        await Task.yield()
        if let openFailure { throw openFailure }
        start("", app: appPath, settings: settings)
    }

    func waitUntilReady(_ process: ProcessIdentity) async throws(DeliveryFailure) {
        for _ in 0..<5 { await Task.yield() }
        whileWaiting?()
        if let ready { throw ready }
    }

    /// The number of links that were sent before each wait for another one.
    var settled: [Int] = []
    var whileSettling: (() -> Void)?

    func waitUntilSettled(_ process: ProcessIdentity) async {
        settled.append(sent.count)
        for _ in 0..<5 { await Task.yield() }
        whileSettling?()
    }

    func permission(for process: ProcessIdentity, ask: Bool) async -> ControlPermission {
        if ask { asked += 1 }
        return ask ? permissionAfterAsking : permissionNow
    }

    func send(_ link: RawLink, to process: ProcessIdentity) throws(DeliveryFailure) {
        if let sendFailure { throw sendFailure }
        sent.append((link.text, process.pid))
    }

    func bringForward(_ process: ProcessIdentity) { forward.append(process.pid) }
    func quit(_ process: ProcessIdentity) { stopped.append(process.pid) }

    /// Processes that ignore a request to quit.
    var stubborn: Set<Int32> = []

    func stop(_ process: ProcessIdentity) async -> Bool {
        stopped.append(process.pid)
        for _ in 0..<3 { await Task.yield() }
        guard !stubborn.contains(process.pid) else { return false }
        running.removeAll { $0.pid == process.pid }
        return true
    }
}

@MainActor
final class FakePresenter: LinkPresenter {
    var chooser: ChooserModel?
    var choosers = 0
    var messages: [LinkMessage] = []

    func show(chooser: ChooserModel?) {
        self.chooser = chooser
        if chooser != nil { choosers += 1 }
    }
    func show(message: LinkMessage) { messages.append(message) }
    func removeMessage(_ id: LinkMessage.ID) { messages.removeAll { $0.id == id } }
}

extension LinkCoordinator {
    /// For tests that don't need the opener themselves.
    convenience init(
        directory: AccountDirectory, runtime: any AccountRuntime, sessions: any SessionFinding = SessionFolders(),
        log: @escaping (String) -> Void
    ) {
        let opener = AccountOpener(directory: directory, runtime: runtime)
        self.init(
            directory: directory, runtime: runtime, opener: opener,
            corrector: StartCorrector(directory: directory, opener: opener), sessions: sessions, log: log)
    }
}

@MainActor
func settle(_ rounds: Int = 200) async {
    for _ in 0..<rounds { await Task.yield() }
}

@MainActor
struct FlowTests {
    let temporary: TemporaryFolder
    let runtime = FakeRuntime()
    let presenter = FakePresenter()
    let directory: AccountDirectory
    let coordinator: LinkCoordinator
    let log = Log()

    final class Log { var lines: [String] = [] }

    init() throws {
        temporary = try TemporaryFolder()
        var settings = PrivateSettings()
        settings.appPaths = ["home": "/Apps/Claude Home.app", "work": "/Apps/Claude Work.app"]
        try SettingsFile(folder: temporary.url).write(settings)
        try AccountsFile(folder: temporary.url).write([account("home"), account("work")])
        directory = AccountDirectory(catalog: catalog, runtime: runtime, folder: temporary.url)
        let log = log
        coordinator = LinkCoordinator(directory: directory, runtime: runtime) { log.lines.append($0) }
        coordinator.presenter = presenter
    }

    func receive(_ text: String) { coordinator.receive(RawLink("ai-account-switch://open/" + text)) }

    func settle() async {
        for _ in 0..<200 where coordinator.unfinished > 0 { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
    }

    @Test func openAccountGetsTheExactLink() async {
        runtime.start("home")
        runtime.start("work")
        let real = "claude://claude.ai/chat/a%20b//ação?x=1#\(fakeCode)"
        receive("work/" + real)
        await settle()
        #expect(runtime.sent.map(\.link) == [real])
        #expect(runtime.sent.map(\.pid) == [502])
        #expect(runtime.forward == [502])
        #expect(runtime.opened.isEmpty)
        #expect(presenter.choosers == 0)
        #expect(coordinator.lastResult == "chat, sent to Work")
    }

    @Test func closedAccountIsOpenedOnceForSeveralLinks() async {
        receive("work/claude://claude.ai/chat/1")
        receive("work/claude://claude.ai/chat/2")
        await settle()
        #expect(runtime.opened.map(\.path) == ["/Apps/Claude Work.app"])
        #expect(runtime.opened.first?.settings == LaunchSettings(
            account: account("work"), app: .claude, catalog: catalog))
        #expect(runtime.sent.map(\.link) == ["claude://claude.ai/chat/1", "claude://claude.ai/chat/2"])
        #expect(presenter.messages.first?.title == "Opening Work…")
        #expect(coordinator.unfinished == 0)
    }

    @Test func withoutARealLinkTheAccountComesForward() async {
        receive("work")
        await settle()
        #expect(runtime.opened.count == 1)
        receive("work")
        await settle()
        #expect(runtime.opened.count == 1)
        #expect(runtime.forward == [501])
        #expect(runtime.sent.isEmpty)
        #expect(presenter.messages.isEmpty)
    }

    @Test func signInLinkWaitsForAnAnswer() async throws {
        runtime.start("work")
        receive("work/claude://claude.ai/magic-link#\(fakeCode)")
        await Task.yield()
        #expect(runtime.sent.isEmpty)
        let chooser = try #require(presenter.chooser)
        #expect(chooser.title == "Finish signing in")
        #expect(chooser.highlighted == AccountID("work"))
        #expect(chooser.rows.map(\.id.text) == ["work", "home"])
        chooser.answer(.account(AccountID("home")!))
        chooser.answer(.account(AccountID("work")!))
        await settle()
        #expect(presenter.chooser == nil)
        #expect(runtime.sent.map(\.link) == ["claude://claude.ai/magic-link#\(fakeCode)"])
        #expect(runtime.opened.map(\.path) == ["/Apps/Claude Home.app"])
    }

    @Test func cancelDropsTheLink() async throws {
        runtime.start("work")
        receive("work/claude://claude.ai/magic-link")
        try #require(presenter.chooser).answer(.cancel)
        await settle()
        #expect(runtime.sent.isEmpty && runtime.opened.isEmpty)
        #expect(coordinator.unfinished == 0)
        #expect(coordinator.lastResult == "account sign-in, cancelled")
    }

    @Test func oneChooserAtATimeAndNoCopies() async throws {
        runtime.start("work")
        receive("work/claude://claude.ai/magic-link#1")
        receive("work/claude://claude.ai/magic-link#1")
        receive("nobody/claude://claude.ai/chat/2")
        #expect(presenter.choosers == 1)
        #expect(coordinator.unfinished == 2)
        let first = try #require(presenter.chooser)
        #expect(first.waiting == 1)
        first.answer(.cancel)
        let second = try #require(presenter.chooser)
        #expect(second.title == "Open a chat" && second.waiting == 0 && second.highlighted == nil)
        #expect(second.notice != nil)
        second.answer(.account(AccountID("work")!))
        await settle()
        #expect(runtime.sent.map(\.link) == ["claude://claude.ai/chat/2"])
        // The first link is finished, so the same link counts as new.
        receive("work/claude://claude.ai/magic-link#1")
        #expect(presenter.chooser != nil)
    }

    @Test func otherLinksAreRefused() async {
        runtime.start("work")
        receive("work/https://example.com/\(fakeCode)")
        #expect(presenter.messages.last?.title == "This link was refused")
        #expect(coordinator.lastResult == "https://example.com, refused")
        coordinator.receive(RawLink("ai-account-switch://\(fakeCode)"))
        #expect(coordinator.lastResult == "link, refused")
        #expect(coordinator.unfinished == 0 && runtime.sent.isEmpty)
    }

    @Test(arguments: [DeliveryFailure.appMissing, .didNotOpen])
    func failedOpeningNeverTriesAnotherAccount(_ failure: DeliveryFailure) async {
        runtime.start("home")
        runtime.openFailure = failure
        receive("work/claude://claude.ai/chat/1")
        await settle()
        #expect(runtime.sent.isEmpty)
        #expect(presenter.messages.last?.title == "Work didn't get the link")
        #expect(presenter.messages.last?.lifetime == .untilClosed)
        #expect(coordinator.lastResult == "chat, not delivered to Work")
        // A later link starts again.
        runtime.openFailure = nil
        receive("work/claude://claude.ai/chat/1")
        await settle()
        #expect(runtime.sent.count == 1)
    }

    @Test func accountThatIsNeverReadyDoesNotGetTheLink() async {
        runtime.ready = .notReady
        receive("work/claude://claude.ai/chat/1")
        await settle()
        #expect(runtime.sent.isEmpty && coordinator.unfinished == 0)
    }

    @Test func onlyFurtherLinksWaitUntilTheAccountHasSettled() async {
        receive("work/claude://claude.ai/chat/1")
        receive("work/claude://claude.ai/chat/2")
        await settle()
        #expect(runtime.opened.count == 1)
        #expect(runtime.sent.map(\.link) == ["claude://claude.ai/chat/1", "claude://claude.ai/chat/2"])
        #expect(runtime.settled == [1])
        // Another account gets its first link at once.
        receive("home/claude://claude.ai/chat/3")
        await settle()
        #expect(runtime.sent.count == 3 && runtime.settled == [1])
    }

    @Test func accountThatStopsBeforeAFurtherLinkDoesNotGetIt() async {
        let runtime = runtime
        runtime.whileSettling = { runtime.running = [] }
        receive("work/claude://claude.ai/chat/1")
        receive("work/claude://claude.ai/chat/2")
        await settle()
        #expect(runtime.sent.map(\.link) == ["claude://claude.ai/chat/1"])
        #expect(coordinator.lastResult == "chat, not delivered to Work")
    }

    @Test func reusedProcessIDDoesNotGetTheLink() async {
        let runtime = runtime
        runtime.whileWaiting = {
            runtime.running[0].details?.identity = ProcessIdentity(pid: 501, started: 999)
        }
        receive("work/claude://claude.ai/chat/1")
        await settle()
        #expect(runtime.sent.isEmpty)
        #expect(coordinator.lastResult == "chat, not delivered to Work")
    }

    @Test func permissionIsExplainedAndThenAsked() async {
        runtime.start("work")
        runtime.permissionNow = .notAsked
        receive("work/claude://claude.ai/chat/1")
        await settle()
        #expect(runtime.asked == 1 && runtime.sent.count == 1)
        #expect(presenter.messages.first?.title == "macOS asks for permission")

        runtime.permissionAfterAsking = .denied
        receive("work/claude://claude.ai/chat/2")
        await settle()
        #expect(runtime.sent.count == 1)
        #expect(presenter.messages.last?.detail?.contains("System Settings") == true)
    }

    @Test func noCodeInLogMessagesResultsOrFiles() async throws {
        runtime.start("work")
        runtime.sendFailure = .notSent(-600)
        for link in [
            "work/claude://claude.ai/chat/\(fakeCode)", "work/claude://claude.ai/magic-link#\(fakeCode)",
            "work/claude://claude.ai/\(fakeCode)", "\(fakeCode)/claude://claude.ai/chat/\(fakeCode)",
            "\(fakeCode)", "work/https://example.com/\(fakeCode)", "work/\(fakeCode)", "work/claude:\(fakeCode)",
        ] {
            receive(link)
            if let chooser = presenter.chooser {
                #expect(!(chooser.title + (chooser.notice ?? "")).contains(fakeCode))
                chooser.answer(.account(AccountID("work")!))
            }
            await settle()
            #expect(coordinator.lastResult?.contains(fakeCode) == false)
        }
        #expect(!log.lines.isEmpty)
        #expect(!log.lines.joined().contains(fakeCode))
        #expect(!"\(presenter.messages)".contains(fakeCode))
        for name in try FileManager.default.contentsOfDirectory(atPath: temporary.url.path) {
            let text = try String(contentsOf: temporary.url.appendingPathComponent(name), encoding: .utf8)
            #expect(!text.contains(fakeCode))
        }
    }

    @Test func panelClickIsNotALink() async {
        coordinator.show(AccountID("work")!)
        for _ in 0..<50 { await Task.yield() }
        #expect(runtime.opened.count == 1)
        coordinator.show(AccountID("work")!)
        for _ in 0..<50 { await Task.yield() }
        #expect(runtime.forward == [501])
        #expect(coordinator.lastResult == nil)
        coordinator.quit(AccountID("work")!)
        coordinator.quit(AccountID("home")!)
        #expect(runtime.stopped == [501])
    }
}

@MainActor
struct DirectoryTests {
    let temporary: TemporaryFolder
    let runtime = FakeRuntime()

    init() throws { temporary = try TemporaryFolder() }

    func directory() -> AccountDirectory {
        AccountDirectory(catalog: catalog, runtime: runtime, folder: temporary.url)
    }

    @Test func remembersAccountsAndTheirApps() throws {
        runtime.start("work", app: "/Apps/Claude Work.app")
        runtime.frontProcess = 501
        let first = directory()
        #expect(first.accounts.isEmpty)
        first.refresh()
        let work = AccountID("work")!
        #expect(first.openAccounts[work]?.pid == 501)
        #expect(first.front == work)

        runtime.running = []
        runtime.frontProcess = nil
        first.refresh()
        #expect(first.openAccounts.isEmpty && first.front == nil && first.accounts.count == 1)

        let second = directory()
        #expect(second.accounts.map(\.id) == [work])
        #expect(second.appPath(of: work) == "/Apps/Claude Work.app")
    }

    @Test func unknownProcessesAndCopiesWithoutFolderAreNotAccounts() {
        runtime.running = [
            ObservedProcess(app: "claude", pid: 1, appPath: "/Applications/Claude.app", details: nil),
            ObservedProcess(app: "claude", pid: 2, appPath: "/Apps/C.app", details: details(pid: 2, app: "/Apps/C.app")),
            ObservedProcess(app: "claude", pid: 3, appPath: "/Applications/Claude.app",
                            details: details(pid: 3, arguments: ["--type=gpu-process"])),
        ]
        let directory = directory()
        directory.refresh()
        #expect(directory.accounts.isEmpty && directory.openAccounts.isEmpty)
        #expect(directory.copiesWithoutFolder.map(\.pid) == [2])
        #expect(!FileManager.default.fileExists(atPath: temporary.url.appendingPathComponent("accounts.json").path))
    }

    @Test func fileThatCannotBeReadIsKept() throws {
        let url = temporary.url.appendingPathComponent("accounts.json")
        try Data(#"{"version": 9}"#.utf8).write(to: url)
        runtime.start("work")
        let directory = directory()
        directory.refresh()
        #expect(directory.problem == .unreadable)
        #expect(directory.openAccounts.count == 1)
        #expect(try String(contentsOf: url, encoding: .utf8) == #"{"version": 9}"#)
    }
}

@MainActor
struct ChooserTests {
    final class Answers { var list: [ChooserModel.Answer] = [] }
    let answers = Answers()
    let start = ContinuousClock.now
    var later: ContinuousClock.Instant { start + ChooserModel.quietTime }

    func model(preselected: String? = nil, open: Set<String> = ["c"]) -> ChooserModel {
        let accounts = [account("a"), account("b"), account("c")]
        let answers = answers
        let model = ChooserModel(
            question: Question(
                kind: SupportedApp.claude.unknownKind, accounts: accounts.map(\.id),
                preselection: preselected.map { Preselection(account: AccountID($0)!, reason: .namedByLink) }),
            accounts: accounts, open: Set(open.compactMap { AccountID($0) })
        ) { answers.list.append($0) }
        model.shown(at: start)
        return model
    }

    @Test func openAccountsComeFirst() {
        #expect(model().rows.map(\.id.text) == ["c", "a", "b"])
        #expect(model().rows.map(\.isOpen) == [true, false, false])
    }

    @Test(arguments: [ChooserModel.Key.accept, .cancel, .number(1), .down])
    func keysAreIgnoredAtFirst(_ key: ChooserModel.Key) {
        let model = model(preselected: "c")
        model.press(key, at: start + .milliseconds(100))
        #expect(answers.list.isEmpty)
        #expect(model.highlighted == AccountID("c"))
    }

    @Test func clicksAlwaysCount() {
        model().answer(.account(AccountID("a")!))
        #expect(answers.list == [.account(AccountID("a")!)])
    }

    @Test func arrowsMoveAndReturnAccepts() {
        let model = model(preselected: "c")
        for _ in 0..<5 { model.press(.down, at: later) }
        #expect(model.highlighted == AccountID("b"))
        model.press(.up, at: later)
        model.press(.accept, at: later)
        model.press(.accept, at: later)
        #expect(answers.list == [.account(AccountID("a")!)])
    }

    @Test func returnNeedsAHighlight() {
        let model = model()
        model.press(.accept, at: later)
        #expect(answers.list.isEmpty)
        model.press(.down, at: later)
        model.press(.accept, at: later)
        #expect(answers.list == [.account(AccountID("c")!)])
    }

    @Test func numbersFollowTheRows() {
        let model = model()
        model.press(.number(0), at: later)
        model.press(.number(4), at: later)
        #expect(answers.list.isEmpty)
        model.press(.number(3), at: later)
        #expect(answers.list == [.account(AccountID("b")!)])
    }

    @Test func escapeCancels() {
        model().press(.cancel, at: later)
        #expect(answers.list == [.cancel])
    }
}

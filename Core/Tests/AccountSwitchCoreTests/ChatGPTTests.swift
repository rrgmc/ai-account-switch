import Foundation
import Testing
@testable import AccountSwitchCore

private let both = AppCatalog(home: "/Users/you")
private let support = "/Users/you/Library/Application Support"
private let original = "/Applications/ChatGPT.app"
private let copy = "/Users/you/Applications/AI Account Switch/ChatGPT Work.app"
private let threadID = "019b4f0a-1c2d-7e3f-8a4b-5c6d7e8f9a0b"

private func chatGPT(_ id: String, folder: String = "Work") -> Account {
    Account(
        id: AccountID(id)!, name: "Work", app: "chatgpt", appFolder: "\(support)/Codex-\(folder)",
        codeFolder: "/Users/you/.codex-\(folder.lowercased())")
}

struct ChatGPTProcessTests {
    func role(
        _ environment: [String: String]?, _ arguments: [String] = [], appPath: String = copy
    ) -> ProcessRole {
        let environment = environment.map { $0.merging(["HOME": "/Users/you"]) { value, _ in value } }
        return ProcessRole(
            of: details(
                app: appPath, executable: "Contents/MacOS/ChatGPT", arguments: arguments, environment: environment),
            app: .chatGPT, appPath: appPath, catalog: both)
    }

    let variables = ["CODEX_ELECTRON_USER_DATA_PATH": "\(support)/Codex-Work", "CODEX_HOME": "/Users/you/.codex-work"]
    let work = FoundAccount(
        app: "chatgpt", appFolder: "\(support)/Codex-Work", codeFolder: .set("/Users/you/.codex-work"),
        appPath: copy, isDefault: false)

    @Test func originalWithoutSettingsIsTheDefaultAccount() {
        #expect(role([:], appPath: original) == .account(FoundAccount(
            app: "chatgpt", appFolder: "\(support)/Codex", codeFolder: .notSet("/Users/you/.codex"),
            appPath: original, isDefault: true)))
    }

    /// Another tool may pass only the variable.
    @Test(arguments: [[], ["--user-data-dir=\(support)/Codex-Work"], ["--user-data-dir=\(support)/codex-work/"]])
    func readsTheAccountFromTheEnvironment(_ arguments: [String]) {
        #expect(role(variables, arguments) == .account(work))
    }

    @Test func foldersThatDifferAreUnknown() {
        #expect(role(variables, ["--user-data-dir=\(support)/Codex-Client"]) == .unknown)
        #expect(role(variables, ["--user-data-dir="]) == .unknown)
        #expect(role(variables, ["--user-data-dir=relative"]) == .unknown)
        // The browser engine would use another folder than the app.
        #expect(role([:], ["--user-data-dir=\(support)/Codex-Work"], appPath: original) == .unknown)
        #expect(role([:], ["--user-data-dir=\(support)/Codex-Work"]) == .unknown)
    }

    @Test func environmentThatCannotBeReadIsNeverTheDefaultAccount() {
        #expect(role(nil, appPath: original) == .unknown)
        #expect(role(nil, ["--user-data-dir=\(support)/Codex-Work"]) == .unknown)
        #expect(role(["CODEX_ELECTRON_USER_DATA_PATH": "relative"]) == .unknown)
    }

    @Test func startFromTheDockIsRecognized() {
        #expect(role([:]) == .copyWithoutFolder(appPath: copy))
    }

    @Test func opensWithBothSettingsAndReadsThemBack() {
        let settings = LaunchSettings(account: chatGPT("work"), app: .chatGPT, catalog: both)
        #expect(settings.arguments == ["--user-data-dir=\(support)/Codex-Work"])
        #expect(settings.environment == variables)
        #expect(role(settings.environment, settings.arguments) == .account(work))
    }

    @Test func defaultFoldersAreLeftOut() {
        var account = chatGPT("work")
        account.appFolder = "\(support)/Codex"
        account.codeFolder = "/Users/you/.codex"
        let settings = LaunchSettings(account: account, app: .chatGPT, catalog: both)
        #expect(settings.arguments.isEmpty && settings.environment.isEmpty)
    }

    @Test func ourOwnVariablesAreRemoved() {
        let names = LaunchSettings.variablesToRemove(
            from: ["CODEX_HOME": "/x", "CODEX_ELECTRON_USER_DATA_PATH": "/y", "CLAUDE_CONFIG_DIR": "/z", "PATH": "/bin"],
            catalog: both)
        #expect(names.sorted() == ["CLAUDE_CONFIG_DIR", "CODEX_ELECTRON_USER_DATA_PATH", "CODEX_HOME"])
    }
}

struct ChatGPTLinkTests {
    @Test(arguments: [
        ("codex://connector/oauth_callback?code=1&state=2", "connector sign-in", LinkGroup.signIn),
        ("codex://new", "new chat", .chats), ("codex://new?prompt=hello", "new chat", .chats),
        ("codex://threads/new?prompt=hello", "new chat", .chats),
        ("codex://threads/\(threadID)", "chat", .sessions), ("codex://threads/wake/\(threadID)", "chat", .sessions),
        ("codex://chatgpt/share/1", "shared chat", .chats), ("codex://shared-thread/1", "shared chat", .chats),
    ])
    func recognizes(_ link: String, _ name: String, _ group: LinkGroup) {
        let kind = SupportedApp.chatGPT.kind(of: RawLink(link))
        #expect(kind.name == name && kind.group == group)
    }

    /// Among these are links that install something, pair a device or join a team.
    @Test(arguments: [
        "codex://connector", "codex://connector/other", "codex://settings/connections/remoteControl/add?pairingCode=1",
        "codex://plugins/install/x?marketplace=y", "codex://pets/install?name=x", "codex://codex-app/apply-config",
        "codex://teams/1/join", "codex://threads/../connector/oauth_callback", "codex://threadsx/1", "codex://",
        "codex-dev://new", "claude://claude.ai/new",
    ])
    func anythingElseIsUnknown(_ link: String) {
        #expect(SupportedApp.chatGPT.kind(of: RawLink(link)).group == .unknown)
    }

    @Test func eachAppHasItsOwnGroups() {
        #expect(SupportedApp.claude.changeableGroups == [.chats, .sessions, .cowork])
        #expect(SupportedApp.chatGPT.changeableGroups == [.chats, .sessions])
        for app in both.apps {
            for group in app.changeableGroups { #expect(app.groupNames[group] != nil) }
        }
    }

    @Test func linkGoesOnlyToAnAccountOfItsApp() {
        let work = account("work"), other = chatGPT("work-chatgpt"), third = chatGPT("client-chatgpt", folder: "Client")
        func decide(_ link: String, _ accounts: [Account]) -> Decision {
            .decide(RawLink(link), in: DecisionContext(catalog: both, accounts: accounts, open: [work.id]))
        }
        #expect(decide("codex://new", [work, other]) == .openThenSend(other.id))
        #expect(decide("claude://claude.ai/new", [work, other]) == .send(work.id))
        #expect(decide("codex://new", [work]) == .refuse(.noAccounts))
        guard case .ask(let question) = decide("codex://new", [work, other, third]) else {
            Issue.record("It must ask")
            return
        }
        #expect(question.accounts == [other.id, third.id] && question.canRemember)
        guard case .ask(let signIn) = decide("codex://connector/oauth_callback?code=1", [work, other, third]) else {
            Issue.record("It must ask")
            return
        }
        #expect(!signIn.canRemember)
    }
}

struct ChatGPTSessionTests {
    let temporary: TemporaryFolder
    let day = "sessions/2026/12/24"

    init() throws { temporary = try TemporaryFolder() }

    func account(_ id: String) -> Account {
        var account = chatGPT(id)
        account.codeFolder = temporary.url.appendingPathComponent(id).path
        return account
    }

    func store(_ name: String, in folder: String, of id: String = "work") throws {
        let folder = temporary.url.appendingPathComponent("\(id)/\(folder)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent(name))
    }

    func find(_ link: String = "codex://threads/\(threadID)") async throws -> [String] {
        let session = try #require(SupportedApp.chatGPT.session(in: RawLink(link)))
        let found = await SessionFolders().accounts(with: session, among: [account("home"), account("work")])
        return found.map(\.text).sorted()
    }

    @Test(arguments: [
        ("sessions/2026/12/24", "rollout-2026-12-24T10-00-00-\(threadID).jsonl"),
        ("sessions/2026/12/24", "rollout-2026-12-24T10-00-00-\(threadID).jsonl.zst"),
        ("archived_sessions", "rollout-2026-12-24T10-00-00-\(threadID).jsonl"),
    ])
    func findsTheAccountOfAClosedChat(_ folder: String, _ name: String) async throws {
        try store(name, in: folder)
        try store("rollout-2026-12-24T10-00-00-\(UUID().uuidString.lowercased()).jsonl", in: day, of: "home")
        #expect(try await find() == ["work"])
        #expect(try await find("codex://threads/\(threadID.uppercased())?hostId=local") == ["work"])
        #expect(try await find("codex://threads/wake/\(threadID)") == ["work"])
    }

    @Test(arguments: [
        "\(threadID).jsonl", "rollout-x-\(threadID).json", "rollout-x-\(threadID).jsonl.tmp", "rollout-x\(threadID).jsonl",
        "other-x-\(threadID).jsonl",
    ])
    func otherFilesDoNotCount(_ name: String) async throws {
        try store(name, in: day)
        #expect(try await find() == [])
    }

    @Test func deepFoldersDoNotCount() async throws {
        try store("rollout-x-\(threadID).jsonl", in: day + "/more")
        #expect(try await find() == [])
    }

    /// Two accounts could share one folder through a link, so a match proves nothing.
    @Test func linkedFolderMakesUsAsk() async throws {
        try store("rollout-x-\(threadID).jsonl", in: day)
        try FileManager.default.createDirectory(
            at: temporary.url.appendingPathComponent("home"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: temporary.url.appendingPathComponent("home/sessions"),
            withDestinationURL: temporary.url.appendingPathComponent("work/sessions"))
        #expect(try await find() == [])
    }

    @Test(arguments: [
        "codex://threads", "codex://threads/", "codex://threads/1", "codex://threads/new", "codex://threads/\(threadID)/x",
        "codex://threads/{\(threadID)}", "codex://new", "codex://shared-thread/\(threadID)",
    ])
    func linksThatNameNoChat(_ link: String) {
        #expect(SupportedApp.chatGPT.session(in: RawLink(link)) == nil)
    }
}

@MainActor
struct TwoAppsTests {
    let temporary: TemporaryFolder
    let runtime = FakeRuntime()
    let directory: AccountDirectory

    init() throws {
        temporary = try TemporaryFolder()
        directory = AccountDirectory(catalog: both, runtime: runtime, folder: temporary.url)
    }

    func start(_ app: String, pid: Int32, _ appPath: String, _ settings: LaunchSettings = LaunchSettings.none) {
        let name = (both.app(id: app)!.originalPaths[0] as NSString).lastPathComponent.replacing(".app", with: "")
        runtime.running.append(ObservedProcess(app: app, pid: pid, appPath: appPath, details: details(
            pid: pid, app: appPath, executable: "Contents/MacOS/\(name)", arguments: settings.arguments,
            environment: settings.environment.merging(["HOME": "/Users/you"]) { value, _ in value })))
    }

    @Test func accountsOfBothAppsGetReadableIDs() {
        start("claude", pid: 1, "/Applications/Claude.app")
        start("chatgpt", pid: 2, original)
        start("chatgpt", pid: 3, "/Apps/x.app", LaunchSettings(account: chatGPT("x"), app: .chatGPT, catalog: both))
        directory.refresh()
        #expect(directory.accounts.map(\.id.text) == ["default", "default-chatgpt", "work"])
        #expect(directory.accounts.map(\.name) == ["Default", "Default", "Work"])
        #expect(directory.accounts[2].codeFolder == "/Users/you/.codex-work")
        #expect(directory.usedApps == [.claude, .chatGPT])
        #expect(directory.openAccounts.count == 3)
    }

    /// `open/default` goes to Claude's default account, so an account of ChatGPT with this ID would lose its links.
    @Test func chatGPTAccountNeverGetsTheIDDefault() throws {
        start("claude", pid: 1, "/Applications/Claude.app")
        directory.refresh()
        directory.changeID(of: .default, to: "personal")
        start("chatgpt", pid: 2, original)
        directory.refresh()
        #expect(directory.accounts.map(\.id.text) == ["personal", "default-chatgpt"])
        let second = directory.accounts[1]
        #expect(directory.isDefaultForLinks(second))
        #expect(directory.problem(withID: "default", for: second.id) == .reserved)
        #expect(directory.problem(withID: "default", for: directory.accounts[0].id) == nil)
        let draft = AccountDraft(app: .chatGPT, directory: directory)
        draft[.name] = "Default"
        #expect(draft.id == "default-2")
        #expect(draft.isValid)
    }

    @Test func defaultLinkFollowsTheAppOfTheRealLink() throws {
        start("claude", pid: 1, "/Applications/Claude.app")
        start("chatgpt", pid: 2, original)
        directory.refresh()
        func decide(_ link: String) throws -> Decision {
            .decide(try #require(AccountLink(RawLink("ai-account-switch://open/" + link))), in: DecisionContext(
                catalog: both, accounts: directory.accounts, open: Set(directory.openAccounts.keys)))
        }
        let claude = AccountID.default, chatGPT = try #require(AccountID("default-chatgpt"))
        #expect(try decide("default/codex://new") == .send(chatGPT))
        #expect(try decide("default/claude://claude.ai/new") == .send(claude))
        #expect(try decide("default") == .show(claude))
        #expect(try decide("default-chatgpt") == .show(chatGPT))
        #expect(try decide("default-chatgpt/codex://new") == .send(chatGPT))
    }

    @Test func eachAppKeepsItsOwnGuesses() {
        start("claude", pid: 1, "/Applications/Claude.app")
        start("chatgpt", pid: 2, original)
        for pid: Int32 in [1, 2] {
            runtime.frontProcess = pid
            directory.refresh()
            directory.browserCameForward(after: pid)
        }
        #expect(directory.accountBeforeBrowser(app: "claude")?.text == "default")
        #expect(directory.accountBeforeBrowser(app: "chatgpt")?.text == "default-chatgpt")
        #expect(directory.lastUsed.mapValues(\.text) == ["claude": "default", "chatgpt": "default-chatgpt"])
    }

    @Test func unknownProcessConcernsOnlyItsApp() {
        runtime.running.append(ObservedProcess(app: "chatgpt", pid: 5, appPath: original, details: nil))
        directory.refresh()
        #expect(directory.appsWithUnknownAccount == ["chatgpt"])
        #expect(directory.accounts.isEmpty)
    }

    @Test func newAccountGetsTheNameOfItsAppInItsFolders() {
        start("claude", pid: 1, "/Apps/y.app", LaunchSettings(
            account: Account(
                id: AccountID("work")!, name: "Work", app: "claude", appFolder: "\(support)/Claude-Work",
                codeFolder: "/Users/you/.claude-work"),
            app: .claude, catalog: both))
        directory.refresh()
        let draft = AccountDraft(app: .chatGPT, directory: directory)
        draft[.name] = "Work"
        #expect(draft.id == "work-chatgpt" && draft.isValid)
        #expect(draft.appFolder == "~/Library/Application Support/Codex-Work" && draft.codeFolder == "~/.codex-work")
    }

    @Test func permissionIsAskedForEachApp() async {
        start("claude", pid: 1, "/Applications/Claude.app")
        let claude = ControlAccess(app: .claude, directory: directory, runtime: runtime)
        let chatGPT = ControlAccess(app: .chatGPT, directory: directory, runtime: runtime)
        await claude.check()
        await chatGPT.check()
        #expect(claude.status == .granted && chatGPT.status == .noOpenAccount)
    }

    @Test func chooserNamesTheAppsOnlyWhenTheyDiffer() {
        let accounts = [account("work"), chatGPT("work-chatgpt")]
        func model(_ accounts: [Account], _ kind: LinkKind?) -> ChooserModel {
            ChooserModel(
                question: Question(kind: kind, accounts: accounts.map(\.id), canRemember: kind != nil), accounts: accounts,
                open: [], catalog: both) { _ in }
        }
        let mixed = model(accounts, nil)
        #expect(mixed.rows.map(mixed.appName) == ["Claude", "ChatGPT"])
        let chat = model([accounts[1]], SupportedApp.chatGPT.kind(of: RawLink("codex://threads/\(threadID)")))
        #expect(chat.rows.map(chat.appName) == [nil])
        #expect(chat.rememberLabel == "Remember for existing chats")
    }

    @Test func receiversOfTwoAppsDoNotShareTheirState() async throws {
        let claude = FakeDefaultApps(), system = FakeDefaultApps(scheme: "codex")
        let tool = LinkApp(bundleID: "com.example.tool", path: "/Apps/Tool.app")
        system.installed = [tool]
        system.current = tool
        let settings = SettingsStore(file: SettingsFile(folder: temporary.url))
        let first = LinkReceiver(app: .claude, catalog: both, system: claude, settings: settings)
        let second = LinkReceiver(app: .chatGPT, catalog: both, system: system, settings: settings)
        await second.turnOn()
        #expect(second.status == .receiving && second.isHolding && !first.isOn && !first.isHolding)
        #expect(claude.changes.isEmpty)
        await second.stop()
        #expect(system.current == tool && second.isOn && !second.isHolding)
    }
}

extension LaunchSettings {
    /// What the Dock passes.
    fileprivate static let none = LaunchSettings(
        account: Account(
            id: AccountID("default")!, name: "", app: "claude", appFolder: both.defaultAppFolder(of: .claude),
            codeFolder: both.defaultCodeFolder(of: .claude)),
        app: .claude, catalog: both)
}

import Foundation
import Testing
@testable import AccountSwitchCore

struct LinkFolderTests {
    static let claude = [
        ("claude://code/new?folder=/Users/you/app", "/Users/you/app"),
        ("claude://code/new/?folder=/x", "/x"),
        ("claude://code/new?folder=%2FUsers%2Fyou%2Fmy%20app", "/Users/you/my app"),
        ("claude://code/new?folder=/a+b%2Bc", "/a b+c"),
        ("claude://code/new?q=hello&folder=/x&source=y#z", "/x"),
        ("claude://code/new?folder=/%C3%A7/it's%20%24(x)", "/ç/it's $(x)"),
    ]
    static let chatGPT = [
        ("codex://threads/new?path=/x", "/x"), ("codex://new?path=%2Fa%20b&prompt=hi", "/a b"),
        ("codex://new/?path=/x", "/x"),
    ]

    @Test(arguments: claude) func claudeLinkWithAFolder(_ link: String, _ path: String) {
        #expect(SupportedApp.claude.folder(in: RawLink(link))?.path == path)
    }

    @Test(arguments: chatGPT) func chatGPTLinkWithAFolder(_ link: String, _ path: String) {
        #expect(SupportedApp.chatGPT.folder(in: RawLink(link))?.path == path)
    }

    @Test(arguments: [
        "claude://code/new", "claude://code/new?folder=", "claude://code/new?folder", "claude://code/new?q=/x",
        "claude://code/new?folder=x", "claude://code/new?folder=~/x", "claude://code/new?folder=/a&folder=/b",
        "claude://code/new?folder=/a&%66older=/b", "claude://code/new?folder=/a&%zz=1", "claude://code/new?folder=/%zz",
        "claude://code/new?folder=/a%0Ab", "claude://code/new?folder=/a%00b", "claude://code/new?folder=/a%E2%80%A8b",
        "claude://code/new?folder=/a&ssh_host=b", "claude://code/new?folder=/a&ssh%5Fhost=b",
        "claude://code?folder=/x", "claude://code/newer?folder=/x", "claude://code/new/x?folder=/x",
        "claude://cowork/new?folder=/x", "claude://claude.ai/new?folder=/x", "claude://claude.ai/magic-link?folder=/x",
        "claude://code/../new?folder=/x", "codex://new?path=/x",
        "claude://code/new?folder=/" + String(repeating: "a", count: 2000),
    ])
    func claudeLinkWithoutAUsableFolder(_ link: String) {
        #expect(SupportedApp.claude.folder(in: RawLink(link)) == nil)
    }

    /// Here `path` is a file in a review.
    @Test(arguments: [
        "codex://threads/11111111-2222-3333-4444-555555555555?view=review&path=/x", "codex://threads?path=/x",
        "codex://threads/new?folder=/x", "codex://chatgpt/share/1?path=/x", "codex://settings?path=/x",
    ])
    func chatGPTLinkWithoutAFolder(_ link: String) {
        #expect(SupportedApp.chatGPT.folder(in: RawLink(link)) == nil)
    }

    @Test func aFolderDoesNotPrintItsPath() throws {
        let folder = try #require(SupportedApp.claude.folder(in: RawLink("claude://code/new?folder=/\(fakeCode)")))
        let command = TerminalCommand(account: account("work"), app: .claude, folder: folder, catalog: catalog)
        var dumped = ""
        dump(folder, to: &dumped)
        dump(command, to: &dumped)
        #expect(!"\(folder)\(String(reflecting: folder))\(command)\(String(reflecting: command))\(dumped)".contains(fakeCode))
    }
}

struct TerminalDecisionTests {
    let home = AccountID("home")!, work = AccountID("work")!
    let link = "claude://code/new?folder=/x"

    func context(
        _ accounts: [String] = ["home", "work"], rules: [LinkGroup: LinkRule] = [:], folder: Bool = true,
        key: Bool = false, terminal: Bool = true
    ) -> DecisionContext {
        var saved = LinkRules()
        for (group, rule) in rules { saved["claude", group] = rule }
        return DecisionContext(
            catalog: catalog, accounts: accounts.map { account($0) } + [account("else", app: "other")],
            open: [home], rules: saved, clues: LinkClues(hasFolder: folder, wantsChoice: key), hasTerminal: terminal)
    }

    func question(_ decision: Decision) throws -> Question {
        guard case .ask(let question) = decision else {
            Issue.record("It must ask, not \(decision)")
            throw CancellationError()
        }
        return question
    }

    func decide(_ link: String, _ context: DecisionContext) -> Decision {
        AccountLink(RawLink(link)).map { .decide($0, in: context) } ?? .decide(RawLink(link), in: context)
    }

    @Test func withoutTheKeyLinksGoWhereTheyWent() {
        #expect(decide(link, context(["home"])) == .send(home))
        #expect(decide(link, context(rules: [.sessions: .account(work)])) == .openThenSend(work))
        #expect(decide("ai-account-switch://open/work/\(link)", context()) == .openThenSend(work))
    }

    @Test func theKeyAlwaysAsks() throws {
        for context in [context(["home"], key: true), context(rules: [.sessions: .account(work)], key: true)] {
            #expect(try question(decide(link, context)).terminal == .offered)
        }
        let named = try question(decide("ai-account-switch://open/work/\(link)", context(key: true)))
        #expect(named.preselection == Preselection(account: work, reason: .namedByLink) && named.terminal == .offered)
    }

    @Test(arguments: [(false, true), (true, false)])
    func theKeyDoesNothingWithoutAFolderOrATerminal(_ folder: Bool, _ terminal: Bool) throws {
        #expect(decide(link, context(["home"], folder: folder, key: true, terminal: terminal)) == .send(home))
        #expect(try question(decide(link, context(folder: folder, key: true, terminal: terminal))).terminal == .none)
    }

    @Test func aQuestionOffersTheTerminalForAFolderOnly() throws {
        #expect(try question(decide(link, context())).terminal == .offered)
        #expect(try question(decide("claude://claude.ai/chat/1", context(folder: false))).terminal == .none)
        #expect(try question(decide("ai-account-switch://open/nobody/\(link)", context())).terminal == .offered)
    }

    @Test func aTerminalLinkOpensTheTerminal() throws {
        let terminalLink = "ai-account-switch://terminal/work/\(link)"
        #expect(decide(terminalLink, context()) == .openTerminal(work))
        #expect(decide(terminalLink, context(terminal: false)) == .refuse(.noTerminal))
        #expect(decide(terminalLink, context(folder: false)) == .refuse(.noFolder))
        #expect(decide("ai-account-switch://terminal/work", context()) == .refuse(.noFolder))
        #expect(decide("ai-account-switch://terminal/work/https://x", context()) == .refuse(.unsupportedLink))
        #expect(try question(decide(terminalLink, context(key: true))).terminal == .only)
        #expect(try question(decide("ai-account-switch://terminal/nobody/\(link)", context())).terminal == .only)
        #expect(try question(decide("ai-account-switch://terminal/else/\(link)", context())).terminal == .only)
    }

    @Test func aTerminalLinkIsReadLikeAnAccountLink() {
        let parsed = AccountLink(RawLink("ai-account-switch://Terminal/work/\(link)"))
        #expect(parsed?.place == .terminal && parsed?.accountText == "work" && parsed?.realLink == RawLink(link))
        #expect(AccountLink(RawLink("ai-account-switch://open/work"))?.place == .app)
        #expect(AccountLink(RawLink("ai-account-switch://terminals/work")) == nil)
    }
}

@MainActor
final class FakeTerminals: TerminalSystem {
    var installed = Set(TerminalApp.all.map(\.id))
    var folders: Set<String> = ["/x"]
    var isChoiceKeyDown = false
    var failure: TerminalFailure?
    var ran: [(command: TerminalCommand, terminal: String)] = []

    func isInstalled(_ terminal: TerminalApp) -> Bool { installed.contains(terminal.id) }
    func isFolder(_ path: String) -> Bool { folders.contains(path) }
    func run(_ command: TerminalCommand, in terminal: TerminalApp) async throws(TerminalFailure) {
        if let failure { throw failure }
        ran.append((command, terminal.id))
    }
}

@MainActor
struct TerminalFlowTests {
    let temporary: TemporaryFolder
    let runtime = FakeRuntime()
    let system = FakeTerminals()
    let presenter = FakePresenter()
    let directory: AccountDirectory
    let terminals: Terminals
    let coordinator: LinkCoordinator
    let log = FlowTests.Log()
    let work = AccountID("work")!, home = AccountID("home")!
    let link = "claude://code/new?folder=/x&q=\(fakeCode)"

    init() throws {
        temporary = try TemporaryFolder()
        var settings = PrivateSettings()
        settings.terminal = "ghostty"
        settings.appPaths = ["home": "/Apps/Claude Home.app", "work": "/Apps/Claude Work.app"]
        try SettingsFile(folder: temporary.url).write(settings)
        try AccountsFile(folder: temporary.url).write([account("home"), account("work")])
        directory = AccountDirectory(catalog: catalog, runtime: runtime, folder: temporary.url)
        terminals = Terminals(system: system, settings: directory.settings)
        let opener = AccountOpener(directory: directory, runtime: runtime), log = log
        coordinator = LinkCoordinator(
            directory: directory, runtime: runtime, opener: opener,
            corrector: StartCorrector(directory: directory, opener: opener), terminals: terminals
        ) { log.lines.append($0) }
        coordinator.presenter = presenter
        runtime.start("home")
        directory.refresh()
    }

    @Test func theChooserOpensATerminal() async throws {
        coordinator.receive(RawLink(link))
        let chooser = try #require(presenter.chooser)
        #expect(chooser.terminalName == "Ghostty")
        chooser.openTerminal(chooser.rows[1])
        await settle()
        #expect(system.ran.map(\.terminal) == ["ghostty"] && system.ran[0].command.account.id == work)
        #expect(system.ran[0].command.folder.path == "/x")
        #expect(runtime.sent.isEmpty && runtime.opened.isEmpty)
        #expect(presenter.messages.last?.title == "Opened Work in Ghostty")
        #expect(coordinator.unfinished == 0 && directory.lastUsed["claude"] == work)
        #expect(!(log.lines.joined() + "\(presenter.messages)\(coordinator.lastResult ?? "")").contains(fakeCode))
        #expect(!system.ran[0].command.script(at: "/f").contains(fakeCode))
    }

    @Test func aClickOnTheAccountStillOpensTheApp() async throws {
        coordinator.receive(RawLink(link))
        try #require(presenter.chooser).answer(.account(home))
        await settle()
        #expect(runtime.sent.map(\.link) == [link] && system.ran.isEmpty)
    }

    @Test func theKeyAsksAlsoWithASavedRule() async throws {
        directory.setRule(.account(home), for: .sessions, app: "claude")
        coordinator.receive(RawLink(link))
        await settle()
        #expect(presenter.choosers == 0 && runtime.sent.count == 1)
        system.isChoiceKeyDown = true
        coordinator.receive(RawLink(link))
        // The key counts when the link arrives.
        system.isChoiceKeyDown = false
        let chooser = try #require(presenter.chooser)
        chooser.shown(at: .now - .seconds(1))
        chooser.press(.down)
        chooser.press(.terminal)
        await settle()
        #expect(system.ran.count == 1 && runtime.sent.count == 1)
    }

    @Test func aSavedAnswerIsForTheAppOnly() throws {
        coordinator.receive(RawLink(link))
        let chooser = try #require(presenter.chooser)
        chooser.remembers = true
        chooser.openTerminal(chooser.rows[0])
        #expect(!chooser.canOpenTerminal && presenter.chooser != nil)
    }

    @Test func aTerminalLinkAsksNothing() async throws {
        coordinator.receive(RawLink("ai-account-switch://terminal/work/\(link)"))
        await settle()
        #expect(presenter.choosers == 0 && system.ran.count == 1 && runtime.sent.isEmpty)
        coordinator.receive(RawLink("ai-account-switch://terminal/nobody/\(link)"))
        let chooser = try #require(presenter.chooser)
        #expect(chooser.terminalName == nil && chooser.state(of: chooser.rows[0]) == "Opens in Ghostty")
        chooser.answer(.account(home))
        await settle()
        #expect(system.ran.count == 2 && runtime.sent.isEmpty)
    }

    @Test func aTerminalLinkThatCannotOpenSaysWhy() async {
        for (change, title) in [
            ({ system.folders = [] }, "This link can't open in a terminal"),
            ({ system.folders = ["/x"]; system.failure = .notOpened(5) }, "Work didn't open in Ghostty"),
            ({ terminals.choose(nil) }, "No terminal is chosen"),
        ] {
            change()
            coordinator.receive(RawLink("ai-account-switch://terminal/work/\(link)"))
            await settle()
            #expect(presenter.messages.last?.title == title)
        }
        #expect(system.ran.isEmpty && runtime.sent.isEmpty && coordinator.unfinished == 0)
    }

    @Test func aFolderThatIsGoneAfterTheAnswer() async throws {
        coordinator.receive(RawLink(link))
        system.folders = []
        try #require(presenter.chooser).answer(.terminal(home))
        await settle()
        #expect(system.ran.isEmpty && presenter.messages.last?.title == "Home didn't open in Ghostty")
    }

    @Test func theChosenTerminal() throws {
        terminals.choose(TerminalApp.all[0])
        #expect(terminals.chosen?.name == "Terminal")
        #expect(try SettingsFile(folder: temporary.url).read().terminal == "terminal")
        system.installed = ["iterm"]
        terminals.check()
        #expect(terminals.chosen == nil && terminals.installed.map(\.id) == ["iterm"])
        coordinator.receive(RawLink(link))
        #expect(presenter.chooser?.terminalName == nil)
    }
}

/// Runs the real script with a stand-in for the user's shell and for the program.
struct TerminalScriptTests {
    let temporary: TemporaryFolder
    let bin: URL

    init() throws {
        temporary = try TemporaryFolder()
        bin = temporary.url.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    }

    func program(_ name: String, _ text: String) throws {
        let url = bin.appendingPathComponent(name)
        try "#!/bin/sh\n\(text)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Gives what the script printed, and the file, which it should have deleted.
    func run(_ account: Account, _ app: SupportedApp = .claude, in folder: String, shell: String? = nil) throws -> (output: String, file: URL) {
        if shell == nil {
            // Like a shell whose settings choose another account.
            try program("shell", """
                export CLAUDE_CONFIG_DIR=/wrong CODEX_HOME=/wrong ANTHROPIC_API_KEY=wrong CODEX_API_KEY=wrong
                [ "$1 $2 $3" = "-l -i -c" ] || exit 9
                exec /bin/sh -c "$4"
                """)
        }
        let command = TerminalCommand(account: account, app: app, folder: LinkFolder(path: folder), catalog: catalog)
        let file = try command.write(to: temporary.url.appendingPathComponent("it's a folder"))
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(permissions == 0o700)
        let process = Process(), pipe = Pipe()
        process.executableURL = file
        process.environment = [
            "PATH": "\(bin.path):/usr/bin:/bin", "HOME": temporary.url.path,
            "SHELL": shell ?? bin.appendingPathComponent("shell").path,
        ]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), file)
    }

    static let report = """
        printf '%s|%s|%s|%s|%s' "$PWD" "${CLAUDE_CONFIG_DIR-none}" "${CODEX_HOME-none}" \
        "${ANTHROPIC_API_KEY-none}" "${CODEX_API_KEY-none}"
        """

    func folder(_ name: String) throws -> String {
        let url = temporary.url.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // The temporary folder is behind a link, and the program sees the folder as it was given.
        return url.path
    }

    @Test(arguments: ["plain", "it's $(touch made) `touch made` \"x\" ; touch made", "-n", "ç\\n*"])
    func theProgramStartsInTheFolderWithTheAccount(_ name: String) throws {
        try program("claude", Self.report)
        let folder = try folder(name)
        let (output, file) = try run(account("work"), in: folder)
        #expect(output == "\(folder)|/Users/you/.claude-work|/wrong|none|wrong")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(!FileManager.default.fileExists(atPath: folder + "/made"))
    }

    @Test func theDefaultCodeFolderIsNotSet() throws {
        try program("claude", Self.report)
        let folder = try folder("x")
        #expect(try run(originalAccount("home"), in: folder).output == "\(folder)|none|/wrong|none|wrong")
    }

    @Test func codexGetsItsOwnVariable() throws {
        try program("codex", Self.report)
        let folder = try folder("x")
        #expect(try run(account("work", app: "chatgpt"), .chatGPT, in: folder).output
            == "\(folder)|/wrong|/Users/you/.chatgpt-work|wrong|none")
    }

    @Test func aTerminalCanRunTheFileAsALine() throws {
        #expect(TerminalCommand.line(running: URL(filePath: "/a b/it's.command")) == "/bin/sh '/a b/it'\\''s.command'")
    }

    @Test func problemsStayOnTheScreen() throws {
        let folder = try folder("x")
        #expect(try run(account("work"), in: folder).output.contains("isn't installed"))
        #expect(try run(account("work"), in: folder + "/gone").output.contains("can't be opened"))
        try program("claude", "exit 3")
        #expect(try run(account("work"), in: folder).output.contains("ended with an error"))
    }

    @Test(arguments: ["/bin/zsh", "/bin/bash", "/bin/tcsh"])
    func realShells(_ shell: String) throws {
        try program("claude", Self.report)
        for file in [".zshrc", ".bash_profile"] {
            try "export CLAUDE_CONFIG_DIR=/wrong; alias claude=false; export PATH=\"\(bin.path):$PATH\"\n".write(
                to: temporary.url.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        let folder = try folder("x y")
        #expect(try run(account("work"), in: folder, shell: shell).output.contains("\(folder)|/Users/you/.claude-work|none|none|none"))
    }
}

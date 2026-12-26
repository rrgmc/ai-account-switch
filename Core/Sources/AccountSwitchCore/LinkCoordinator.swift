import Observation

/// A short message about one link, or about one account.
public struct LinkMessage: Equatable, Sendable, Identifiable {
    /// The same for all messages about one thing.
    public enum ID: Hashable, Sendable {
        case link(Int)
        case account(Account.Key)
    }

    public enum Lifetime: Equatable, Sendable {
        case brief
        /// Until another message about the same link replaces it.
        case untilReplaced
        case untilClosed
    }

    public let id: ID
    public let title: String
    public var detail: String?
    public let lifetime: Lifetime

    public init(id: ID, title: String, detail: String? = nil, lifetime: Lifetime) {
        self.id = id
        self.title = title
        self.detail = detail
        self.lifetime = lifetime
    }
}

/// The windows that the coordinator uses.
@MainActor
public protocol LinkPresenter: AnyObject {
    /// Replaces the chooser, or closes it when `chooser` is nil.
    func show(chooser: ChooserModel?)
    func show(message: LinkMessage)
    func removeMessage(_ id: LinkMessage.ID)
}

/// Takes each link from its arrival to its result.
///
/// Nothing here logs a link. Log lines and results use `SupportedApp.redacted` only.
@MainActor @Observable
public final class LinkCoordinator {
    /// What happened to the last link, such as "chat, sent to Work".
    public private(set) var lastResult: String?

    @ObservationIgnored private let directory: AccountDirectory
    @ObservationIgnored private let runtime: any AccountRuntime
    @ObservationIgnored private let sessions: any SessionFinding
    @ObservationIgnored private let opener: AccountOpener
    @ObservationIgnored private let corrector: StartCorrector
    @ObservationIgnored private let terminals: Terminals?
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored public weak var presenter: (any LinkPresenter)?

    @ObservationIgnored private var waiting = WaitingList()
    /// The links that ask, oldest first. The chooser is about the first one.
    @ObservationIgnored private var questions: [Job] = []
    @ObservationIgnored private var chooser: ChooserModel?
    @ObservationIgnored private var deliveries: [AccountID: Task<Void, Never>] = [:]
    @ObservationIgnored private var nextMessageID = -1
    @ObservationIgnored private var isStopped = false

    /// One link, or a click on an account.
    private struct Job {
        enum Source {
            case accountLink(AccountLink)
            case plainLink(RawLink)
            /// A click in the panel, which isn't a link.
            case click
            case unreadable
        }

        let id: Int
        let source: Source
        /// Names the link in the log and in the last result.
        let label: String
        var clues = LinkClues()
        /// The folder that the link names, when it exists.
        var folder: LinkFolder?
        /// What the links are called for which the user saved a rule with this link.
        var savedRule: String?

        var realLink: RawLink? {
            switch source {
            case .accountLink(let link): link.realLink
            case .plainLink(let link): link
            case .click, .unreadable: nil
            }
        }
    }

    public init(
        directory: AccountDirectory, runtime: any AccountRuntime, opener: AccountOpener, corrector: StartCorrector,
        sessions: any SessionFinding = SessionFolders(), terminals: Terminals? = nil, log: @escaping (String) -> Void
    ) {
        self.directory = directory
        self.runtime = runtime
        self.opener = opener
        self.corrector = corrector
        self.sessions = sessions
        self.terminals = terminals
        self.log = log
    }

    /// The number of links that aren't finished.
    public var unfinished: Int { waiting.entries.count }

    // MARK: Entry points

    /// Handles a link that macOS sent us.
    public func receive(_ link: RawLink) {
        guard !isStopped else { return }
        guard let entry = waiting.add(link) else {
            log("Ignored a copy of a waiting link")
            return
        }
        directory.refresh()
        let accountLink = AccountLink(link)
        let supported = directory.catalog.app(for: accountLink?.realLink ?? link), app = supported?.id
        // Without a terminal, nobody needs the folder.
        let folder = terminals.flatMap { terminals in
            terminals.chosen == nil ? nil : supported?.folder(in: accountLink?.realLink ?? link)
                .flatMap { terminals.system.isFolder($0.path) ? $0 : nil }
        }
        let clues = LinkClues(
            beforeBrowser: app.flatMap(directory.accountBeforeBrowser(app:)), usedLast: app.flatMap { directory.lastUsed[$0] },
            isFromOtherApp: runtime.isOtherAppInFront, hasFolder: folder != nil,
            wantsChoice: folder != nil && terminals?.system.isChoiceKeyDown == true)
        if let accountLink {
            let label = accountLink.realLink.map(label) ?? "account link"
            log("Received an account link: \(label)")
            handle(Job(id: entry.id, source: .accountLink(accountLink), label: label, clues: clues, folder: folder))
        } else if directory.catalog.app(for: link) != nil {
            let job = Job(id: entry.id, source: .plainLink(link), label: label(link), clues: clues, folder: folder)
            log("Received a link: \(job.label)")
            guard let session = Decision.sessionToFind(for: link, in: context(job)) else { return handle(job) }
            Task { await handle(job, withAccountsOf: session) }
        } else {
            finishRefused(Job(id: entry.id, source: .unreadable, label: "link"), .notAnAccountLink)
        }
    }

    /// Call this when an account opened, closed or changed.
    public func accountsChanged() {
        chooser?.update(accounts: directory.accounts, open: Set(directory.openAccounts.keys))
    }

    /// Drops everything that waits, because our app quits.
    public func stop() {
        guard !isStopped else { return }
        isStopped = true
        if unfinished > 0 { log("Dropped \(unfinished) waiting links") }
        waiting = WaitingList()
        questions = []
        chooser = nil
        presenter?.show(chooser: nil)
    }

    /// Opens an account or brings it forward, for a click in the panel.
    public func show(_ account: AccountID) {
        let job = Job(id: nextMessageID, source: .click, label: "account")
        nextMessageID -= 1
        directory.refresh()
        // Its copy runs with the wrong folders, and the user asks for the account.
        if let wrong = directory.wrongProcess(of: account), let account = directory.account(account) {
            Task { await corrector.correct(wrong, of: account) }
            return
        }
        deliver(job, to: account)
    }

    public func quit(_ account: AccountID) {
        directory.refresh()
        if let process = directory.openAccounts[account] { runtime.quit(process) }
    }

    // MARK: Steps

    private func context(_ job: Job) -> DecisionContext {
        let app = job.realLink.flatMap(directory.catalog.app(for:))
        return DecisionContext(
            catalog: directory.catalog, accounts: directory.accounts, open: Set(directory.openAccounts.keys),
            rules: directory.settings.value.rules, defaultAccounts: directory.markedDefaults, clues: job.clues,
            hasUnknownAccount: app.map { directory.appsWithUnknownAccount.contains($0.id) } ?? false,
            hasTerminal: terminals?.chosen != nil)
    }

    private func decide(_ job: Job) -> Decision {
        switch job.source {
        case .accountLink(let link): .decide(link, in: context(job))
        case .plainLink(let link): .decide(link, in: context(job))
        case .click, .unreadable: .refuse(.notAnAccountLink)
        }
    }

    private func label(_ link: RawLink) -> String {
        directory.catalog.app(for: link)?.redacted(link) ?? link.redacted
    }

    /// Looks for the session's account first. This reads files, so it happens off the main thread.
    private func handle(_ job: Job, withAccountsOf session: SessionReference) async {
        let app = job.realLink.flatMap(directory.catalog.app(for:))
        let accounts = directory.accounts.filter { $0.app == app?.id }
        let found = await sessions.accounts(with: session, among: accounts)
        guard !isStopped else { return }
        log("\(found.count) accounts have the session")
        directory.refresh()
        var job = job
        // An ID can have changed during the search.
        job.clues.withSession = Set(accounts.filter { found.contains($0.id) }.compactMap { directory.current($0)?.id })
        handle(job)
    }

    private func handle(_ job: Job) {
        let decision = decide(job)
        if case .ask = decision {
            questions.append(job)
            askNext()
        } else {
            carryOut(decision, for: job)
        }
    }

    private func carryOut(_ decision: Decision, for job: Job) {
        switch decision {
        case .show(let account), .send(let account), .openThenSend(let account): deliver(job, to: account)
        case .openTerminal(let account): openTerminal(job, with: account)
        case .refuse(let refusal): finishRefused(job, refusal)
        case .ask: break
        }
    }

    private func askNext() {
        while chooser == nil, let job = questions.first {
            // Decide again, because the answer to the last question can have saved a rule.
            let decision = decide(job)
            guard case .ask(let question) = decision else {
                questions.removeFirst()
                carryOut(decision, for: job)
                continue
            }
            let model = ChooserModel(
                question: question, accounts: directory.accounts, open: Set(directory.openAccounts.keys),
                catalog: directory.catalog, terminal: terminals?.chosen?.name
            ) { [weak self] answer in
                self?.answered(answer, for: job, question)
            }
            chooser = model
            model.waiting = questions.count - 1
            presenter?.show(chooser: model)
        }
        chooser?.waiting = questions.count - 1
    }

    private func answered(_ answer: ChooserModel.Answer, for job: Job, _ question: Question) {
        let remembers = chooser?.remembers == true
        questions.removeAll { $0.id == job.id }
        chooser = nil
        // Close this chooser before the account comes forward.
        presenter?.show(chooser: nil)
        switch answer {
        case .account(let account):
            var job = job
            if remembers, question.canRemember, let group = question.kind?.group,
               let app = directory.account(account).flatMap({ directory.catalog.app(id: $0.app) }) {
                directory.setRule(.account(account), for: group, app: app.id)
                if directory.settings.value.rules[app.id, group] == .account(account) {
                    job.savedRule = app.name(of: group).inSentence
                }
            }
            if question.terminal == .only { openTerminal(job, with: account) } else { deliver(job, to: account) }
        case .terminal(let account):
            openTerminal(job, with: account)
        case .cancel:
            finish(job, "cancelled")
        }
        askNext()
    }

    private func deliver(_ job: Job, to id: AccountID) {
        guard let account = directory.account(id) else { return finish(job, "account not found") }
        guard let link = job.realLink else {
            Task { await show(account, for: job) }
            return
        }
        // The links of one account are sent in the order in which they were decided.
        let previous = deliveries[id]
        deliveries[id] = Task {
            await previous?.value
            await send(link, to: account, for: job)
        }
    }

    private func send(_ link: RawLink, to account: Account, for job: Job) async {
        do {
            let process = try await readyProcess(of: account, for: job)
            try await allowControl(of: process, account: account, for: job)
            guard !isStopped else { return }
            // Opening and asking take time. Check that this is still the account's process.
            directory.refresh()
            guard opener.openProcess(of: account) == process else { throw DeliveryFailure.notRunning }
            try runtime.send(link, to: process)
            runtime.bringForward(process)
            if let current = directory.current(account) { directory.gotLink(current.id) }
            presenter?.show(message: LinkMessage(
                id: .link(job.id), title: "Sent to \(account.name)",
                detail: job.savedRule.map { "Saved for \($0). You can change this in Settings." },
                lifetime: .brief))
            finish(job, "sent to", account)
        } catch {
            guard !isStopped else { return }
            report(error, title: "\(account.name) didn't get the link", account: account, for: job)
            finish(job, "not delivered to", account)
        }
    }

    /// Opens the folder of the link, and nothing else of it, with the account's command-line program.
    private func openTerminal(_ job: Job, with id: AccountID) {
        guard let account = directory.account(id), let app = directory.catalog.app(id: account.app) else {
            return finish(job, "account not found")
        }
        guard let terminals, let terminal = terminals.chosen else { return finishRefused(job, .noTerminal) }
        guard let folder = job.folder else { return finishRefused(job, .noFolder) }
        let command = TerminalCommand(account: account, app: app, folder: folder, catalog: directory.catalog)
        Task {
            do throws(TerminalFailure) {
                // The user can take a while to answer.
                guard terminals.system.isFolder(folder.path) else { throw .folderMissing }
                try await terminals.system.run(command, in: terminal)
                if let current = directory.current(account) { directory.gotLink(current.id) }
                presenter?.show(message: LinkMessage(
                    id: .link(job.id), title: "Opened \(account.name) in \(terminal.name)", lifetime: .brief))
                finish(job, "opened in \(terminal.name) with", account)
            } catch {
                guard !isStopped else { return }
                presenter?.show(message: LinkMessage(
                    id: .link(job.id), title: "\(account.name) didn't open in \(terminal.name)",
                    detail: error.explanation(terminal: terminal.name), lifetime: .untilClosed))
                log("Failed: \(error)")
                finish(job, "not opened in \(terminal.name) with", account)
            }
        }
    }

    private func show(_ account: Account, for job: Job) async {
        if let process = opener.openProcess(of: account) {
            runtime.bringForward(process)
            return finish(job, "opened", account)
        }
        do {
            showOpening(account, for: job)
            _ = try await opener.start(account).opened.value
            presenter?.removeMessage(.link(job.id))
            finish(job, "opened", account)
        } catch {
            report(error, title: "\(account.name) didn't open", account: account, for: job)
            finish(job, "couldn't open", account)
        }
    }

    private func readyProcess(of account: Account, for job: Job) async throws -> ProcessIdentity {
        // A process that we are still opening is already visible, but it isn't ready.
        if !opener.isStarting(account), let process = opener.openProcess(of: account) { return process }
        showOpening(account, for: job)
        return try await opener.start(account).ready.value
    }

    private func showOpening(_ account: Account, for job: Job) {
        presenter?.show(message: LinkMessage(
            id: .link(job.id), title: "Opening \(account.name)…", lifetime: .untilReplaced))
    }

    private func allowControl(
        of process: ProcessIdentity, account: Account, for job: Job
    ) async throws(DeliveryFailure) {
        var permission = await runtime.permission(for: process, ask: false)
        if permission == .notAsked {
            let app = directory.catalog.app(id: account.app)?.name ?? account.app
            presenter?.show(message: LinkMessage(
                id: .link(job.id), title: "macOS asks for permission",
                detail: "AI Account Switch needs to control \(app) to give it the link.",
                lifetime: .untilReplaced))
            permission = await runtime.permission(for: process, ask: true)
        }
        guard permission == .granted else { throw .permissionDenied }
    }

    // MARK: Results

    private func finishRefused(_ job: Job, _ refusal: Refusal) {
        let app = job.realLink.flatMap(directory.catalog.app(for:))?.name
        let (title, detail) = refusal.explanation(app: app ?? directory.catalog.appNames)
        presenter?.show(message: LinkMessage(id: .link(job.id), title: title, detail: detail, lifetime: .untilClosed))
        finish(job, "refused")
    }

    private func report(_ error: any Error, title: String, account: Account, for job: Job) {
        // Only our own failures are logged. The text of another error could contain the link.
        let failure = error as? DeliveryFailure ?? .notSent(0)
        let app = directory.catalog.app(id: account.app)?.name ?? account.app
        presenter?.show(message: LinkMessage(
            id: .link(job.id), title: title, detail: failure.explanation(app: app), lifetime: .untilClosed))
        log("Failed: \(failure)")
    }

    private func finish(_ job: Job, _ result: String, _ account: Account? = nil) {
        guard !isStopped else { return }
        if case .click = job.source { return }
        waiting.remove(job.id)
        lastResult = "\(job.label), \(result)" + (account.map { " \($0.name)" } ?? "")
        log("\(job.label), \(result)" + (account.map { " \($0.id)" } ?? ""))
    }
}

extension DeliveryFailure {
    public func explanation(app: String) -> String {
        switch self {
        case .appMissing: "Its copy of \(app) isn't there any more. Give the account a new one in Settings."
        case .didNotOpen: "\(app) didn't start with this account's folders."
        case .notReady: "\(app) took too long to start."
        case .notRunning: "\(app) closed before the link was sent."
        case .permissionDenied:
            "Allow AI Account Switch to control \(app) in System Settings, "
                + "Privacy & Security, Automation. Then open the link again."
        case .didNotQuit:
            "\(app) is still open with the wrong folders. Quit it yourself, and then open the account again."
        case .notSent(let code): "macOS didn't send the link (error \(code))."
        }
    }
}

extension TerminalFailure {
    func explanation(terminal: String) -> String {
        switch self {
        case .folderMissing: "The folder in the link isn't there any more."
        case .notWritten: "The file that starts the program couldn't be written."
        case .notOpened(let code): "macOS didn't open \(terminal) (error \(code))."
        }
    }
}

extension Refusal {
    func explanation(app: String) -> (title: String, detail: String) {
        switch self {
        case .notAnAccountLink:
            ("This link can't be read", "An account link starts with ai-account-switch://open/ and an account ID.")
        case .unsupportedLink:
            ("This link was refused", "It isn't a link of a supported app.")
        case .noAccounts:
            ("No account is known yet", "Open \(app) once, so that its account is found.")
        case .noTerminal:
            ("No terminal is chosen", "Choose one in Settings, General. Then open the link again.")
        case .noFolder:
            ("This link can't open in a terminal", "It has no folder, or the folder isn't on this Mac.")
        }
    }
}

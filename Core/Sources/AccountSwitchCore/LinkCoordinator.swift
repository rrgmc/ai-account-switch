import Observation

/// A short message about one link.
public struct LinkMessage: Equatable, Sendable, Identifiable {
    public enum Lifetime: Equatable, Sendable {
        case brief
        /// Until another message about the same link replaces it.
        case untilReplaced
        case untilClosed
    }

    /// The same for all messages about one link.
    public let id: Int
    public let title: String
    public var detail: String?
    public let lifetime: Lifetime

    public init(id: Int, title: String, detail: String? = nil, lifetime: Lifetime) {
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
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored public weak var presenter: (any LinkPresenter)?

    @ObservationIgnored private var waiting = WaitingList()
    @ObservationIgnored private var questions: [(job: Job, question: Question)] = []
    @ObservationIgnored private var chooser: ChooserModel?
    @ObservationIgnored private var starts: [AccountID: Start] = [:]
    @ObservationIgnored private var deliveries: [AccountID: Task<Void, Never>] = [:]
    @ObservationIgnored private var nextMessageID = -1

    /// One link, or a click on an account.
    private struct Job {
        let id: Int
        let realLink: RawLink?
        /// Names the link in the log and in the last result.
        let label: String
        /// False for a click in the panel, which isn't a link.
        var isLink = true
    }

    /// An account that we are opening. A link and a click can wait for the same start.
    private struct Start {
        let opened: Task<ProcessIdentity, any Error>
        let ready: Task<ProcessIdentity, any Error>
    }

    public init(directory: AccountDirectory, runtime: any AccountRuntime, log: @escaping (String) -> Void) {
        self.directory = directory
        self.runtime = runtime
        self.log = log
    }

    /// The number of links that aren't finished.
    public var unfinished: Int { waiting.entries.count }

    // MARK: Entry points

    /// Handles a link that macOS sent us.
    public func receive(_ link: RawLink) {
        guard let entry = waiting.add(link) else {
            log("Ignored a copy of a waiting link")
            return
        }
        guard let accountLink = AccountLink(link) else {
            let job = Job(id: entry.id, realLink: nil, label: "link")
            finishRefused(job, .notAnAccountLink)
            return
        }
        directory.refresh()
        let label = accountLink.realLink.map(label) ?? "account link"
        let job = Job(id: entry.id, realLink: accountLink.realLink, label: label)
        log("Received an account link: \(label)")
        carryOut(.decide(accountLink, in: context), for: job)
    }

    /// Opens an account or brings it forward, for a click in the panel.
    public func show(_ account: AccountID) {
        let job = Job(id: nextMessageID, realLink: nil, label: "account", isLink: false)
        nextMessageID -= 1
        directory.refresh()
        deliver(job, to: account)
    }

    public func quit(_ account: AccountID) {
        directory.refresh()
        if let process = directory.openAccounts[account] { runtime.quit(process) }
    }

    // MARK: Steps

    private var context: DecisionContext {
        DecisionContext(
            catalog: directory.catalog, accounts: directory.accounts, open: Set(directory.openAccounts.keys))
    }

    private func label(_ link: RawLink) -> String {
        directory.catalog.app(for: link)?.redacted(link) ?? link.redacted
    }

    private func carryOut(_ decision: Decision, for job: Job) {
        switch decision {
        case .show(let account), .send(let account), .openThenSend(let account):
            deliver(job, to: account)
        case .ask(let question):
            questions.append((job, question))
            askNext()
        case .refuse(let refusal):
            finishRefused(job, refusal)
        }
    }

    private func askNext() {
        if let chooser {
            chooser.waiting = questions.count - 1
            return
        }
        guard let (job, question) = questions.first else {
            presenter?.show(chooser: nil)
            return
        }
        let model = ChooserModel(
            question: question, accounts: directory.accounts, open: Set(directory.openAccounts.keys)
        ) { [weak self] answer in
            self?.answered(answer, for: job)
        }
        model.waiting = questions.count - 1
        chooser = model
        presenter?.show(chooser: model)
    }

    private func answered(_ answer: ChooserModel.Answer, for job: Job) {
        questions.removeAll { $0.job.id == job.id }
        chooser = nil
        // Close this chooser before the account comes forward.
        presenter?.show(chooser: nil)
        switch answer {
        case .account(let account): deliver(job, to: account)
        case .cancel: finish(job, "cancelled")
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
            // Opening and asking take time. Check that this is still the account's process.
            directory.refresh()
            guard directory.openAccounts[account.id] == process else { throw DeliveryFailure.notRunning }
            try runtime.send(link, to: process)
            runtime.bringForward(process)
            presenter?.show(message: LinkMessage(id: job.id, title: "Sent to \(account.name)", lifetime: .brief))
            finish(job, "sent to", account)
        } catch {
            report(error, title: "\(account.name) didn't get the link", account: account, for: job)
            finish(job, "not delivered to", account)
        }
    }

    private func show(_ account: Account, for job: Job) async {
        if let process = directory.openAccounts[account.id] {
            runtime.bringForward(process)
            return finish(job, "opened", account)
        }
        do {
            showOpening(account, for: job)
            _ = try await start(account).opened.value
            presenter?.removeMessage(job.id)
            finish(job, "opened", account)
        } catch {
            report(error, title: "\(account.name) didn't open", account: account, for: job)
            finish(job, "couldn't open", account)
        }
    }

    private func readyProcess(of account: Account, for job: Job) async throws -> ProcessIdentity {
        // A process that we are still opening is already visible, but it isn't ready.
        if starts[account.id] == nil, let process = directory.openAccounts[account.id] { return process }
        showOpening(account, for: job)
        return try await start(account).ready.value
    }

    private func showOpening(_ account: Account, for job: Job) {
        presenter?.show(message: LinkMessage(
            id: job.id, title: "Opening \(account.name)…", lifetime: .untilReplaced))
    }

    private func start(_ account: Account) -> Start {
        if let start = starts[account.id] { return start }
        let opened = Task { try await self.open(account) }
        let ready = Task {
            defer { self.starts[account.id] = nil }
            let process = try await opened.value
            try await self.runtime.waitUntilReady(process)
            return process
        }
        let start = Start(opened: opened, ready: ready)
        starts[account.id] = start
        return start
    }

    private func open(_ account: Account) async throws(DeliveryFailure) -> ProcessIdentity {
        guard let app = directory.catalog.app(id: account.app), let path = directory.appPath(of: account.id)
        else { throw .appMissing }
        let settings = LaunchSettings(account: account, app: app, catalog: directory.catalog)
        try await runtime.open(path, app: app, settings: settings)
        directory.refresh()
        guard let process = directory.openAccounts[account.id] else { throw .didNotOpen }
        return process
    }

    private func allowControl(
        of process: ProcessIdentity, account: Account, for job: Job
    ) async throws(DeliveryFailure) {
        var permission = await runtime.permission(for: process, ask: false)
        if permission == .notAsked {
            let app = directory.catalog.app(id: account.app)?.name ?? account.app
            presenter?.show(message: LinkMessage(
                id: job.id, title: "macOS asks for permission",
                detail: "AI Account Switch needs to control \(app) to give it the link.",
                lifetime: .untilReplaced))
            permission = await runtime.permission(for: process, ask: true)
        }
        guard permission == .granted else { throw .permissionDenied }
    }

    // MARK: Results

    private func finishRefused(_ job: Job, _ refusal: Refusal) {
        let (title, detail) = refusal.explanation
        presenter?.show(message: LinkMessage(id: job.id, title: title, detail: detail, lifetime: .untilClosed))
        finish(job, "refused")
    }

    private func report(_ error: any Error, title: String, account: Account, for job: Job) {
        // Only our own failures are logged. The text of another error could contain the link.
        let failure = error as? DeliveryFailure ?? .notSent(0)
        let app = directory.catalog.app(id: account.app)?.name ?? account.app
        presenter?.show(message: LinkMessage(
            id: job.id, title: title, detail: failure.explanation(app: app), lifetime: .untilClosed))
        log("Failed: \(failure)")
    }

    private func finish(_ job: Job, _ result: String, _ account: Account? = nil) {
        guard job.isLink else { return }
        waiting.remove(job.id)
        lastResult = "\(job.label), \(result)" + (account.map { " \($0.name)" } ?? "")
        log("\(job.label), \(result)" + (account.map { " \($0.id)" } ?? ""))
    }
}

extension DeliveryFailure {
    func explanation(app: String) -> String {
        switch self {
        case .appMissing: "Its copy of \(app) isn't there any more. Open the account yourself once."
        case .didNotOpen: "\(app) didn't start with this account's folders."
        case .notReady: "\(app) took too long to start."
        case .notRunning: "\(app) closed before the link was sent."
        case .permissionDenied:
            "Allow AI Account Switch to control \(app) in System Settings, "
                + "Privacy & Security, Automation. Then open the link again."
        case .notSent(let code): "macOS didn't send the link (error \(code))."
        }
    }
}

extension Refusal {
    var explanation: (title: String, detail: String) {
        switch self {
        case .notAnAccountLink:
            ("This link can't be read", "An account link starts with ai-account-switch://open/ and an account ID.")
        case .unsupportedLink:
            ("This link was refused", "It isn't a link of a supported app.")
        case .noAccounts:
            ("No account is known yet", "Open Claude once, so that its account is found.")
        }
    }
}

import Foundation
import Observation

/// Counts the corrections of each account, so that a copy that keeps starting wrongly doesn't open and
/// close forever.
struct CorrectionLimit {
    static let maximum = 2
    static let period: Duration = .seconds(60)

    private var times: [Account.Key: [ContinuousClock.Instant]] = [:]

    /// Counts a correction, or returns false when there were two within the last minute.
    mutating func allows(_ account: Account.Key, at now: ContinuousClock.Instant) -> Bool {
        let recent = (times[account] ?? []).filter { now < $0 + Self.period }
        guard recent.count < Self.maximum else {
            times[account] = recent
            return false
        }
        times[account] = recent + [now]
        return true
    }
}

/// Corrects a copy that the Dock started without its account's folders: quits it, and opens it again
/// with both folders.
///
/// `AccountDirectory.accountStartedWrongly` decides which processes this may touch.
@MainActor @Observable
public final class StartCorrector {
    /// An older process isn't quit without a question, because the user may be working in it.
    static let maximumAge: TimeInterval = 120

    /// Accounts whose copy still runs with the wrong folders, because we didn't correct it.
    public private(set) var uncorrected: Set<AccountID> = []

    @ObservationIgnored public weak var presenter: (any LinkPresenter)?
    @ObservationIgnored private let directory: AccountDirectory
    @ObservationIgnored private let opener: AccountOpener
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let date: () -> Date
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored private var limit = CorrectionLimit()
    /// Each process is corrected once at most.
    @ObservationIgnored private var handled: Set<ProcessIdentity> = []
    @ObservationIgnored private var correcting: Set<ProcessIdentity> = []
    @ObservationIgnored private var isStopped = false

    public init(
        directory: AccountDirectory, opener: AccountOpener, now: @escaping () -> ContinuousClock.Instant = { .now },
        date: @escaping () -> Date = { Date() }, log: @escaping (String) -> Void = { _ in }
    ) {
        self.directory = directory
        self.opener = opener
        self.now = now
        self.date = date
        self.log = log
    }

    /// Call this after each change of the running processes, when the directory has read them.
    public func check() {
        guard !isStopped else { return }
        let running = Set(directory.copiesWithoutFolder.compactMap { $0.details?.identity })
        handled.formIntersection(running)
        for process in directory.copiesWithoutFolder {
            guard let identity = process.details?.identity, !handled.contains(identity),
                  let account = directory.accountStartedWrongly(by: process)
            else { continue }
            handled.insert(identity)
            let age = date().timeIntervalSince1970 - Double(identity.started) / 1_000_000
            if age > Self.maximumAge {
                log("Found an old wrong start of \(account.id)")
                show(account, "\(account.name) shows another account",
                     "It was started without its folders. Click \(account.name) in the menu bar to open it correctly.")
            } else if !limit.allows(account.key, at: now()) {
                log("Stopped correcting \(account.id)")
                show(account, "\(account.name) keeps opening with the wrong account",
                     "AI Account Switch has stopped correcting it. Click \(account.name) in the menu bar to try again.")
            } else {
                log("Correcting a start of \(account.id)")
                Task { await correct(identity, of: account) }
            }
        }
        updateUncorrected()
    }

    public func stop() { isStopped = true }

    /// Also for a click on the account, which has no limit.
    func correct(_ wrong: ProcessIdentity, of account: Account) async {
        guard !isStopped, !correcting.contains(wrong) else { return }
        handled.insert(wrong)
        correcting.insert(wrong)
        updateUncorrected()
        defer {
            correcting.remove(wrong)
            directory.refresh()
            updateUncorrected()
        }
        presenter?.show(message: LinkMessage(
            id: .account(account.key), title: "Opening \(account.name) with its own folders…", lifetime: .untilReplaced))
        do {
            _ = try await opener.start(account, replacing: wrong).opened.value
            log("Corrected a start of \(account.id)")
            presenter?.show(message: LinkMessage(
                id: .account(account.key), title: "\(account.name) is open with its own folders", lifetime: .brief))
        } catch {
            let failure = error as? DeliveryFailure ?? .didNotOpen
            log("Correcting \(account.id) failed: \(failure)")
            let app = directory.catalog.app(id: account.app)?.name ?? account.app
            show(account, "\(account.name) didn't open", failure.explanation(app: app))
        }
    }

    private func show(_ account: Account, _ title: String, _ detail: String) {
        guard !isStopped else { return }
        presenter?.show(message: LinkMessage(
            id: .account(account.key), title: title, detail: detail, lifetime: .untilClosed))
    }

    private func updateUncorrected() {
        let new = Set(directory.copiesWithoutFolder.compactMap { process -> AccountID? in
            guard let identity = process.details?.identity, !correcting.contains(identity) else { return nil }
            return directory.accountStartedWrongly(by: process)?.id
        })
        if new != uncorrected { uncorrected = new }
    }
}

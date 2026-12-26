import Observation

/// The content of the link chooser, and what each key does.
@MainActor @Observable
public final class ChooserModel {
    public struct Row: Identifiable, Equatable, Sendable {
        public fileprivate(set) var account: Account
        public fileprivate(set) var isOpen: Bool
        public var id: AccountID { account.id }

        public init(account: Account, isOpen: Bool) {
            self.account = account
            self.isOpen = isOpen
        }
    }

    public enum Key: Equatable, Sendable {
        case up, down, accept, cancel
        /// Opens the highlighted account in the terminal.
        case terminal
        case number(Int)
    }

    public enum Answer: Equatable, Sendable {
        case account(AccountID)
        /// Open the link's folder in the terminal, with this account.
        case terminal(AccountID)
        case cancel
    }

    /// How long the keyboard is ignored after the window appears. A Return typed in another app
    /// must not send the link.
    public static let quietTime: Duration = .milliseconds(600)

    public let title: String
    public let notice: String?
    public private(set) var rows: [Row]
    /// Nil when the answer can't become a rule.
    public let rememberLabel: String?
    /// The checkbox under the accounts.
    public var remembers = false
    public private(set) var highlighted: AccountID?
    /// How many other links wait for an answer.
    public var waiting = 0

    /// The terminal that each account can open the link's folder in. Nil when there is no choice.
    public let terminalName: String?

    private let isLink: Bool
    /// The terminal that the link itself asks for.
    private let onlyTerminal: String?
    private let appNames: [String: String]
    private var preselection: Preselection?

    @ObservationIgnored private var shownAt: ContinuousClock.Instant?
    @ObservationIgnored private var onAnswer: ((Answer) -> Void)?

    public init(
        question: Question, accounts: [Account], open: Set<AccountID>, catalog: AppCatalog,
        terminal: String? = nil, onAnswer: @escaping (Answer) -> Void
    ) {
        title = question.kind?.purpose ?? "Open an account"
        isLink = question.kind != nil
        terminalName = question.terminal == .offered ? terminal : nil
        onlyTerminal = question.terminal == .only ? terminal : nil
        notice = question.notice.map { notice in
            switch notice {
            case .unknownAccount:
                return "This Mac has no account with the ID in the link."
            case .otherApp(let named):
                let name = accounts.first { $0.id == named }?.name ?? named.text
                return "The link names \(name), which belongs to another app."
            case .ruleWithoutAccount:
                return "The account that you saved for these links doesn't exist any more."
            case .unrecognizedApp:
                return "An open app can't be matched to an account, so an account could be missing here."
            }
        }
        let choices = question.accounts.compactMap { id in accounts.first { $0.id == id } }
        rows = (choices.filter { open.contains($0.id) } + choices.filter { !open.contains($0.id) })
            .map { Row(account: $0, isOpen: open.contains($0.id)) }
        // The accounts of more than one app are listed only when there is no real link.
        let apps = Set(choices.map(\.app)).count > 1 ? catalog.apps : []
        appNames = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0.name) })
        let app = choices.first.flatMap { catalog.app(id: $0.app) }
        rememberLabel = question.canRemember
            ? question.kind.flatMap { kind in app.map { "Remember for \($0.name(of: kind.group).inSentence)" } } : nil
        preselection = question.preselection
        highlighted = question.preselection?.account
        self.onAnswer = onAnswer
    }

    /// The window calls this when it appears.
    public func shown(at time: ContinuousClock.Instant = .now) { shownAt = time }

    public func state(of row: Row) -> String {
        if let onlyTerminal { return "Opens in \(onlyTerminal)" }
        if row.isOpen { return "Open" }
        return isLink ? "Closed, opens first" : "Closed"
    }

    /// The name of the account's app, when the rows have accounts of several apps.
    public func appName(of row: Row) -> String? { appNames[row.account.app] }

    /// Why this account is preselected, or nil for the other accounts.
    public func reason(for row: Row) -> String? {
        guard let preselection, preselection.account == row.id else { return nil }
        switch preselection.reason {
        case .namedByLink: return "Named by the link"
        case .beforeBrowser: return "In front when your browser opened"
        case .usedLast: return "Used last"
        }
    }

    /// An account opened, closed or changed while the window is visible. The rows keep their order,
    /// so that a click or a number key can't hit another account.
    func update(accounts: [Account], open: Set<AccountID>) {
        for index in rows.indices {
            let old = rows[index].account
            guard let new = accounts.first(where: { $0.app == old.app && $0.appFolder == old.appFolder })
            else { continue }
            rows[index].account = new
            rows[index].isOpen = open.contains(new.id)
            guard new.id != old.id else { continue }
            if highlighted == old.id { highlighted = new.id }
            if let preselection, preselection.account == old.id {
                self.preselection = Preselection(account: new.id, reason: preselection.reason)
            }
        }
    }

    /// A saved answer always means the app, so the terminal can't be chosen together with it.
    public var canOpenTerminal: Bool { terminalName != nil && !remembers }

    public func openTerminal(_ row: Row) {
        if canOpenTerminal { answer(.terminal(row.id)) }
    }

    public func acceptsKeys(at time: ContinuousClock.Instant = .now) -> Bool {
        shownAt.map { time >= $0 + Self.quietTime } ?? false
    }

    /// The first answer counts. A second click can't send the link again.
    public func answer(_ answer: Answer) {
        let handler = onAnswer
        onAnswer = nil
        handler?(answer)
    }

    public func press(_ key: Key, at time: ContinuousClock.Instant = .now) {
        guard acceptsKeys(at: time) else { return }
        switch key {
        case .up: move(by: -1)
        case .down: move(by: 1)
        case .accept: if let highlighted { answer(.account(highlighted)) }
        case .terminal: if canOpenTerminal, let highlighted { answer(.terminal(highlighted)) }
        case .cancel: answer(.cancel)
        case .number(let number):
            if rows.indices.contains(number - 1) { answer(.account(rows[number - 1].id)) }
        }
    }

    private func move(by step: Int) {
        guard !rows.isEmpty else { return }
        guard let current = rows.firstIndex(where: { $0.id == highlighted }) else {
            highlighted = step > 0 ? rows.first?.id : rows.last?.id
            return
        }
        highlighted = rows[min(max(current + step, 0), rows.count - 1)].id
    }
}

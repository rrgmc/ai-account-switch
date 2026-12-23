import Observation

/// The content of the link chooser, and what each key does.
@MainActor @Observable
public final class ChooserModel {
    public struct Row: Identifiable, Equatable, Sendable {
        public let account: Account
        public let isOpen: Bool
        public var id: AccountID { account.id }

        public init(account: Account, isOpen: Bool) {
            self.account = account
            self.isOpen = isOpen
        }
    }

    public enum Key: Equatable, Sendable {
        case up, down, accept, cancel
        case number(Int)
    }

    public enum Answer: Equatable, Sendable {
        case account(AccountID)
        case cancel
    }

    /// How long the keyboard is ignored after the window appears. A Return typed in another app
    /// must not send the link.
    public static let quietTime: Duration = .milliseconds(600)

    public let title: String
    public let notice: String?
    public let rows: [Row]
    public let preselection: Preselection?
    public private(set) var highlighted: AccountID?
    /// How many other links wait for an answer.
    public var waiting = 0

    private let isLink: Bool

    @ObservationIgnored private var shownAt: ContinuousClock.Instant?
    @ObservationIgnored private var onAnswer: ((Answer) -> Void)?

    public init(
        question: Question, accounts: [Account], open: Set<AccountID>, onAnswer: @escaping (Answer) -> Void
    ) {
        title = question.kind?.purpose ?? "Open an account"
        isLink = question.kind != nil
        notice = question.notice.map { notice in
            switch notice {
            case .unknownAccount:
                return "This Mac has no account with the ID in the link."
            case .otherApp(let named):
                let name = accounts.first { $0.id == named }?.name ?? named.text
                return "The link names \(name), which belongs to another app."
            }
        }
        let choices = question.accounts.compactMap { id in accounts.first { $0.id == id } }
        rows = (choices.filter { open.contains($0.id) } + choices.filter { !open.contains($0.id) })
            .map { Row(account: $0, isOpen: open.contains($0.id)) }
        preselection = question.preselection
        highlighted = question.preselection?.account
        self.onAnswer = onAnswer
    }

    /// The window calls this when it appears.
    public func shown(at time: ContinuousClock.Instant = .now) { shownAt = time }

    public func state(of row: Row) -> String {
        if row.isOpen { return "Open" }
        return isLink ? "Closed, opens first" : "Closed"
    }

    /// Why this account is preselected, or nil for the other accounts.
    public func reason(for row: Row) -> String? {
        guard let preselection, preselection.account == row.id else { return nil }
        switch preselection.reason {
        case .namedByLink: return "Named by the link"
        }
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

/// Remembers which account was in front when a browser came forward. That account probably started
/// the sign-in that the browser finishes. This is a guess, so it only preselects.
public struct BrowserMemory: Sendable {
    public static let lifetime: Duration = .seconds(15 * 60)

    private var account: AccountID?
    private var time: ContinuousClock.Instant?

    public init() {}

    public mutating func browserCameForward(after account: AccountID, at time: ContinuousClock.Instant) {
        self.account = account
        self.time = time
    }

    public func account(at now: ContinuousClock.Instant) -> AccountID? {
        guard let time, now < time + Self.lifetime else { return nil }
        return account
    }

    mutating func changeID(from old: AccountID, to new: AccountID) {
        if account == old { account = new }
    }

    mutating func remove(_ id: AccountID) {
        if account == id { account = nil }
    }
}

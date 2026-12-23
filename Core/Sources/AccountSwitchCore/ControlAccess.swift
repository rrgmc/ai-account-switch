import Observation

/// Whether macOS lets us give links to the accounts. One answer counts for every copy of an app.
@MainActor @Observable
public final class ControlAccess {
    public enum Status: Equatable, Sendable {
        case granted, denied, notAsked
        /// macOS answers only while an account is open.
        case noOpenAccount
    }

    public private(set) var status = Status.noOpenAccount
    public private(set) var isAsking = false

    @ObservationIgnored private let directory: AccountDirectory
    @ObservationIgnored private let runtime: any AccountRuntime

    public init(directory: AccountDirectory, runtime: any AccountRuntime) {
        self.directory = directory
        self.runtime = runtime
    }

    /// Never makes macOS ask.
    public func check() async { await update(ask: false) }

    /// Makes macOS ask. Call this only when the user has clicked for it.
    public func ask() async {
        guard !isAsking else { return }
        isAsking = true
        await update(ask: true)
        isAsking = false
    }

    private func update(ask: Bool) async {
        directory.refresh()
        guard let process = directory.openAccounts.values.first else { return status = .noOpenAccount }
        status = switch await runtime.permission(for: process, ask: ask) {
        case .granted: .granted
        case .denied: .denied
        case .notAsked: .notAsked
        }
    }
}

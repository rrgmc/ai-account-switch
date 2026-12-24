import Observation

/// Whether macOS lets us give links to the accounts of one app. One answer counts for every copy of it.
@MainActor @Observable
public final class ControlAccess {
    public enum Status: Equatable, Sendable {
        case granted, denied, notAsked
        /// macOS answers only while an account is open.
        case noOpenAccount
    }

    public private(set) var status = Status.noOpenAccount
    public private(set) var isAsking = false

    public let app: SupportedApp
    @ObservationIgnored private let directory: AccountDirectory
    @ObservationIgnored private let runtime: any AccountRuntime

    public init(app: SupportedApp, directory: AccountDirectory, runtime: any AccountRuntime) {
        self.app = app
        self.directory = directory
        self.runtime = runtime
    }

    public var hasAccounts: Bool { !directory.accounts(of: app).isEmpty }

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
        let accounts = directory.accounts(of: app)
        guard let process = accounts.lazy.compactMap({ self.directory.openAccounts[$0.id] }).first else { return status = .noOpenAccount }
        status = switch await runtime.permission(for: process, ask: ask) {
        case .granted: .granted
        case .denied: .denied
        case .notAsked: .notAsked
        }
    }
}

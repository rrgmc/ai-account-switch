import Observation

/// The part of macOS that starts our app at login.
@MainActor
public protocol LoginItem: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
}

public enum LoginItemStatus: Equatable, Sendable {
    case on, off
    /// The user turned it off in System Settings, and only the user can turn it on there.
    case needsApproval
}

@MainActor @Observable
public final class StartAtLogin {
    public private(set) var status: LoginItemStatus
    public private(set) var hasFailed = false

    @ObservationIgnored private let item: any LoginItem
    @ObservationIgnored private let log: (String) -> Void

    public init(item: any LoginItem, log: @escaping (String) -> Void = { _ in }) {
        self.item = item
        self.log = log
        status = item.status
    }

    /// Call this when a window with this setting appears. System Settings can change it too.
    public func check() {
        if status != item.status { status = item.status }
    }

    public func set(_ isOn: Bool) {
        hasFailed = false
        do {
            if isOn { try item.register() } else { try item.unregister() }
        } catch {
            // macOS also reports an error when the user has to approve it first.
            hasFailed = item.status != .needsApproval
            log("Changing start at login failed")
        }
        check()
    }
}

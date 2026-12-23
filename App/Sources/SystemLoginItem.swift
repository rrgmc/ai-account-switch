import AccountSwitchCore
import ServiceManagement

/// Starts our app at login. Only `AppEnvironment.live` may use this.
@MainActor
final class SystemLoginItem: LoginItem {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound: .off
        @unknown default: .off
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Plays the part of macOS in the demo.
@MainActor
final class InventedLoginItem: LoginItem {
    var status = LoginItemStatus.off
    func register() throws { status = .on }
    func unregister() throws { status = .off }
}

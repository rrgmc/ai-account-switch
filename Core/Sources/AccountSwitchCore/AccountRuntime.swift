/// A running process of a supported app.
public struct ObservedProcess: Equatable, Sendable {
    /// The ID of an entry in the table of supported apps.
    public var app: String
    public var pid: Int32
    public var appPath: String
    /// Nil when macOS doesn't let us read the process.
    public var details: ProcessDetails?

    public init(app: String, pid: Int32, appPath: String, details: ProcessDetails?) {
        self.app = app
        self.pid = pid
        self.appPath = appPath
        self.details = details
    }
}

public enum ControlPermission: Sendable, Equatable {
    case granted
    case denied
    /// macOS would ask the user.
    case notAsked
}

/// Why a link wasn't delivered. The cases carry no text from the system, because an error from
/// macOS could contain the link.
public enum DeliveryFailure: Error, Equatable, Sendable {
    case appMissing
    case didNotOpen
    case notReady
    case notRunning
    case permissionDenied
    /// An app with the wrong folders is still running.
    case didNotQuit
    /// The number that macOS gave for the failure.
    case notSent(Int)
}

/// The part of the system that runs the accounts. The app has one for real processes and one with
/// invented accounts.
@MainActor
public protocol AccountRuntime: AnyObject {
    /// Called when an app starts, stops or comes forward.
    var onChange: (() -> Void)? { get set }

    /// Called when a browser comes forward, with the process that was in front before it.
    var onBrowserForward: ((Int32) -> Void)? { get set }

    /// Every process of the supported apps, read again on each call.
    func processes() -> [ObservedProcess]

    /// The process in front. While our own app is in front, the one before it.
    var frontProcess: Int32? { get }

    /// The app in front is neither a browser nor a supported app. A link that arrives then was probably
    /// opened there, and doesn't finish something in a browser.
    var isOtherAppInFront: Bool { get }

    /// Opens a new process of the app at `appPath`, even when another one is running.
    func open(_ appPath: String, app: SupportedApp, settings: LaunchSettings) async throws(DeliveryFailure)

    /// Returns when a process that was just opened can receive a link.
    func waitUntilReady(_ process: ProcessIdentity) async throws(DeliveryFailure)

    /// Returns when a process that was just opened can receive another link. Before its window exists,
    /// Claude keeps only one.
    func waitUntilSettled(_ process: ProcessIdentity) async

    /// Says whether macOS lets us control the process. With `ask`, macOS may ask the user.
    func permission(for process: ProcessIdentity, ask: Bool) async -> ControlPermission

    /// Sends the link to this process and to no other.
    func send(_ link: RawLink, to process: ProcessIdentity) throws(DeliveryFailure)

    func bringForward(_ process: ProcessIdentity)
    /// Quits it as the user would, never by force.
    func quit(_ process: ProcessIdentity)

    /// Quits it in the same way, and waits. False when it still runs after a while.
    func stop(_ process: ProcessIdentity) async -> Bool
}

extension AccountRuntime {
    public var isOtherAppInFront: Bool { false }
    public func waitUntilSettled(_ process: ProcessIdentity) async {}
}

import Foundation
import Observation

/// An app that can receive links.
public struct LinkApp: Codable, Equatable, Sendable {
    public var bundleID: String
    public var path: String

    public init(bundleID: String, path: String) {
        self.bundleID = bundleID
        self.path = path
    }

    /// "Claude Work" for `/Applications/Claude Work.app`.
    public var name: String {
        let name = (path as NSString).lastPathComponent
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private enum CodingKeys: String, CodingKey {
        case bundleID = "bundle_id"
        case path
    }
}

/// The part of the system that knows which app receives the links of a scheme.
@MainActor
public protocol DefaultAppSystem: AnyObject {
    /// Called when an app starts, with its bundle ID.
    var onAppStart: ((String) -> Void)? { get set }
    /// Called when the default app could have changed.
    var onActivity: (() -> Void)? { get set }

    /// Our own app.
    var ownApp: LinkApp { get }

    /// Whether our own app declares the scheme. macOS sends us its links only then.
    func canReceive(_ scheme: String) -> Bool

    func defaultApp(for scheme: String) -> LinkApp?

    /// Returns when macOS has answered. Read `defaultApp` to learn whether it worked.
    func setDefaultApp(_ app: LinkApp, for scheme: String) async

    /// The app at this path, when there is one.
    func app(at path: String) -> LinkApp?
    /// An app with this bundle ID, wherever it is.
    func app(bundleID: String) -> LinkApp?

    func wait(_ time: Duration) async
}

/// Receives the links of one supported app, and returns them to the app that had them before.
///
/// Several apps can want the links. We take them when the user asks, when we start, and for a short
/// time after each start of the app. At all other times we only tell the user, so two apps never take
/// the links from each other in a loop.
@MainActor @Observable
public final class LinkReceiver {
    public enum Status: Equatable, Sendable {
        /// This build doesn't declare the scheme.
        case unavailable
        case off
        case receiving
        /// The app started a moment ago and took the links. We take them again soon.
        case regaining
        /// Nil when no app receives the links.
        case taken(by: LinkApp?)
        /// macOS didn't give us the links.
        case refused
        /// We couldn't remember the previous app, so we didn't take the links.
        case notSaved
        /// It is turned off, but macOS still sends us the links.
        case notReturned
    }

    /// When we look after a start of the app, counted from the look before.
    static let regainDelays: [Duration] = [.seconds(6), .seconds(9)]

    public private(set) var status = Status.off
    /// The app that receives the links now.
    public private(set) var currentApp: LinkApp?

    public let app: SupportedApp
    @ObservationIgnored private let catalog: AppCatalog
    @ObservationIgnored private let system: any DefaultAppSystem
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let log: (String) -> Void
    /// The last change of the default app. Changes never overlap.
    @ObservationIgnored private var lastChange: Task<Void, Never>?
    /// How many changes aren't finished.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var regaining: Task<Void, Never>?
    @ObservationIgnored private var wasRefused = false
    @ObservationIgnored private var wasNotSaved = false
    /// Before our first step, another app having the links is no news.
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var isStopped = false

    public init(
        app: SupportedApp, catalog: AppCatalog, system: any DefaultAppSystem, settings: SettingsStore,
        log: @escaping (String) -> Void = { _ in }
    ) {
        self.app = app
        self.catalog = catalog
        self.system = system
        self.settings = settings
        self.log = log
        system.onAppStart = { [weak self] in self?.appStarted(bundleID: $0) }
        system.onActivity = { [weak self] in self?.check() }
        check()
    }

    private var saved: LinkReceiving { settings.value.links[app.id] ?? LinkReceiving() }

    public var isOn: Bool { saved.isOn }
    /// We have to return the links before our app quits.
    public var isHolding: Bool { saved.isHolding }

    /// The app that gets the links when the user turns this off, or quits.
    public var nextApp: LinkApp? {
        if !isHolding, let currentApp, !isOurs(currentApp) { return currentApp }
        return appToReturnTo
    }

    /// Something that only the user can solve.
    public var needsUser: Bool {
        switch status {
        case .unavailable, .off, .receiving, .regaining: false
        case .taken, .refused, .notSaved, .notReturned: true
        }
    }

    // MARK: Entry points

    /// Call this once, when our app has started.
    public func start() async {
        await change {
            if self.isOn {
                await self.take()
            } else if self.isHolding {
                // We stopped before we could return the links.
                await self.giveBack()
            }
        }
    }

    /// Also takes the links from an app that took them from us.
    public func turnOn() async {
        await change { await self.take() }
    }

    public func turnOff() async {
        await change {
            self.regaining?.cancel()
            self.regaining = nil
            self.wasNotSaved = false
            self.save(keepsUnsaved: true) { $0.isOn = false }
            await self.giveBack()
        }
    }

    /// Returns the links because our app quits. The next start takes them again.
    public func stop() async {
        isStopped = true
        regaining?.cancel()
        await change { await self.giveBack() }
    }

    /// Reads which app receives the links now. This never changes anything.
    public func check() {
        let current = system.defaultApp(for: app.scheme)
        if current != currentApp { currentApp = current }
        let isOurs = current.map(isOurs) ?? false
        // While we change the default app, what we read is only a step on the way.
        guard changes == 0, !isStopped else { return }
        if isOurs { wasRefused = false }

        let new: Status
        if !system.canReceive(app.scheme) {
            new = .unavailable
        } else if wasNotSaved {
            new = .notSaved
        } else if !isOn {
            new = isHolding && isOurs ? .notReturned : .off
        } else if isOurs {
            new = .receiving
        } else if !hasStarted {
            new = .off
        } else if regaining != nil, isItself(current) {
            new = .regaining
        } else if wasRefused {
            new = .refused
        } else {
            new = .taken(by: current)
        }
        guard new != status else { return }
        status = new
        log("Links of \(app.name): \(new.logText)")
    }

    // MARK: Steps

    private func change(_ step: @escaping @MainActor () async -> Void) async {
        let previous = lastChange
        changes += 1
        hasStarted = true
        let task = Task {
            await previous?.value
            await step()
            self.changes -= 1
            self.check()
        }
        lastChange = task
        await task.value
    }

    private func take() async {
        guard system.canReceive(app.scheme), !isStopped else { return }
        let current = system.defaultApp(for: app.scheme)
        let previous = appToRemember(current)
        // Save this first. After a crash, the next start must know the previous app.
        wasNotSaved = !save {
            $0.isOn = true
            $0.isHolding = true
            $0.previousApp = previous
        }
        guard !wasNotSaved else { return }
        await takeNow(from: current)
        wasRefused = !receivesNow
    }

    private func takeNow(from current: LinkApp?) async {
        guard current.map(isOurs) != true else { return }
        await system.setDefaultApp(system.ownApp, for: app.scheme)
    }

    private func giveBack() async {
        // The links can belong to another build of our app, which declares the scheme.
        guard system.canReceive(app.scheme) else { return }
        if receivesNow {
            guard let next = appToReturnTo else {
                log("No app is left that could receive the links")
                return
            }
            await system.setDefaultApp(next, for: app.scheme)
            guard !receivesNow else {
                log("macOS didn't return the links")
                return
            }
        }
        save {
            $0.isHolding = false
            $0.previousApp = nil
        }
    }

    private func appStarted(bundleID: String) {
        guard bundleID == app.bundleID, isOn, !isStopped else { return check() }
        // Another app has the links. The user decides about that.
        if case .taken(let other) = status, !isItself(other) { return check() }
        regaining?.cancel()
        regaining = Task {
            for delay in Self.regainDelays {
                await system.wait(delay)
                guard !Task.isCancelled else { return }
                await change {
                    let current = self.system.defaultApp(for: self.app.scheme)
                    if self.isOn, !self.isStopped, self.isItself(current) { await self.takeNow(from: current) }
                }
                guard !Task.isCancelled else { return }
            }
            regaining = nil
            check()
        }
        check()
    }

    // MARK: Which app

    private var receivesNow: Bool { system.defaultApp(for: app.scheme).map(isOurs) ?? false }

    /// macOS knows a default app by its bundle ID, so any copy of our app counts.
    private func isOurs(_ other: LinkApp) -> Bool { other.bundleID == system.ownApp.bundleID }
    private func isItself(_ other: LinkApp?) -> Bool { other?.bundleID == app.bundleID }

    /// The app to return the links to, when we take them from `current`.
    private func appToRemember(_ current: LinkApp?) -> LinkApp? {
        let links = saved
        let previous = links.previousApp.flatMap { isOurs($0) ? nil : $0 }
        guard let current, !isOurs(current) else { return previous }
        // The app takes the links by itself. While we hold them, that doesn't change who had them before.
        if links.isHolding, let previous, isItself(current) { return previous }
        return current
    }

    /// The previous app, at a new place when it moved. Otherwise the original app.
    private var appToReturnTo: LinkApp? {
        if let saved = saved.previousApp, !isOurs(saved) {
            if let same = system.app(at: saved.path), same.bundleID == saved.bundleID { return same }
            if let moved = system.app(bundleID: saved.bundleID), moved.bundleID == saved.bundleID { return moved }
        }
        for path in catalog.originalPaths(of: app) {
            if let original = system.app(at: path), original.bundleID == app.bundleID { return original }
        }
        return nil
    }

    /// False when it can't be saved.
    @discardableResult
    private func save(keepsUnsaved: Bool = false, _ change: (inout LinkReceiving) -> Void) -> Bool {
        do {
            try settings.update(keepsUnsaved: keepsUnsaved) { change(&$0.links[app.id, default: LinkReceiving()]) }
            return true
        } catch {
            log("The settings can't be saved")
            return false
        }
    }
}

extension LinkReceiver.Status {
    fileprivate var logText: String {
        switch self {
        case .unavailable: "this build can't receive them"
        case .off: "off"
        case .receiving: "received here"
        case .regaining: "taken by a start of the app"
        case .taken: "taken by another app"
        case .refused: "macOS refused"
        case .notSaved: "not taken, because the settings can't be saved"
        case .notReturned: "not returned"
        }
    }
}

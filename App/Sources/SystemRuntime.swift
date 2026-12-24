import AccountSwitchCore
import AppKit

/// Finds, opens and controls the real processes of the apps in its catalog, and no others.
@MainActor
final class SystemRuntime: AccountRuntime {
    var onChange: (() -> Void)?
    var onBrowserForward: ((Int32) -> Void)?

    private let catalog: AppCatalog
    private let readiness: any ReadinessCheck
    /// When the processes that we opened could receive their first link.
    private var readyTimes: [ProcessIdentity: ContinuousClock.Instant] = [:]
    private let mayAskForPermission: Bool
    private var lastFront: NSRunningApplication?
    /// Apps that are starting. `NSWorkspace` can list them a moment later.
    private var starting: [NSRunningApplication] = []
    /// How long an app may take to quit.
    private static let quitLimit: Duration = .seconds(15)

    init(catalog: AppCatalog, readiness: any ReadinessCheck, mayAskForPermission: Bool) {
        self.catalog = catalog
        self.readiness = readiness
        self.mayAskForPermission = mayAskForPermission
        lastFront = NSWorkspace.shared.frontmostApplication

        let center = NSWorkspace.shared.notificationCenter
        for name in [
            // This comes first, and a wrong start is then visible for a shorter time.
            NSWorkspace.willLaunchApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification,
        ] {
            center.addObserver(self, selector: #selector(appChanged), name: name, object: nil)
        }
    }

    @objc private func appChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        if notification.name == NSWorkspace.didActivateApplicationNotification {
            guard app != .current else { return }
            let previous = lastFront
            lastFront = app
            let wasSupported = previous.flatMap(supportedApp) != nil
            if supportedApp(app) != nil || wasSupported { onChange?() }
            if wasSupported, let previous, isBrowser(app) { onBrowserForward?(previous.processIdentifier) }
        } else if supportedApp(app) != nil {
            if notification.name == NSWorkspace.willLaunchApplicationNotification { starting.append(app) }
            onChange?()
        }
    }

    private func supportedApp(_ app: NSRunningApplication) -> SupportedApp? {
        app.bundleIdentifier.flatMap(catalog.app(bundleID:))
    }

    /// The default browser can be an app that opens another browser, so any app that opens `https`
    /// links counts.
    private func isBrowser(_ app: NSRunningApplication) -> Bool {
        guard supportedApp(app) == nil, let id = app.bundleIdentifier, let link = URL(string: "https://example.com")
        else { return false }
        return NSWorkspace.shared.urlsForApplications(toOpen: link).contains { Bundle(url: $0)?.bundleIdentifier == id }
    }

    var frontProcess: Int32? { lastFront?.processIdentifier }
    var isOtherAppInFront: Bool { lastFront.map { supportedApp($0) == nil && !isBrowser($0) } ?? false }

    func processes() -> [ObservedProcess] {
        let running = NSWorkspace.shared.runningApplications
        starting.removeAll { $0.isTerminated || running.contains($0) }
        return (running + starting).compactMap { app in
            guard !app.isTerminated, let supported = supportedApp(app), let path = app.bundleURL?.path else {
                return nil
            }
            let pid = app.processIdentifier
            return ObservedProcess(
                app: supported.id, pid: pid, appPath: path, details: ProcessDetails.read(pid: pid))
        }
    }

    func open(_ appPath: String, app: SupportedApp, settings: LaunchSettings) async throws(DeliveryFailure) {
        let url = URL(filePath: appPath)
        guard catalog.apps.contains(app), Bundle(url: url)?.bundleIdentifier == app.bundleID else {
            throw .appMissing
        }
        let configuration = NSWorkspace.OpenConfiguration()
        // Without this, macOS brings forward whichever copy is already running.
        configuration.createsNewApplicationInstance = true
        configuration.addsToRecentItems = false
        configuration.arguments = settings.arguments
        configuration.environment = settings.environment
        do {
            starting.append(try await NSWorkspace.shared.openApplication(at: url, configuration: configuration))
        } catch {
            Log.write("Opening an app failed: \((error as NSError).code)")
            throw .didNotOpen
        }
    }

    func waitUntilReady(_ process: ProcessIdentity) async throws(DeliveryFailure) {
        guard let app = NSRunningApplication(processIdentifier: process.pid) else { throw .notRunning }
        let start = ContinuousClock.now
        guard await readiness.waitUntilReady(app) else { throw app.isTerminated ? .notRunning : .notReady }
        readyTimes[process] = .now
        Log.write("Ready after \(ContinuousClock.now - start)")
    }

    func waitUntilSettled(_ process: ProcessIdentity) async {
        guard let ready = readyTimes[process] else { return }
        try? await Task.sleep(until: ready + readiness.timeBetweenLinks, clock: .continuous)
    }

    func permission(for process: ProcessIdentity, ask: Bool) async -> ControlPermission {
        guard !ask || mayAskForPermission else {
            Log.write("macOS would ask for permission here, and the demo doesn't")
            return .denied
        }
        let pid = process.pid
        // This call returns only when the user has answered.
        let status = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let target = NSAppleEventDescriptor(processIdentifier: pid)
                continuation.resume(returning: AEDeterminePermissionToAutomateTarget(
                    target.aeDesc, AEEventClass(kInternetEventClass), AEEventID(kAEGetURL), ask))
            }
        }
        switch Int(status) {
        case errAEEventNotPermitted: return .denied
        case errAEEventWouldRequireUserConsent: return .notAsked
        case 0: return .granted
        default:
            // Such as a process that has stopped. The check before sending reports that.
            Log.write("Checking the permission gave \(status)")
            return .granted
        }
    }

    func send(_ link: RawLink, to process: ProcessIdentity) throws(DeliveryFailure) {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: process.pid),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: link.text), forKeyword: AEKeyword(keyDirectObject))
        do {
            _ = try event.sendEvent(options: [.noReply, .neverInteract], timeout: 5)
        } catch {
            // Keep only the number, because the error could describe the event.
            throw .notSent((error as NSError).code)
        }
    }

    func bringForward(_ process: ProcessIdentity) {
        guard let app = NSRunningApplication(processIdentifier: process.pid) else { return }
        app.unhide()
        // Only the active app can pass the focus on. Our windows don't activate our app by themselves.
        if !NSApp.isActive { NSApp.activate() }
        NSApp.yieldActivation(to: app)
        let accepted = app.activate(from: .current, options: [])
        Log.write("Bringing the account forward was \(accepted ? "accepted" : "refused")")
    }

    func quit(_ process: ProcessIdentity) { _ = askToQuit(process) }

    func stop(_ process: ProcessIdentity) async -> Bool {
        let start = ContinuousClock.now
        var hasAsked = false
        while isRunning(process) {
            guard ContinuousClock.now < start + Self.quitLimit else { return false }
            // An app that is only just starting can't be asked yet.
            if !hasAsked { hasAsked = askToQuit(process) }
            try? await Task.sleep(for: .milliseconds(30))
        }
        Log.write("The app stopped after \(ContinuousClock.now - start)")
        return true
    }

    private func askToQuit(_ process: ProcessIdentity) -> Bool {
        guard isRunning(process), let app = NSRunningApplication(processIdentifier: process.pid),
              supportedApp(app) != nil
        else { return false }
        return app.terminate()
    }

    /// macOS reuses process IDs.
    private func isRunning(_ process: ProcessIdentity) -> Bool {
        ProcessDetails.startTime(of: process.pid) == process.started
    }
}

/// Says when an app that was just opened can receive a link.
@MainActor
protocol ReadinessCheck {
    /// The time from the first link, at the earliest, until the app can receive another one.
    var timeBetweenLinks: Duration { get }

    /// False when the app stopped, or took too long.
    func waitUntilReady(_ app: NSRunningApplication) async -> Bool
}

/// Waits until macOS reports that the app has started, and then a short time to be safe. Claude listens
/// for links before that, and keeps a link until its page is ready.
struct LaunchThenSettle: ReadinessCheck {
    var settleTime: Duration = .milliseconds(500)
    var timeBetweenLinks: Duration = .milliseconds(2500)
    var limit: Duration = .seconds(30)

    func waitUntilReady(_ app: NSRunningApplication) async -> Bool {
        let end = ContinuousClock.now + limit
        while !app.isFinishedLaunching {
            guard !app.isTerminated, ContinuousClock.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? await Task.sleep(for: settleTime)
        return !app.isTerminated
    }
}

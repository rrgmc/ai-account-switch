import AccountSwitchCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var options: LaunchOptions?
    private var coordinator: LinkCoordinator?
    private var directory: AccountDirectory?
    private var presenter: WindowPresenter?
    private var statusItem: StatusItemController?
    private var receivers: [LinkReceiver] = []
    private var settings: SettingsWindowController?
    private var environment: AppEnvironment?
    private var opener: AccountOpener?
    private var corrector: StartCorrector?
    private var manager: AccountManager?
    private var setup: SetupWindowController?
    private var isStartedByLink = false
    private var hasFinishedLaunching = false
    private var lastLink: ContinuousClock.Instant?
    private var lastActivation: ContinuousClock.Instant?

    // A link that starts the app arrives before `applicationDidFinishLaunching`.
    func applicationWillFinishLaunching(_ notification: Notification) {
        do {
            let options = try LaunchOptions(
                arguments: Array(CommandLine.arguments.dropFirst()), demoByDefault: Self.isDebugBuild,
                realFolder: AppEnvironment.realFolder, temporaryFolder: URL.temporaryDirectory)
            let environment = try options.demo.map(AppEnvironment.demo) ?? .live()
            for name in LaunchSettings.variablesToRemove(
                from: ProcessInfo.processInfo.environment, catalog: environment.catalog) { unsetenv(name) }
            self.options = options
            start(environment, options)
        } catch {
            FileHandle.standardError.write(Data("Can't start with these options: \(error)\n".utf8))
            exit(64)
        }
    }

    /// A link can start a Debug build that macOS has registered. It must not touch the real accounts.
    private static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    private func start(_ environment: AppEnvironment, _ options: LaunchOptions) {
        let directory = AccountDirectory(
            catalog: environment.catalog, runtime: environment.runtime, folder: environment.folder, log: Log.write)
        let opener = AccountOpener(directory: directory, runtime: environment.runtime)
        let corrector = StartCorrector(directory: directory, opener: opener, log: Log.write)
        let manager = AccountManager(
            directory: directory, runtime: environment.runtime, copies: environment.copies, opener: opener,
            log: Log.write)
        let coordinator = LinkCoordinator(
            directory: directory, runtime: environment.runtime, opener: opener, corrector: corrector, log: Log.write)
        let presenter = WindowPresenter(
            directory: directory, isDemo: environment.isDemo, automaticChoice: options.demo?.choice)
        coordinator.presenter = presenter
        corrector.presenter = presenter
        manager.presenter = presenter
        environment.runtime.onChange = { [weak self] in self?.processesChanged() }
        environment.runtime.onBrowserForward = { [weak directory] in directory?.browserCameForward(after: $0) }
        receivers = environment.catalog.apps.compactMap { app in
            environment.defaultApps[app.id].map {
                LinkReceiver(
                    app: app, catalog: environment.catalog, system: $0, settings: directory.settings, log: Log.write)
            }
        }
        directory.refresh()
        self.directory = directory
        self.coordinator = coordinator
        self.presenter = presenter
        self.environment = environment
        self.opener = opener
        self.corrector = corrector
        self.manager = manager

        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(receive(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        Log.write(environment.isDemo ? "Started in demo mode" : "Started")
    }

    private func processesChanged() {
        directory?.refresh()
        coordinator?.accountsChanged()
        // Before we have started, there is nowhere to show what happens.
        guard hasFinishedLaunching else { return }
        corrector?.check()
        manager?.accountsChanged()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let environment, let directory, let coordinator, let corrector, let manager else { return }
        if let folder = options?.demo?.renderFolder {
            Task {
                do {
                    try await WindowRenderer(folder: folder).renderAll()
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("Rendering failed: \(error)\n".utf8))
                    exit(1)
                }
            }
            return
        }
        let isDemo = environment.isDemo, demo = options?.demo
        // Only a release has the address of the real manifest in its Info.plist.
        let released = (Bundle.main.object(forInfoDictionaryKey: "UpdateManifestURL") as? String).flatMap(URL.init)
        let updates = Updates(
            manifest: isDemo ? demo?.updateManifest : released, currentVersion: Bundle.main.version,
            settings: directory.settings, log: Log.write)
        let general = GeneralSettings(
            login: StartAtLogin(item: environment.loginItem, log: Log.write),
            controls: environment.catalog.apps.map {
                ControlAccess(app: $0, directory: directory, runtime: environment.runtime)
            },
            updates: updates)
        let links = LinksOverview(directory: directory, receivers: receivers)
        let setup = SetupWindowController(directory: directory, links: links, general: general, isDemo: isDemo)
        let settings = SettingsWindowController(
            directory: directory, links: links, manager: manager, general: general, isDemo: isDemo,
            actions: AccountsPage.Actions(
                changed: {
                    coordinator.accountsChanged()
                    manager.appearanceChanged()
                },
                open: coordinator.show),
            showSetup: setup.show)
        self.settings = settings
        self.setup = setup
        statusItem = StatusItemController(
            directory: directory, coordinator: coordinator, links: links, corrector: corrector,
            settings: settings, setup: setup, updates: updates, isDemo: isDemo)
        NSApp.mainMenu = .forWindows
        hasFinishedLaunching = true
        processesChanged()
        for receiver in receivers { Task { await receiver.start() } }
        Task { await updates.run() }
        if demo?.makesCopies == true {
            Task { for account in directory.accounts { await manager.giveCopy(to: account.id) } }
        }
        if let page = demo?.settingsPage { settings.show(page: .init(page)) }
        // The demo shows the setup only when it is asked to, so that it doesn't cover the other windows.
        let isSetUp = isDemo ? demo?.showsSetup != true : directory.settings.value.isSetUp
        if SetupModel.isNeeded(isSetUp: isSetUp, startedByLink: isStartedByLink) { setup.show() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Log.write("Quitting")
        coordinator?.stop()
        corrector?.stop()
        // A copy or a correction that has begun is finished, and the links are returned. None of this may
        // keep us from quitting for long.
        var hasReplied = false
        func reply() {
            guard !hasReplied else { return }
            hasReplied = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        Task {
            await opener?.finish()
            await manager?.stop()
            for receiver in receivers where receiver.isHolding { await receiver.stop() }
            reply()
        }
        Task {
            try? await Task.sleep(for: .seconds(5))
            reply()
        }
        return .terminateLater
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        lastActivation = .now
        NSWindow.stopFloating()
        keepWindowsBehind()
    }

    /// macOS makes our app active for a link, and brings the setup or the settings forward with it.
    /// Puts them behind the app that the user came from.
    private func keepWindowsBehind() {
        guard let lastLink, let lastActivation, let previous = environment?.runtime.frontProcess,
              lastLink.duration(to: lastActivation) < .seconds(1), lastActivation.duration(to: lastLink) < .seconds(1)
        else { return }
        self.lastLink = nil
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let front = (windows as? [[String: Any]])?.first {
            $0[kCGWindowOwnerPID as String] as? Int32 == previous && $0[kCGWindowLayer as String] as? Int == 0
        }
        guard let number = front?[kCGWindowNumber as String] as? Int else { return }
        for window in NSApp.windows where window.isVisible && window.level == .normal {
            window.order(.below, relativeTo: number)
        }
    }

    /// `application(_:open:)` gives parsed URLs. This gives the text of the link.
    @objc private func receive(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue else { return }
        if !hasFinishedLaunching { isStartedByLink = true }
        lastLink = .now
        keepWindowsBehind()
        coordinator?.receive(RawLink(text))
    }
}

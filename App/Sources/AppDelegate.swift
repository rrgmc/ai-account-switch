import AccountSwitchCore
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var options: LaunchOptions?
    private var coordinator: LinkCoordinator?
    private var directory: AccountDirectory?
    private var presenter: WindowPresenter?
    private var statusItem: StatusItemController?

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
        let coordinator = LinkCoordinator(directory: directory, runtime: environment.runtime, log: Log.write)
        let presenter = WindowPresenter(
            directory: directory, isDemo: environment.isDemo, automaticChoice: options.demo?.choice)
        coordinator.presenter = presenter
        environment.runtime.onChange = { [weak directory] in directory?.refresh() }
        directory.refresh()
        self.directory = directory
        self.coordinator = coordinator
        self.presenter = presenter

        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(receive(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        Log.write(environment.isDemo ? "Started in demo mode" : "Started")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let directory, let coordinator else { return }
        if let folder = options?.demo?.renderFolder {
            do {
                try WindowRenderer(folder: folder).renderAll()
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Rendering failed: \(error)\n".utf8))
                exit(1)
            }
        }
        statusItem = StatusItemController(
            directory: directory, coordinator: coordinator, isDemo: options?.demo != nil)
    }

    /// `application(_:open:)` gives parsed URLs. This gives the text of the link.
    @objc private func receive(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue else { return }
        coordinator?.receive(RawLink(text))
    }
}

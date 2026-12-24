/// Opens accounts. A link, a click and a correction can wait for the same start.
@MainActor
public final class AccountOpener {
    struct Start {
        let opened: Task<ProcessIdentity, any Error>
        let ready: Task<ProcessIdentity, any Error>
    }

    /// Runs before an account opens, while nothing runs from its copy.
    var prepare: ((Account) async -> Void)?

    private let directory: AccountDirectory
    private let runtime: any AccountRuntime
    private var starts: [Account.Key: Start] = [:]
    /// The wrong processes that we are quitting.
    private var quitting: [Task<ProcessIdentity, any Error>] = []

    public init(directory: AccountDirectory, runtime: any AccountRuntime) {
        self.directory = directory
        self.runtime = runtime
    }

    func isStarting(_ account: Account) -> Bool { starts[account.key] != nil }

    /// Finds the account by its folder, because its ID can change while a link waits.
    func openProcess(of account: Account) -> ProcessIdentity? {
        directory.current(account).flatMap { directory.openAccounts[$0.id] }
    }

    /// With `wrong`, this first quits that process, which runs from the account's copy without the
    /// account's folder.
    func start(_ account: Account, replacing wrong: ProcessIdentity? = nil) -> Start {
        if let start = starts[account.key] {
            guard let wrong else { return start }
            // The account opens already. Only the wrong process has to go.
            let opened = Task {
                try await self.stop(wrong, of: account)
                return try await start.opened.value
            }
            quitting.append(opened)
            return Start(opened: opened, ready: start.ready)
        }
        let opened = Task {
            if let wrong {
                try await self.stop(wrong, of: account)
                self.directory.refresh()
                if let process = self.openProcess(of: account) {
                    // The user clicked its icon, and expects to see it.
                    self.runtime.bringForward(process)
                    return process
                }
            }
            return try await self.open(account)
        }
        let ready = Task {
            defer { self.starts[account.key] = nil }
            let process = try await opened.value
            try await self.runtime.waitUntilReady(process)
            return process
        }
        let start = Start(opened: opened, ready: ready)
        starts[account.key] = start
        return start
    }

    /// Returns when every start has opened its account or failed.
    public func finish() async {
        for start in Array(starts.values) { _ = try? await start.opened.value }
        for task in quitting { _ = try? await task.value }
    }

    private func open(_ account: Account) async throws(DeliveryFailure) -> ProcessIdentity {
        await prepare?(account)
        guard let app = directory.catalog.app(id: account.app), let current = directory.current(account),
              let path = directory.appPath(of: current.id)
        else { throw .appMissing }
        let settings = LaunchSettings(account: account, app: app, catalog: directory.catalog)
        try await runtime.open(path, app: app, settings: settings)
        directory.refresh()
        guard let process = openProcess(of: account) else { throw .didNotOpen }
        return process
    }

    /// Checks again just before quitting: time has passed, and macOS reuses process IDs.
    private func stop(_ wrong: ProcessIdentity, of account: Account) async throws(DeliveryFailure) {
        // It can have stopped by itself. Two apps with the same folder don't run at the same time.
        guard let process = runtime.processes().first(where: { $0.pid == wrong.pid }) else { return }
        guard let identity = process.details?.identity else { throw .didNotQuit }
        guard identity == wrong else { return }
        guard directory.accountStartedWrongly(by: process)?.key == account.key else { throw .didNotQuit }
        guard await runtime.stop(wrong) else { throw .didNotQuit }
    }
}

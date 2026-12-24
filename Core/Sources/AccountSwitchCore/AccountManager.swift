import Observation

/// Creates and removes accounts, and looks after our own copies.
///
/// Two actions on one account never overlap: the second one waits for the first. A copy never
/// changes while an app runs from it.
@MainActor @Observable
public final class AccountManager {
    public enum Activity: Equatable, Sendable {
        case copying, removing
    }

    public enum CreateProblem: Error, Equatable, Sendable {
        /// A value is no longer valid, for example because an account with this folder was found.
        case values
        case copy(CopyProblem)
        case notSaved
        case busy
    }

    /// What the Dock icon of an account is.
    public enum CopyState: Equatable, Sendable {
        /// The default account uses the original app.
        case original
        /// The account is opened from an app that we didn't make.
        case otherApp
        case ours
        /// The new version or the new icon comes when the account closes.
        case oursChangesLater
        /// Somebody deleted it. We make it again before the account opens.
        case missing
    }

    /// How long an account is closed before we change its copy without being asked. Claude also closes
    /// for a moment to update itself.
    static let quietTime: Duration = .seconds(10)

    public private(set) var activities: [AccountID: Activity] = [:]
    /// Why the last change of a copy failed.
    public private(set) var problems: [AccountID: CopyProblem] = [:]
    public private(set) var isCreating = false

    @ObservationIgnored public weak var presenter: (any LinkPresenter)?
    @ObservationIgnored private let directory: AccountDirectory
    @ObservationIgnored private let runtime: any AccountRuntime
    @ObservationIgnored private let copies: any CopyStore
    @ObservationIgnored private let opener: AccountOpener
    @ObservationIgnored private let wait: (Duration) async -> Void
    @ObservationIgnored private let log: (String) -> Void
    /// The last action on each account.
    @ObservationIgnored private var actions: [Account.Key: Task<Void, Never>] = [:]
    @ObservationIgnored private var creation: Task<Void, Never>?
    @ObservationIgnored private var upkeep: Task<Void, Never>?
    @ObservationIgnored private var lastOpen: [AccountID: ProcessIdentity]?
    /// The problems that the user has seen in a message.
    @ObservationIgnored private var reported: [Account.Key: Set<CopyProblem>] = [:]
    @ObservationIgnored private var isStopped = false

    public init(
        directory: AccountDirectory, runtime: any AccountRuntime, copies: any CopyStore, opener: AccountOpener,
        wait: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        log: @escaping (String) -> Void = { _ in }
    ) {
        self.directory = directory
        self.runtime = runtime
        self.copies = copies
        self.opener = opener
        self.wait = wait
        self.log = log
        opener.prepare = { [weak self] in await self?.prepareToOpen($0) }
        copies.removeLeftovers()
    }

    // MARK: Creating

    /// Makes the copy first, so that a failure leaves no account behind.
    public func create(_ draft: AccountDraft) async -> Result<AccountID, CreateProblem> {
        guard !isCreating, !isStopped else { return .failure(.busy) }
        isCreating = true
        let task = Task { () -> Result<AccountID, CreateProblem> in
            defer { self.isCreating = false }
            do throws(CreateProblem) {
                return .success(try await self.createNow(draft))
            } catch {
                self.log("Creating an account failed: \(error)")
                return .failure(error)
            }
        }
        creation = Task { _ = await task.value }
        return await task.value
    }

    private func createNow(_ draft: AccountDraft) async throws(CreateProblem) -> AccountID {
        directory.refresh()
        guard directory.problem != .unreadable else { throw .notSaved }
        guard let account = draft.account else { throw .values }
        let color = draft.color, icon = CopyIcon(color: color, name: account.name)
        let prepared: PreparedCopy
        do {
            prepared = try await copies.prepare(draft.app, icon: icon)
        } catch {
            throw .copy(error)
        }
        // Making the copy takes time, and the draft may not be valid any more.
        directory.refresh()
        guard draft.account == account else {
            copies.discard(prepared)
            throw .values
        }
        let path = copies.freePath(for: account.name, app: draft.app)
        do {
            try copies.install(prepared, at: path)
        } catch {
            copies.discard(prepared)
            throw .copy(error)
        }
        guard directory.add(account, color: color, copy: OwnCopy(path: path, icon: prepared.hasIcon ? icon : nil)) else {
            // Nobody has used this copy yet.
            try? copies.moveToTrash(path)
            throw .notSaved
        }
        if !prepared.hasIcon { problems[account.id] = .notAllowed }
        log("Created the account \(account.id)")
        return account.id
    }

    // MARK: Copies

    public func copyState(of account: Account) -> CopyState {
        guard !directory.usesOriginalApp(account) else { return .original }
        guard let copy = directory.ownCopy(of: account.id), copies.isOurs(copy.path) else { return .otherApp }
        guard copies.exists(copy.path) else { return .missing }
        return needsWork(account, copy) ? .oursChangesLater : .ours
    }

    /// Gives an account a copy of ours in place of the app that it was opened from. That app, and both
    /// folders, stay as they are.
    ///
    /// Two apps must not use one folder at the same time, so the account must be closed.
    @discardableResult
    public func giveCopy(to id: AccountID) async -> CopyProblem? {
        guard let account = directory.account(id), !directory.usesOriginalApp(account),
              let app = directory.catalog.app(id: account.app)
        else { return .notOurs }
        return await perform(.copying, on: account) { (account) throws(CopyProblem) in
            try await self.giveCopyNow(to: account, app)
        }
    }

    private func giveCopyNow(to account: Account, _ app: SupportedApp) async throws(CopyProblem) {
        guard directory.ownCopy(of: account.id) == nil else { return }
        guard isClosed(account) else { throw .accountOpen }
        let icon = wantedIcon(of: account)
        let prepared = try await copies.prepare(app, icon: icon)
        do throws(CopyProblem) {
            // Making the copy takes time, and another app can have opened the account.
            guard isClosed(account), let current = directory.current(account) else { throw .accountOpen }
            let path = copies.freePath(for: current.name, app: app)
            try copies.install(prepared, at: path)
            guard directory.setCopy(OwnCopy(path: path, icon: prepared.hasIcon ? icon : nil), of: current.id) else {
                try? copies.moveToTrash(path)
                throw .notSaved
            }
        } catch {
            copies.discard(prepared)
            throw error
        }
        log("Made a copy for \(account.id)")
        if !prepared.hasIcon { throw .notAllowed }
    }

    /// Tries again after a failure.
    public func tryAgain(_ id: AccountID) async {
        guard let account = directory.account(id) else { return }
        await update(account)
    }

    /// Called just before an account opens. A failure leaves the old copy, and the account opens from it.
    private func prepareToOpen(_ account: Account) async {
        await actions[account.key]?.value
        guard let current = directory.current(account), let copy = directory.ownCopy(of: current.id),
              copies.isOurs(copy.path), !copies.exists(copy.path) || needsWork(current, copy)
        else { return }
        await update(current)
    }

    /// Call this when an account opened or closed, and once at the start.
    public func accountsChanged() {
        guard !isStopped, directory.openAccounts != lastOpen else { return }
        lastOpen = directory.openAccounts
        upkeep?.cancel()
        upkeep = Task {
            await wait(Self.quietTime)
            guard !Task.isCancelled, !isStopped else { return }
            directory.refresh()
            for account in directory.accounts {
                // A copy that was deleted by hand is made again only when the account opens.
                guard let copy = directory.ownCopy(of: account.id), copies.isOurs(copy.path),
                      copies.exists(copy.path), needsWork(account, copy), isClosed(account)
                else { continue }
                await update(account)
            }
        }
    }

    /// Call this when the user changed a name or a color, which the icons show.
    public func appearanceChanged() {
        lastOpen = nil
        accountsChanged()
    }

    private func update(_ account: Account) async {
        guard let app = directory.catalog.app(id: account.app) else { return }
        let problem = await perform(.copying, on: account) { (account) throws(CopyProblem) in
            try await self.updateNow(account, app)
        }
        guard let problem, !isStopped, let current = directory.current(account) else { return }
        guard reported[account.key, default: []].insert(problem).inserted else { return }
        let path = directory.ownCopy(of: current.id)?.path ?? ""
        let isCurrent = copies.exists(path) && !copies.isOriginalNewer(than: path, app: app)
        presenter?.show(message: LinkMessage(
            id: .account(account.key),
            title: isCurrent ? "\(current.name) didn't get its icon" : "The app of \(current.name) wasn't updated",
            detail: problem.explanation(app: app.name, account: current.name), lifetime: .untilClosed))
    }

    private func updateNow(_ account: Account, _ app: SupportedApp) async throws(CopyProblem) {
        guard let copy = directory.ownCopy(of: account.id) else { return }
        guard copies.isOurs(copy.path) else { throw .notOurs }
        guard !isRunning(copy.path) else { return }
        let icon = wantedIcon(of: account)
        if copies.exists(copy.path), !copies.isOriginalNewer(than: copy.path, app: app) {
            guard copy.icon != icon || !copies.hasIcon(copy.path) else { return }
            guard copies.setIcon(icon, of: copy.path, app: app) else { throw .notAllowed }
            _ = directory.setCopy(OwnCopy(path: copy.path, icon: icon), of: account.id)
            return log("Set the icon of \(account.id)")
        }
        let prepared = try await copies.prepare(app, icon: icon)
        // The Dock can have started the copy in the meantime.
        guard let current = directory.current(account), !isRunning(copy.path) else { return copies.discard(prepared) }
        do {
            try copies.install(prepared, at: copy.path)
        } catch {
            copies.discard(prepared)
            throw error
        }
        _ = directory.setCopy(OwnCopy(path: copy.path, icon: prepared.hasIcon ? icon : nil), of: current.id)
        log("Made the copy of \(current.id) again")
        if !prepared.hasIcon { throw .notAllowed }
    }

    // MARK: Removing

    /// Moves our copy to the Trash and forgets the account. Its folders are never touched.
    @discardableResult
    public func remove(_ id: AccountID) async -> CopyProblem? {
        guard let account = directory.account(id), !directory.usesOriginalApp(account) else { return .notOurs }
        return await perform(.removing, on: account) { (account) throws(CopyProblem) in
            try self.removeNow(account)
        }
    }

    private func removeNow(_ account: Account) throws(CopyProblem) {
        guard isClosed(account) else { throw .accountOpen }
        // A path in the settings that isn't ours is only forgotten.
        if let copy = directory.ownCopy(of: account.id), copies.isOurs(copy.path) {
            guard !isRunning(copy.path) else { throw .accountOpen }
            try copies.moveToTrash(copy.path)
        }
        guard directory.remove(account.id) else { throw .notSaved }
        log("Removed the account \(account.id)")
    }

    // MARK: Quitting

    /// Finishes what has begun, and begins nothing new.
    public func stop() async {
        isStopped = true
        upkeep?.cancel()
        await creation?.value
        for action in Array(actions.values) { await action.value }
    }

    // MARK: Steps

    /// Runs one action after the others on the same account.
    private func perform(
        _ activity: Activity, on account: Account,
        _ action: @escaping @MainActor (Account) async throws(CopyProblem) -> Void
    ) async -> CopyProblem? {
        guard !isStopped else { return nil }
        let key = account.key
        let previous = actions[key]
        let task = Task { () -> CopyProblem? in
            await previous?.value
            // The ID can have changed, and the account can be gone.
            guard let current = self.directory.current(account) else { return nil }
            self.activities[current.id] = activity
            self.problems[current.id] = nil
            var problem: CopyProblem?
            do throws(CopyProblem) {
                try await action(current)
            } catch {
                problem = error
                self.log("Changing the copy of \(current.id) failed: \(error)")
            }
            self.activities[current.id] = nil
            if let after = self.directory.current(account) {
                self.activities[after.id] = nil
                self.problems[after.id] = problem
            }
            return problem
        }
        let end = Task { _ = await task.value }
        actions[key] = end
        let problem = await task.value
        if actions[key] == end { actions[key] = nil }
        return problem
    }

    private func wantedIcon(of account: Account) -> CopyIcon {
        CopyIcon(color: directory.color(of: account.id), name: account.name)
    }

    private func needsWork(_ account: Account, _ copy: OwnCopy) -> Bool {
        guard let app = directory.catalog.app(id: account.app) else { return false }
        return copy.icon != wantedIcon(of: account) || !copies.hasIcon(copy.path)
            || copies.isOriginalNewer(than: copy.path, app: app)
    }

    /// Any process counts here, also one that we can't read.
    private func isRunning(_ path: String) -> Bool {
        let place = FolderKey(path)
        return runtime.processes().contains { FolderKey($0.appPath) == place }
    }

    private func isClosed(_ account: Account) -> Bool {
        directory.refresh()
        guard let current = directory.current(account), !opener.isStarting(account) else { return false }
        return directory.openAccounts[current.id] == nil
    }
}

extension CopyProblem {
    /// What went wrong, and what the user can do.
    public func explanation(app: String, account: String) -> String {
        switch self {
        case .originalMissing: "\(app) isn't in the Applications folder. Install it there, and then try again."
        case .originalChanging: "\(app) is being updated. Try again in a minute."
        case .originalDamaged: "The signature of \(app) isn't valid. Install \(app) again, and then try again."
        case .diskCannotClone:
            "This disk can't make instant copies. \(app) and your home folder must be on one disk, "
                + "and the disk must use the APFS format."
        case .diskFull: "Your disk is full. Make some space, and then try again."
        case .notAllowed:
            "macOS didn't allow the change. Open System Settings, Privacy & Security, App Management, and turn on "
                + "AI Account Switch. Then try again."
        case .folderNotWritable:
            "AI Account Switch can't write to its folders. Check the permissions of your home folder."
        case .notSaved: "The change can't be saved. Check that your disk isn't full, and then try again."
        case .nameTaken: "Something else has the name of this copy. Look in the folder with the copies."
        case .notOurs: "AI Account Switch didn't make this app, so it doesn't change it."
        case .accountOpen: "\(account) is open. Quit it, and then try again."
        case .failed(let code): "macOS reported error \(code)."
        }
    }
}

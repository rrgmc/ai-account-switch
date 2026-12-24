import Foundation
import Testing
@testable import AccountSwitchCore

/// Copies in memory. The versions are numbers.
@MainActor
final class FakeCopies: CopyStore {
    static let folder = "/Users/you/" + AppCopies.folderName
    var original: Int? = 1
    var versions: [String: Int] = [:]
    var icons: [String: CopyIcon] = [:]
    var trash: [String] = []
    var prepareProblem: CopyProblem?
    var installProblem: CopyProblem?
    var trashProblem: CopyProblem?
    var refusesIcon = false
    /// Runs while a copy is being made.
    var whileCopying: (() async -> Void)?
    var temporary: [String: Int] = [:]
    var prepared = 0
    var copiesAtOnce = 0
    var mostAtOnce = 0

    func isOurs(_ path: String) -> Bool { path.hasPrefix(Self.folder + "/") }
    func exists(_ path: String) -> Bool { versions[path] != nil }
    func hasIcon(_ path: String) -> Bool { icons[path] != nil }
    func isOriginalNewer(than path: String, app: SupportedApp) -> Bool { (original ?? 0) > (versions[path] ?? .max) }
    func freePath(for name: String, app: SupportedApp) -> String {
        let base = "\(Self.folder)/\(app.name) \(name)"
        return versions["\(base).app"] == nil ? "\(base).app" : "\(base) 2.app"
    }

    func prepare(_ app: SupportedApp, icon: CopyIcon) async throws(CopyProblem) -> PreparedCopy {
        prepared += 1
        copiesAtOnce += 1
        mostAtOnce = max(mostAtOnce, copiesAtOnce)
        defer { copiesAtOnce -= 1 }
        guard let original else { throw .originalMissing }
        let path = "\(Self.folder)/.new-\(prepared)"
        temporary[path] = original
        for _ in 0..<5 { await Task.yield() }
        await whileCopying?()
        if let prepareProblem {
            temporary[path] = nil
            throw prepareProblem
        }
        if !refusesIcon { icons[path] = icon }
        return PreparedCopy(path: path, hasIcon: !refusesIcon)
    }

    func install(_ copy: PreparedCopy, at path: String) throws(CopyProblem) {
        if let installProblem { throw installProblem }
        versions[path] = temporary.removeValue(forKey: copy.path)
        icons[path] = icons.removeValue(forKey: copy.path)
    }

    func discard(_ copy: PreparedCopy) {
        temporary[copy.path] = nil
        icons[copy.path] = nil
    }

    func setIcon(_ icon: CopyIcon, of path: String, app: SupportedApp) -> Bool {
        if !refusesIcon { icons[path] = icon }
        return !refusesIcon
    }

    func moveToTrash(_ path: String) throws(CopyProblem) {
        if let trashProblem { throw trashProblem }
        if versions.removeValue(forKey: path) != nil { trash.append(path) }
        icons[path] = nil
    }

    func removeLeftovers() { temporary = [:] }
}

/// Everything that manages accounts, with nothing real in it. "work" has a copy of ours, "client" is
/// opened from another tool's copy, and "home" is the default account.
@MainActor
final class ManagedAccounts {
    static let toolCopy = "/Users/you/Tool/Instances/Claude Client.app"
    static let workCopy = FakeCopies.folder + "/Claude Work.app"

    let temporary: TemporaryFolder
    let runtime = FakeRuntime()
    let copies = FakeCopies()
    let presenter = FakePresenter()
    let directory: AccountDirectory
    let opener: AccountOpener
    let corrector: StartCorrector
    let manager: AccountManager
    let coordinator: LinkCoordinator
    var time = ContinuousClock.now
    var date = Date(timeIntervalSince1970: 1)
    var log: [String] = []
    private let waits = Waits()

    @MainActor
    private final class Waits {
        var waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async { await withCheckedContinuation { waiting.append($0) } }
    }

    init() throws {
        temporary = try TemporaryFolder()
        let work = account("work"), client = account("client")
        let home = Account(
            id: AccountID("home")!, name: "Home", app: "claude", appFolder: catalog.defaultAppFolder(of: .claude),
            codeFolder: catalog.defaultCodeFolder(of: .claude))
        var settings = PrivateSettings()
        settings.appPaths = [
            "home": "/Applications/Claude.app", "work": Self.workCopy, "client": Self.toolCopy,
        ]
        let icon = CopyIcon(color: AccountColor(for: work.id), letter: "W")
        settings.copies = ["work": OwnCopy(path: Self.workCopy, icon: icon)]
        try SettingsFile(folder: temporary.url).write(settings)
        try AccountsFile(folder: temporary.url).write([home, work, client])
        copies.versions = [Self.workCopy: 1]
        copies.icons = [Self.workCopy: icon]

        directory = AccountDirectory(catalog: catalog, runtime: runtime, folder: temporary.url)
        opener = AccountOpener(directory: directory, runtime: runtime)
        weak var me: ManagedAccounts?
        let waits = waits
        corrector = StartCorrector(
            directory: directory, opener: opener, now: { me?.time ?? .now }, date: { me?.date ?? Date() },
            log: { me?.log.append($0) })
        manager = AccountManager(
            directory: directory, runtime: runtime, copies: copies, opener: opener,
            wait: { _ in await waits.wait() }, log: { me?.log.append($0) })
        coordinator = LinkCoordinator(
            directory: directory, runtime: runtime, opener: opener, corrector: corrector) { me?.log.append($0) }
        me = self
        coordinator.presenter = presenter
        corrector.presenter = presenter
        manager.presenter = presenter
        directory.refresh()
    }

    /// Ends every wait for a quiet moment.
    func passTime() async {
        await settle()
        let ended = waits.waiting
        waits.waiting = []
        ended.forEach { $0.resume() }
        await settle()
    }

    /// What the app does after each change of the running processes.
    func change() {
        directory.refresh()
        coordinator.accountsChanged()
        corrector.check()
        manager.accountsChanged()
    }

    func id(_ text: String) -> AccountID { AccountID(text)! }

    func draft(_ name: String) -> AccountDraft {
        let draft = AccountDraft(app: .claude, directory: directory)
        draft[.name] = name
        return draft
    }

    /// Reads the saved files as the next start would.
    func reloaded() -> AccountDirectory {
        AccountDirectory(catalog: catalog, runtime: FakeRuntime(), folder: temporary.url)
    }
}

@MainActor
struct CreateAccountTests {
    let all: ManagedAccounts

    init() throws { all = try ManagedAccounts() }

    @Test func newAccountHasACopyAndIsSaved() async throws {
        let draft = all.draft("My Office")
        draft.color = .pink
        #expect(try await all.manager.create(draft).get() == all.id("my-office"))
        let new = try #require(all.reloaded().account(all.id("my-office")))
        #expect(new.name == "My Office")
        #expect(new.appFolder == "/Users/you/Library/Application Support/Claude-My-Office")
        #expect(new.codeFolder == "/Users/you/.claude-my-office")
        let copy = try #require(all.reloaded().ownCopy(of: new.id))
        #expect(copy == OwnCopy(path: FakeCopies.folder + "/Claude My Office.app", icon: CopyIcon(color: .pink, letter: "M")))
        #expect(all.reloaded().color(of: new.id) == .pink)
        #expect(all.runtime.opened.isEmpty)
    }

    @Test(arguments: [CopyProblem.diskCannotClone, .originalMissing, .diskFull])
    func failedCopyLeavesNoAccount(_ problem: CopyProblem) async {
        all.copies.prepareProblem = problem
        #expect(await all.manager.create(all.draft("New")) == .failure(.copy(problem)))
        #expect(all.reloaded().accounts.count == 3)
        #expect(all.copies.temporary.isEmpty)
        #expect(!all.manager.isCreating)
    }

    @Test func failedInstallationLeavesNothing() async {
        all.copies.installProblem = .notAllowed
        #expect(await all.manager.create(all.draft("New")) == .failure(.copy(.notAllowed)))
        #expect(all.copies.temporary.isEmpty)
        #expect(all.directory.accounts.count == 3)
    }

    @Test func refusedIconStillGivesAnAccount() async throws {
        all.copies.refusesIcon = true
        let id = try await all.manager.create(all.draft("New")).get()
        #expect(all.manager.problems[id] == .notAllowed)
        #expect(all.directory.ownCopy(of: id)?.icon == nil)
    }

    @Test func accountFoundWhileCopyingWins() async {
        all.copies.whileCopying = { [unowned all] in
            let same = Account(
                id: AccountID("x")!, name: "X", app: "claude",
                appFolder: "/users/YOU/Library/Application Support/claude-NEW", codeFolder: "/Users/you/.x")
            all.runtime.start("", app: "/Other/Claude.app", settings: LaunchSettings(account: same, app: .claude, catalog: catalog))
        }
        #expect(await all.manager.create(all.draft("New")) == .failure(.values))
        #expect(all.copies.temporary.isEmpty)
        #expect(all.copies.versions.count == 1)
    }

    @Test func secondClickDoesNotCreateTwice() async {
        let draft = all.draft("New")
        async let first = all.manager.create(draft)
        async let second = all.manager.create(draft)
        let results = await [first, second]
        #expect(results.filter { $0 == .failure(.busy) }.count == 1)
        #expect(all.directory.accounts.count == 4)
        #expect(all.copies.prepared == 1)
    }

    @Test func accountThatCannotBeSavedIsNotAdded() async throws {
        let folder = all.temporary.url.path
        chmod(folder, 0o500)
        defer { chmod(folder, 0o700) }
        #expect(await all.manager.create(all.draft("New")) == .failure(.notSaved))
        #expect(all.directory.accounts.count == 3)
        #expect(all.directory.settings.value.copies.count == 1)
        #expect(all.copies.versions.count == 1)
    }

    @Test func quittingFinishesTheCopy() async {
        let draft = all.draft("New")
        let creation = Task { await all.manager.create(draft) }
        await settle(3)
        await all.manager.stop()
        #expect(all.reloaded().account(all.id("new")) != nil)
        #expect(await creation.value == .success(all.id("new")))
        #expect(await all.manager.create(all.draft("Late")) == .failure(.busy))
    }
}

@MainActor
struct DraftTests {
    let all: ManagedAccounts

    init() throws { all = try ManagedAccounts() }

    @Test func valuesFollowTheNameUntilTheyAreEdited() {
        let draft = all.draft("Work")
        #expect(draft.id == "work-2")
        #expect(draft.appFolder.hasSuffix("/Claude-Work-2"))
        #expect(draft.isValid)
        draft[.codeFolder] = "~/elsewhere"
        draft[.name] = "Studio"
        #expect(draft.id == "studio")
        #expect(draft.appFolder.hasSuffix("/Claude-Studio"))
        #expect(draft.codeFolder == "~/elsewhere")
        #expect(draft.account?.codeFolder == "/Users/you/elsewhere")
        draft[.codeFolder] = ""
        #expect(draft.codeFolder == "~/.claude-studio")
        draft[.id] = "atelier"
        #expect(draft.appFolder.hasSuffix("/Claude-Atelier"))
    }

    @Test func emptyNameHasNoSuggestions() {
        let draft = all.draft("  \n ")
        #expect(draft.problem(.name) == .nameMissing)
        #expect(draft.id.isEmpty && draft.appFolder.isEmpty && draft.codeFolder.isEmpty)
        #expect(draft.account == nil)
    }

    @Test(arguments: ["💼🏖️", "a/b:c", "../../etc", String(repeating: "Very long name ", count: 40), "ação & Söhne", "."])
    func strangeNamesGiveValidAccounts(_ name: String) throws {
        let draft = all.draft(name)
        let account = try #require(draft.account)
        #expect(account.name.count <= AccountDirectory.maximumNameLength)
        let parent = "/Users/you/Library/Application Support"
        #expect((account.appFolder as NSString).deletingLastPathComponent == parent)
        #expect((account.codeFolder as NSString).deletingLastPathComponent == "/Users/you")
    }

    @Test func foldersInUseAreRefused() {
        let draft = all.draft("New")
        let work = account("work")
        for path in [work.appFolder, work.appFolder.uppercased(), work.codeFolder, work.appFolder + "/inside/",
                     work.appFolder + "/../claude-work"] {
            draft[.appFolder] = path
            #expect(draft.problem(.appFolder) == .usedBy(name: "Work"), "\(path)")
            #expect(!draft.isValid)
        }
        draft[.appFolder] = "~/Library/Application Support/Other"
        #expect(draft.problem(.appFolder) == .usedByOriginal(app: "Other"))
        // The home folder contains every account.
        draft[.appFolder] = "~/"
        #expect(draft.problem(.appFolder) != nil)
        for path in ["", "relative/path", "/a\nb"] {
            #expect(all.directory.problem(withFolder: path) == .notAPath)
        }
        #expect(all.directory.problem(withFolder: "~/" + AppCopies.folderName + "/x") == .reserved)
        #expect(all.directory.problem(withFolder: all.temporary.url.path) == .reserved)
        draft[.appFolder] = "/Users/you/new"
        draft[.codeFolder] = "/Users/you/NEW/code"
        #expect(draft.problem(.codeFolder) == .sameFolder)
    }

    @Test func folderInUseIsFoundThroughASymbolicLink() throws {
        let files = try TemporaryFolder()
        let real = files.url.appending(path: "Real"), link = files.url.appending(path: "link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        var used = account("used")
        used.appFolder = real.path
        all.runtime.start("", app: "/Other/Claude.app", settings: LaunchSettings(account: used, app: .claude, catalog: catalog))
        all.directory.refresh()
        let draft = all.draft("New")
        draft[.appFolder] = link.path
        #expect(draft.problem(.appFolder) == .usedBy(name: "Real"))
        draft[.appFolder] = link.path + "/deeper"
        #expect(draft.problem(.appFolder) == .usedBy(name: "Real"))
        let file = files.url.appending(path: "file")
        try Data().write(to: file)
        draft[.appFolder] = file.path
        #expect(draft.problem(.appFolder) == .notAFolder)
    }

    @Test func newAccountCannotHaveTheIDDefault() {
        let draft = all.draft("Default")
        #expect(draft[.id] == "default-2" && draft.problem(.id) == nil)
        draft[.id] = "default"
        #expect(draft.problem(.id) == .idReserved && !draft.isValid)
    }

    @Test func existingFoldersAreNotSuggested() throws {
        let home = try TemporaryFolder()
        let taken = home.url.appending(path: "Library/Application Support/Claude-Studio")
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        let directory = AccountDirectory(
            catalog: AppCatalog(home: home.url.path), runtime: FakeRuntime(), folder: all.temporary.url)
        let draft = AccountDraft(app: .claude, directory: directory)
        draft[.name] = "Studio"
        #expect(draft.id == "studio")
        #expect(draft.appFolder.hasSuffix("/Claude-Studio-2"))
        #expect(draft.codeFolder.hasSuffix("/.claude-studio-2"))
        draft[.appFolder] = taken.path
        #expect(draft.exists(.appFolder) && draft.problem(.appFolder) == nil)
    }
}

@MainActor
struct CopyUpkeepTests {
    let all: ManagedAccounts
    let work = ManagedAccounts.workCopy

    init() throws { all = try ManagedAccounts() }

    @Test func newVersionComesAfterTheAccountCloses() async {
        all.runtime.start("work", app: work)
        all.change()
        all.copies.original = 2
        #expect(all.manager.copyState(of: account("work")) == .oursChangesLater)
        await all.passTime()
        #expect(all.copies.versions[work] == 1)
        all.runtime.running = []
        all.change()
        await settle()
        #expect(all.copies.versions[work] == 1)
        await all.passTime()
        #expect(all.copies.versions[work] == 2)
        #expect(all.copies.icons[work]?.letter == "W")
        #expect(all.manager.copyState(of: account("work")) == .ours)
    }

    @Test func newVersionComesBeforeTheAccountOpens() async {
        all.copies.original = 2
        all.coordinator.show(all.id("work"))
        await settle()
        #expect(all.copies.versions[work] == 2)
        #expect(all.runtime.opened.map(\.path) == [work])
        #expect(all.manager.activities.isEmpty)
    }

    @Test func failureOpensTheOldCopyAndSaysSoOnce() async {
        all.copies.original = 2
        all.copies.installProblem = .notAllowed
        all.coordinator.show(all.id("work"))
        await settle()
        #expect(all.runtime.opened.map(\.path) == [work])
        #expect(all.copies.versions[work] == 1)
        #expect(all.copies.temporary.isEmpty)
        #expect(all.manager.problems[all.id("work")] == .notAllowed)
        all.runtime.running = []
        all.change()
        await all.passTime()
        #expect(all.presenter.messages.filter { $0.title == "The app of Work wasn't updated" }.count == 1)
        all.copies.installProblem = nil
        await all.manager.tryAgain(all.id("work"))
        #expect(all.copies.versions[work] == 2)
        #expect(all.manager.problems.isEmpty)
    }

    @Test func copyThatStartsMeanwhileIsNotReplaced() async {
        all.copies.original = 2
        all.copies.whileCopying = { [unowned all, work] in all.runtime.startWithoutFolder(work) }
        await all.manager.tryAgain(all.id("work"))
        #expect(all.copies.versions[work] == 1)
        #expect(all.copies.temporary.isEmpty)
    }

    @Test func processThatCannotBeReadKeepsTheCopy() async {
        all.runtime.running = [ObservedProcess(app: "claude", pid: 9, appPath: work, details: nil)]
        all.copies.original = 2
        await all.manager.tryAgain(all.id("work"))
        #expect(all.copies.versions[work] == 1)
    }

    @Test func deletedCopyIsMadeAgainWhenTheAccountOpens() async {
        all.copies.versions = [:]
        all.copies.icons = [:]
        #expect(all.manager.copyState(of: account("work")) == .missing)
        all.change()
        await all.passTime()
        #expect(all.copies.versions.isEmpty)
        all.coordinator.show(all.id("work"))
        await settle()
        #expect(all.copies.versions[work] == 1)
        #expect(all.runtime.opened.map(\.path) == [work])
    }

    @Test func newColorNameOrLostIconSetsTheIcon() async {
        all.directory.setColor(.brown, of: all.id("work"))
        await all.manager.tryAgain(all.id("work"))
        #expect(all.copies.icons[work] == CopyIcon(color: .brown, letter: "W"))
        all.directory.rename(all.id("work"), to: "🚀 Rocket")
        await all.manager.tryAgain(all.id("work"))
        #expect(all.copies.icons[work]?.letter == "🚀")
        // Claude replaces the whole app when it updates itself.
        all.copies.icons[work] = nil
        all.copies.versions[work] = 5
        all.coordinator.show(all.id("work"))
        await settle()
        #expect(all.copies.icons[work]?.letter == "🚀")
        #expect(all.copies.versions[work] == 5)
        #expect(all.copies.prepared == 0)
    }

    @Test func iconInAnOlderStyleIsDrawnAgain() async throws {
        let old = try JSONDecoder().decode(CopyIcon.self, from: Data(#"{"color": "green", "letter": "W"}"#.utf8))
        let new = CopyIcon(color: .green, letter: "W")
        #expect(old != new)
        #expect(try JSONDecoder().decode(CopyIcon.self, from: JSONEncoder().encode(new)) == new)

        all.directory.setColor(.green, of: all.id("work"))
        #expect(all.directory.setCopy(OwnCopy(path: work, icon: old), of: all.id("work")))
        all.copies.icons[work] = old
        #expect(all.manager.copyState(of: account("work")) == .oursChangesLater)
        await all.manager.tryAgain(all.id("work"))
        #expect(all.copies.icons[work] == new)
        #expect(all.manager.copyState(of: account("work")) == .ours)
        #expect(all.copies.prepared == 0)
    }

    @Test func orangeIsSuggestedLast() {
        #expect(AccountColor.allCases.contains(.orange))
        let ids = all.directory.accounts.map(\.id)
        for (id, color) in zip(ids, [AccountColor.blue, .green, .purple]) { all.directory.setColor(color, of: id) }
        #expect(AccountDraft(app: .claude, directory: all.directory).color == .pink)
    }

    @Test func missingOriginalLeavesTheCopyAlone() async {
        all.copies.original = nil
        all.coordinator.show(all.id("work"))
        await settle()
        #expect(all.runtime.opened.map(\.path) == [work])
        #expect(all.presenter.messages.allSatisfy { $0.lifetime != .untilClosed })
    }

    @Test func otherToolsCopyIsNeverChanged() async {
        all.copies.original = 9
        all.copies.versions[ManagedAccounts.toolCopy] = 1
        all.coordinator.show(all.id("client"))
        await settle()
        await all.manager.tryAgain(all.id("client"))
        #expect(all.copies.versions[ManagedAccounts.toolCopy] == 1)
        #expect(all.runtime.opened.map(\.path) == [ManagedAccounts.toolCopy])
        #expect(all.copies.prepared == 0)
    }
}

@MainActor
struct TakeOverTests {
    let all: ManagedAccounts

    init() throws { all = try ManagedAccounts() }

    @Test func accountKeepsItsFoldersAndOpensFromOurCopy() async {
        let before = all.directory.account(all.id("client"))
        #expect(all.manager.copyState(of: before!) == .otherApp)
        #expect(await all.manager.giveCopy(to: all.id("client")) == nil)
        #expect(all.reloaded().account(all.id("client")) == before)
        #expect(all.copies.trash.isEmpty)
        all.coordinator.show(all.id("client"))
        await settle()
        #expect(all.runtime.opened.map(\.path) == [FakeCopies.folder + "/Claude Client.app"])
        #expect(all.runtime.opened[0].settings.arguments == ["--user-data-dir=\(account("client").appFolder)"])
        // The other tool opens it again. Our copy stays the one that we use.
        all.runtime.running = []
        all.runtime.start("client", app: ManagedAccounts.toolCopy)
        all.change()
        #expect(all.directory.openAccounts[all.id("client")] != nil)
        #expect(all.directory.appPath(of: all.id("client")) == FakeCopies.folder + "/Claude Client.app")
    }

    @Test func openAccountIsRefused() async {
        all.runtime.start("client", app: ManagedAccounts.toolCopy)
        #expect(await all.manager.giveCopy(to: all.id("client")) == .accountOpen)
        #expect(all.copies.prepared == 0)
        all.runtime.running = []
        all.copies.whileCopying = { [unowned all] in all.runtime.start("client", app: ManagedAccounts.toolCopy) }
        #expect(await all.manager.giveCopy(to: all.id("client")) == .accountOpen)
        #expect(all.directory.ownCopy(of: all.id("client")) == nil)
        #expect(all.copies.temporary.isEmpty)
    }

    @Test func accountThatIsOpeningIsRefused() async {
        all.coordinator.show(all.id("client"))
        await Task.yield()
        #expect(await all.manager.giveCopy(to: all.id("client")) == .accountOpen)
    }

    @Test func defaultAccountKeepsTheOriginal() async {
        #expect(await all.manager.giveCopy(to: all.id("home")) == .notOurs)
        #expect(await all.manager.remove(all.id("home")) == .notOurs)
        #expect(all.directory.accounts.count == 3)
    }

    @Test func actionsOnOneAccountDoNotOverlap() async {
        async let first = all.manager.giveCopy(to: all.id("client"))
        async let second = all.manager.giveCopy(to: all.id("client"))
        async let third = all.manager.remove(all.id("client"))
        let results = await [first, second, third]
        #expect(results == [nil, nil, nil])
        #expect(all.copies.prepared <= 1)
        #expect(all.copies.mostAtOnce <= 1)
        #expect(all.directory.account(all.id("client")) == nil)
        #expect(all.copies.versions.count == 1)
        #expect(all.manager.activities.isEmpty)
    }

    @Test func anIDThatChangesWhileCopyingKeepsItsCopy() async {
        all.copies.whileCopying = { [unowned all] in all.directory.changeID(of: all.id("client"), to: "customer") }
        #expect(await all.manager.giveCopy(to: all.id("client")) == nil)
        #expect(all.reloaded().ownCopy(of: all.id("customer"))?.path == FakeCopies.folder + "/Claude Client.app")
        #expect(all.manager.activities.isEmpty)
    }
}

@MainActor
struct RemoveTests {
    let all: ManagedAccounts

    init() throws { all = try ManagedAccounts() }

    @Test func onlyOurCopyGoesToTheTrash() async {
        all.directory.setRule(.account(all.id("work")), for: .chats, app: "claude")
        #expect(await all.manager.remove(all.id("work")) == nil)
        #expect(await all.manager.remove(all.id("client")) == nil)
        #expect(all.copies.trash == [ManagedAccounts.workCopy])
        let saved = all.reloaded()
        #expect(saved.accounts.map(\.id) == [all.id("home")])
        #expect(saved.settings.value.copies.isEmpty)
        #expect(saved.settings.value.rules == LinkRules())
        #expect(saved.settings.value.appPaths.keys.sorted() == ["home"])
    }

    @Test func openAccountStays() async {
        all.runtime.start("work", app: ManagedAccounts.workCopy)
        #expect(await all.manager.remove(all.id("work")) == .accountOpen)
        all.runtime.running = []
        all.runtime.startWithoutFolder(ManagedAccounts.workCopy)
        #expect(await all.manager.remove(all.id("work")) == .accountOpen)
        #expect(all.copies.trash.isEmpty)
        #expect(all.directory.accounts.count == 3)
    }

    @Test func accountStaysWhenTheTrashRefuses() async {
        all.copies.trashProblem = .notAllowed
        #expect(await all.manager.remove(all.id("work")) == .notAllowed)
        #expect(all.directory.account(all.id("work")) != nil)
        #expect(all.manager.problems[all.id("work")] == .notAllowed)
    }

    @Test func pathThatIsNotOursIsOnlyForgotten() async throws {
        // A settings file that was edited by hand.
        var settings = all.directory.settings.value
        settings.copies["client"] = OwnCopy(path: "/Applications/Claude.app", icon: nil)
        try all.directory.settings.update { $0 = settings }
        #expect(await all.manager.remove(all.id("client")) == nil)
        #expect(all.copies.trash.isEmpty)
    }

    @Test func waitingLinkOfARemovedAccountIsNotSentElsewhere() async {
        all.runtime.start("home")
        all.coordinator.receive(RawLink("ai-account-switch://open/work/claude://claude.ai/magic-link"))
        #expect(await all.manager.remove(all.id("work")) == nil)
        all.presenter.chooser?.answer(.account(all.id("work")))
        await settle()
        #expect(all.runtime.sent.isEmpty)
        #expect(all.runtime.opened.isEmpty)
    }
}

/// Files that an earlier version of the app wrote, or that somebody edited.
@MainActor
struct OldFilesTests {
    @Test func filesOfStageTwoStillWork() throws {
        let folder = try TemporaryFolder()
        try AccountsFile(folder: folder.url).write([account("work")])
        try Data("""
            {"app_paths": {"work": "/Apps/Claude Work.app"}, "colors": {"work": "pink"},
             "links": {"holding": false, "receive": true}, "rules": {"claude": {"chats": "account:work"}}}
            """.utf8).write(to: folder.url.appending(path: SettingsFile.name))
        let directory = AccountDirectory(catalog: catalog, runtime: FakeRuntime(), folder: folder.url)
        let id = AccountID("work")!
        #expect(directory.problem == nil)
        #expect(directory.color(of: id) == .pink)
        #expect(directory.ownCopy(of: id) == nil)
        #expect(directory.appPath(of: id) == "/Apps/Claude Work.app")
        #expect(!directory.settings.value.isSetUp)
        directory.finishSetup()
        let settings = try SettingsFile(folder: folder.url).read()
        #expect(settings.isSetUp && settings.links["claude"]?.isOn == true && settings.rules["claude", .chats] == .account(id))
    }

    @Test func oneWrongCopyDoesNotLoseTheOthers() throws {
        let folder = try TemporaryFolder()
        try Data("""
            {"copies": {"a": {"path": "/A.app", "icon": {"color": "no such color", "letter": "A"}},
                        "b": {"place": 3}, "c": {"path": "/C.app"}}, "set_up": "yes"}
            """.utf8).write(to: folder.url.appending(path: SettingsFile.name))
        let settings = try SettingsFile(folder: folder.url).read()
        #expect(settings.copies == ["a": OwnCopy(path: "/A.app", icon: nil), "c": OwnCopy(path: "/C.app", icon: nil)])
        #expect(!settings.isSetUp)
    }
}

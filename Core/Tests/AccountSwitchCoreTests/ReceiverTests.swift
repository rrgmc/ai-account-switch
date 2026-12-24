import Foundation
import Testing
@testable import AccountSwitchCore

/// The default app for one scheme, in memory.
@MainActor
final class FakeDefaultApps: DefaultAppSystem {
    var onAppStart: ((String) -> Void)?
    var onActivity: (() -> Void)?
    var ownApp = LinkApp(bundleID: "com.example.own", path: "/Apps/Own.app")
    let scheme: String
    var declared: Set<String>
    var current: LinkApp?
    var installed: [LinkApp] = []
    /// macOS doesn't make a change while this is true.
    var refuses = false
    var changes: [LinkApp] = []
    /// Runs just before each change.
    var beforeChange: (() -> Void)?
    var waits: [Duration] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(scheme: String = "claude") {
        self.scheme = scheme
        declared = [scheme]
    }

    func canReceive(_ scheme: String) -> Bool { declared.contains(scheme) }
    func defaultApp(for scheme: String) -> LinkApp? { scheme == self.scheme ? current : nil }

    func setDefaultApp(_ app: LinkApp, for scheme: String) async {
        #expect(scheme == self.scheme)
        beforeChange?()
        await Task.yield()
        changes.append(app)
        if !refuses { current = app }
    }

    func app(at path: String) -> LinkApp? { installed.first { $0.path == path } }
    func app(bundleID: String) -> LinkApp? { installed.first { $0.bundleID == bundleID } }

    func wait(_ time: Duration) async {
        waits.append(time)
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Ends every wait.
    func passTime() async {
        for _ in 0..<20 { await Task.yield() }
        let ended = waiting
        waiting = []
        ended.forEach { $0.resume() }
        for _ in 0..<50 { await Task.yield() }
    }
}

@MainActor
struct ReceiverTests {
    let temporary: TemporaryFolder
    let system = FakeDefaultApps()
    let claude = LinkApp(bundleID: SupportedApp.claude.bundleID, path: "/Applications/Claude.app")
    let copy = LinkApp(bundleID: SupportedApp.claude.bundleID, path: "/Apps/Claude Work.app")
    let tool = LinkApp(bundleID: "com.example.tool", path: "/Apps/Tool.app")
    let another = LinkApp(bundleID: "com.example.another", path: "/Apps/Another.app")

    init() throws {
        temporary = try TemporaryFolder()
        system.installed = [claude, copy, tool, another, system.ownApp]
        system.current = tool
    }

    func store() throws -> SettingsStore {
        let store = SettingsStore(file: SettingsFile(folder: temporary.url))
        try store.load()
        return store
    }

    /// A new start of our app, with what was saved.
    func receiver() throws -> LinkReceiver {
        LinkReceiver(app: .claude, catalog: catalog, system: system, settings: try store())
    }

    func saved() throws -> LinkReceiving { try SettingsFile(folder: temporary.url).read().links["claude"] ?? LinkReceiving() }

    func save(on: Bool, holding: Bool, previous: LinkApp?) throws {
        var settings = PrivateSettings()
        var links = LinkReceiving()
        links.isOn = on
        links.isHolding = holding
        links.previousApp = previous
        settings.links["claude"] = links
        try SettingsFile(folder: temporary.url).write(settings)
    }

    @Test func isOffAtFirstAndChangesNothing() async throws {
        let receiver = try receiver()
        await receiver.start()
        system.onAppStart?(claude.bundleID)
        await system.passTime()
        await receiver.stop()
        #expect(receiver.status == .off && !receiver.isOn && !receiver.needsUser)
        #expect(receiver.currentApp == tool && receiver.nextApp == tool)
        #expect(system.changes.isEmpty)
    }

    @Test func takesTheLinksAndReturnsThem() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        #expect(receiver.status == .receiving && receiver.isOn)
        #expect(system.current == system.ownApp && receiver.nextApp == tool)
        await receiver.turnOff()
        #expect(receiver.status == .off && system.current == tool)
        #expect(try saved() == LinkReceiving())
    }

    @Test func previousAppIsSavedBeforeTheChange() async throws {
        let receiver = try receiver()
        let url = temporary.url
        var atChange: LinkReceiving?
        system.beforeChange = { atChange = try? SettingsFile(folder: url).read().links["claude"] ?? LinkReceiving() }
        await receiver.turnOn()
        #expect(atChange?.previousApp == tool && atChange?.isHolding == true)
    }

    @Test func quittingReturnsTheLinksAndTheNextStartTakesThem() async throws {
        let first = try receiver()
        await first.turnOn()
        await first.stop()
        #expect(system.current == tool)
        #expect(try saved().isOn && !saved().isHolding)

        system.current = another
        let second = try receiver()
        // The icon must not warn before we have tried.
        #expect(second.status == .off && !second.needsUser)
        await second.start()
        #expect(second.status == .receiving && second.nextApp == another)
    }

    @Test func afterACrashThePreviousAppIsStillKnown() async throws {
        await (try receiver()).turnOn()
        // No `stop`. We are still the default app.
        let second = try receiver()
        await second.start()
        #expect(second.status == .receiving && second.nextApp == tool)
        await second.turnOff()
        #expect(system.current == tool)
    }

    @Test func claudeTakingTheLinksAfterACrashDoesNotReplaceThePreviousApp() async throws {
        await (try receiver()).turnOn()
        system.current = copy
        let second = try receiver()
        await second.start()
        #expect(second.nextApp == tool)
        // The user chose another app in the meantime.
        system.current = another
        let third = try receiver()
        await third.start()
        #expect(third.nextApp == another)
    }

    @Test func crashWhileReturningIsFinishedAtTheNextStart() async throws {
        try save(on: false, holding: true, previous: tool)
        system.current = system.ownApp
        let receiver = try receiver()
        #expect(receiver.status == .notReturned)
        await receiver.start()
        #expect(receiver.status == .off && system.current == tool)
        #expect(try !saved().isHolding)
    }

    @Test func ourOwnAppIsNeverThePreviousOne() async throws {
        let ownCopy = LinkApp(bundleID: system.ownApp.bundleID, path: "/Downloads/Own.app")
        system.installed.append(ownCopy)
        try save(on: true, holding: true, previous: ownCopy)
        system.current = ownCopy
        let receiver = try receiver()
        await receiver.start()
        #expect(try saved().previousApp == nil)
        #expect(receiver.nextApp == claude)
        await receiver.turnOff()
        #expect(system.current == claude)
    }

    @Test func previousAppThatMovedOrIsGone() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        let moved = LinkApp(bundleID: tool.bundleID, path: "/Elsewhere/Tool.app")
        // Another app is now at the old place.
        system.installed = [claude, LinkApp(bundleID: "com.example.wrong", path: tool.path), moved]
        #expect(receiver.nextApp == moved)
        system.installed = [claude]
        #expect(receiver.nextApp == claude)
        await receiver.turnOff()
        #expect(system.current == claude)
    }

    @Test func withoutAnyAppToReturnToTheUserIsTold() async throws {
        let first = try receiver()
        await first.turnOn()
        system.installed = []
        await first.turnOff()
        #expect(first.status == .notReturned && first.needsUser && !first.isOn)
        // The next start tries again.
        system.installed = [tool]
        let second = try receiver()
        await second.start()
        #expect(second.status == .off && system.current == tool)
    }

    @Test func noAppHadTheLinks() async throws {
        system.current = nil
        let receiver = try receiver()
        await receiver.turnOn()
        #expect(receiver.status == .receiving)
        await receiver.turnOff()
        #expect(system.current == claude)
    }

    @Test func linksAreTakenAgainAfterClaudeStarts() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        system.onAppStart?(claude.bundleID)
        system.current = copy
        system.onActivity?()
        #expect(receiver.status == .regaining && !receiver.needsUser)
        await system.passTime()
        #expect(receiver.status == .receiving && system.changes.count == 2)
        // Claude can be slow, so we look a second time.
        system.current = copy
        await system.passTime()
        #expect(receiver.status == .receiving && system.changes.count == 3)
        #expect(system.waits == LinkReceiver.regainDelays)
        #expect(receiver.nextApp == tool)
    }

    @Test func severalStartsOfClaudeCountAsOne() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        for _ in 0..<4 {
            system.onAppStart?(claude.bundleID)
            await Task.yield()
        }
        system.current = claude
        await system.passTime()
        #expect(system.changes.count == 2 && receiver.status == .receiving)
    }

    @Test func weDoNotFightWithAnotherApp() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        system.current = another
        for _ in 0..<5 {
            system.onActivity?()
            system.onAppStart?(claude.bundleID)
            await system.passTime()
        }
        #expect(receiver.status == .taken(by: another) && receiver.needsUser)
        #expect(system.changes.count == 1)
        // The user decides, and the links then go back to the app that had them.
        await receiver.turnOn()
        #expect(receiver.status == .receiving && receiver.nextApp == another)
    }

    @Test func anotherAppThatTakesTheLinksWhileClaudeStartsKeepsThem() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        system.onAppStart?(claude.bundleID)
        system.current = another
        await system.passTime()
        await system.passTime()
        #expect(receiver.status == .taken(by: another) && system.changes.count == 1)
    }

    @Test func claudeTakingTheLinksLaterIsOnlyReported() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        system.current = claude
        system.onActivity?()
        await system.passTime()
        #expect(receiver.status == .taken(by: claude) && system.changes.count == 1)
        // Its next start is a new reason to take them.
        system.onAppStart?(claude.bundleID)
        await system.passTime()
        #expect(receiver.status == .receiving)
    }

    @Test func turningOffKeepsTheLinksOfAnotherApp() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        system.current = another
        await receiver.turnOff()
        #expect(receiver.status == .off && system.current == another && system.changes.count == 1)
    }

    @Test func turningOffStopsTakingThemAgain() async throws {
        let receiver = try receiver()
        await receiver.turnOn()
        system.onAppStart?(claude.bundleID)
        await receiver.turnOff()
        system.current = claude
        await system.passTime()
        #expect(system.current == claude && receiver.status == .off)
    }

    @Test func refusalOfMacOSIsShown() async throws {
        system.refuses = true
        let receiver = try receiver()
        await receiver.turnOn()
        #expect(receiver.status == .refused && receiver.needsUser)
        system.refuses = false
        await receiver.turnOn()
        #expect(receiver.status == .receiving && receiver.nextApp == tool)
        system.refuses = true
        await receiver.turnOff()
        #expect(receiver.status == .notReturned)
        #expect(try saved().isHolding && saved().previousApp == tool)
    }

    @Test func withoutSavingNothingIsTaken() async throws {
        try SettingsFile(folder: temporary.url).write(PrivateSettings())
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: temporary.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporary.url.path) }
        let receiver = try receiver()
        await receiver.turnOn()
        #expect(receiver.status == .notSaved && !receiver.isOn && system.changes.isEmpty)
    }

    @Test func buildWithoutTheSchemeNeverTakesLinks() async throws {
        system.declared = []
        try save(on: true, holding: false, previous: nil)
        let receiver = try receiver()
        await receiver.start()
        await receiver.turnOn()
        #expect(receiver.status == .unavailable && system.changes.isEmpty)
        // Another build of our app has the links, and it returns them itself.
        try save(on: true, holding: true, previous: tool)
        system.current = system.ownApp
        let second = try self.receiver()
        await second.stop()
        #expect(system.changes.isEmpty)
        #expect(try saved().isHolding)
    }

    @Test func quickClicksOnTheSwitchEndInTheLastState() async throws {
        let receiver = try receiver()
        async let on: Void = receiver.turnOn()
        async let off: Void = receiver.turnOff()
        async let again: Void = receiver.turnOn()
        _ = await (on, off, again)
        #expect(receiver.isOn == (system.current == system.ownApp))
        await receiver.stop()
        #expect(system.current == tool)
    }

    @Test func appNamesComeFromTheirPlace() {
        #expect(copy.name == "Claude Work")
        #expect(LinkApp(bundleID: "x", path: "/x/Tool").name == "Tool")
    }
}

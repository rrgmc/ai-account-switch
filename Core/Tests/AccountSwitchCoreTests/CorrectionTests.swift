import Foundation
import Testing
@testable import AccountSwitchCore

@MainActor
struct CorrectionTests {
    let all: ManagedAccounts
    let work = ManagedAccounts.workCopy

    init() throws { all = try ManagedAccounts() }

    @Test func wrongStartIsQuitAndOpenedWithBothFolders() async {
        let wrong = all.runtime.startWithoutFolder(work)
        all.change()
        await settle()
        #expect(all.runtime.stopped == [wrong.pid])
        #expect(all.runtime.opened.map(\.path) == [work])
        #expect(all.runtime.opened[0].settings.arguments == ["--user-data-dir=\(account("work").appFolder)"])
        #expect(all.runtime.opened[0].settings.environment == ["CLAUDE_CONFIG_DIR": account("work").codeFolder])
        #expect(all.directory.openAccounts[all.id("work")] != nil)
        #expect(all.corrector.uncorrected.isEmpty)
        #expect(all.presenter.messages.last?.title == "Work is open with its own folders")
        // More news about the same processes changes nothing.
        all.change()
        await settle()
        #expect(all.runtime.opened.count == 1)
    }

    @Test func otherProcessesAreLeftAlone() async {
        all.runtime.startWithoutFolder(ManagedAccounts.toolCopy)
        all.runtime.startWithoutFolder("/Applications/Claude.app")
        all.runtime.startWithoutFolder(FakeCopies.folder + "/Claude Unknown.app")
        // macOS doesn't let us read this one.
        all.runtime.running.append(ObservedProcess(app: "claude", pid: 90, appPath: work, details: nil))
        // Started with a folder, by somebody who meant it.
        all.runtime.start("other", app: work)
        // A helper, and a process with a variable that we don't know how to read.
        all.runtime.running.append(ObservedProcess(
            app: "claude", pid: 91, appPath: work, details: details(pid: 91, app: work, arguments: ["--type=gpu"])))
        all.runtime.running.append(ObservedProcess(
            app: "claude", pid: 92, appPath: work,
            details: details(pid: 92, app: work, environment: ["CLAUDE_USER_DATA_DIR": "/x"])))
        all.change()
        await settle()
        #expect(all.runtime.stopped.isEmpty)
        #expect(all.runtime.opened.isEmpty)
        #expect(all.presenter.messages.isEmpty)
    }

    @Test func editedSettingsCannotMakeAnotherCopyOurs() async throws {
        try all.directory.settings.update {
            $0.copies["client"] = OwnCopy(path: ManagedAccounts.toolCopy, icon: nil)
        }
        all.runtime.startWithoutFolder(ManagedAccounts.toolCopy)
        all.change()
        await settle()
        #expect(all.runtime.stopped.isEmpty)
    }

    @Test func stopsAfterTwoCorrectionsInAMinute() async {
        for _ in 0..<2 {
            all.runtime.running = []
            all.runtime.startWithoutFolder(work)
            all.change()
            await settle()
        }
        #expect(all.runtime.stopped.count == 2)
        all.runtime.running = []
        all.runtime.startWithoutFolder(work)
        all.time += .seconds(59)
        all.change()
        await settle()
        #expect(all.runtime.stopped.count == 2)
        #expect(all.corrector.uncorrected == [all.id("work")])
        #expect(all.presenter.messages.last?.title == "Work keeps opening with the wrong account")
        #expect(all.presenter.messages.last?.lifetime == .untilClosed)
        // The same process isn't corrected later either.
        all.time += .seconds(120)
        all.change()
        await settle()
        #expect(all.runtime.stopped.count == 2)
        // A new one is.
        all.runtime.running = []
        all.runtime.startWithoutFolder(work)
        all.change()
        await settle()
        #expect(all.runtime.stopped.count == 3)
        #expect(all.corrector.uncorrected.isEmpty)
    }

    @Test func limitCountsEachAccountByItself() {
        var limit = CorrectionLimit()
        let now = ContinuousClock.now, work = account("work").key, client = account("client").key
        let results = [
            limit.allows(work, at: now), limit.allows(work, at: now), limit.allows(work, at: now + .seconds(59)),
            limit.allows(client, at: now), limit.allows(work, at: now + .seconds(60)),
        ]
        #expect(results == [true, true, false, true, true])
    }

    @Test func clickCorrectsAfterTheLimit() async {
        for _ in 0..<3 {
            all.runtime.running = []
            all.runtime.startWithoutFolder(work)
            all.change()
            await settle()
        }
        all.coordinator.show(all.id("work"))
        all.coordinator.show(all.id("work"))
        await settle()
        #expect(all.runtime.stopped.count == 3)
        #expect(all.directory.openAccounts[all.id("work")] != nil)
        #expect(all.corrector.uncorrected.isEmpty)
    }

    @Test func oldWrongStartWaitsForTheUser() async {
        all.runtime.startWithoutFolder(work, startedAt: 0)
        all.date = Date(timeIntervalSince1970: 121)
        all.change()
        await settle()
        #expect(all.runtime.stopped.isEmpty)
        #expect(all.presenter.messages.last?.title == "Work shows another account")
        all.coordinator.show(all.id("work"))
        await settle()
        #expect(all.runtime.stopped.count == 1)
        #expect(all.runtime.opened.map(\.path) == [work])
    }

    @Test func processThatDoesNotQuitIsReported() async {
        let wrong = all.runtime.startWithoutFolder(work)
        all.runtime.stubborn = [wrong.pid]
        all.change()
        await settle()
        #expect(all.runtime.stopped == [wrong.pid])
        #expect(all.runtime.opened.isEmpty)
        #expect(all.presenter.messages.last?.title == "Work didn't open")
        #expect(all.presenter.messages.last?.detail?.contains("still open with the wrong folders") == true)
        #expect(all.corrector.uncorrected == [all.id("work")])
        all.change()
        await settle()
        #expect(all.runtime.stopped.count == 1)
    }

    @Test func reusedProcessIDIsNotQuit() async {
        let wrong = all.runtime.startWithoutFolder(work)
        all.change()
        // The process stopped, and another one got its ID before we could act.
        all.runtime.running = [ObservedProcess(
            app: "claude", pid: wrong.pid, appPath: "/Applications/Claude.app",
            details: details(pid: wrong.pid, started: 999))]
        await settle()
        #expect(all.runtime.stopped.isEmpty)
        #expect(all.runtime.opened.map(\.path) == [work])
    }

    @Test func processThatStopsByItselfIsStillReplaced() async {
        // Claude does this when the default account is open, because both would use one folder.
        all.runtime.startWithoutFolder(work)
        all.change()
        all.runtime.running = []
        await settle()
        #expect(all.runtime.stopped.isEmpty)
        #expect(all.runtime.opened.map(\.path) == [work])
    }

    @Test func linkArrivesAfterACorrection() async {
        all.runtime.startWithoutFolder(work)
        all.change()
        all.coordinator.receive(RawLink("ai-account-switch://open/work/claude://claude.ai/chat/1"))
        await settle()
        #expect(all.runtime.opened.count == 1)
        #expect(all.runtime.sent.map(\.link) == ["claude://claude.ai/chat/1"])
        #expect(all.runtime.sent.map(\.pid) == [all.directory.openAccounts[all.id("work")]?.pid])
    }

    @Test func wrongStartWhileALinkOpensTheAccount() async {
        all.coordinator.receive(RawLink("ai-account-switch://open/work/claude://claude.ai/chat/1"))
        await Task.yield()
        let wrong = all.runtime.startWithoutFolder(work)
        all.change()
        await settle()
        #expect(all.runtime.stopped == [wrong.pid])
        #expect(all.runtime.opened.count == 1)
        #expect(all.runtime.sent.count == 1)
        #expect(all.runtime.running.count == 1)
    }

    @Test func openAccountComesForwardAfterACorrection() async {
        all.runtime.start("work", app: work)
        all.runtime.startWithoutFolder(work)
        all.change()
        await settle()
        #expect(all.runtime.opened.isEmpty)
        #expect(all.runtime.running.count == 1)
        #expect(all.runtime.forward == [all.directory.openAccounts[all.id("work")]?.pid])
    }

    @Test func copyIsRefreshedDuringTheCorrection() async {
        all.copies.original = 2
        all.runtime.startWithoutFolder(work)
        all.change()
        await settle()
        #expect(all.copies.versions[work] == 2)
        #expect(all.directory.openAccounts[all.id("work")] != nil)
    }

    @Test func quittingFinishesTheCorrection() async {
        all.runtime.startWithoutFolder(work)
        all.change()
        await settle(2)
        all.coordinator.stop()
        all.corrector.stop()
        await all.opener.finish()
        await all.manager.stop()
        #expect(all.runtime.opened.map(\.path) == [work])
        all.runtime.running = []
        all.runtime.startWithoutFolder(work)
        all.change()
        await settle()
        #expect(all.runtime.stopped.count == 1)
    }
}

@MainActor
struct GeneralSettingsTests {
    final class FakeLoginItem: LoginItem {
        struct Refused: Error {}
        var status = LoginItemStatus.off
        var afterRegistering = LoginItemStatus.on
        var fails = false

        func register() throws {
            if !fails { status = afterRegistering }
            if fails || afterRegistering != .on { throw Refused() }
        }

        func unregister() throws {
            if fails { throw Refused() }
            status = .off
        }
    }

    @Test func loginItemFollowsMacOS() {
        let item = FakeLoginItem(), login = StartAtLogin(item: item)
        login.set(true)
        #expect(login.status == .on && !login.hasFailed)
        item.status = .off
        login.check()
        #expect(login.status == .off)
        item.afterRegistering = .needsApproval
        login.set(true)
        #expect(login.status == .needsApproval && !login.hasFailed)
        item.fails = true
        item.status = .off
        login.set(true)
        #expect(login.status == .off && login.hasFailed)
        item.fails = false
        login.set(false)
        #expect(!login.hasFailed)
    }

    @Test func setupGoesThroughEachStepOnce() {
        var finished = 0
        let setup = SetupModel { finished += 1 }
        setup.back()
        var steps = [setup.step]
        while !setup.isLast {
            setup.next()
            steps.append(setup.step)
        }
        #expect(steps == SetupModel.Step.allCases)
        #expect(finished == 0)
        setup.next()
        #expect(finished == 1)
        #expect(SetupModel.isNeeded(isSetUp: false, startedByLink: false))
        #expect(!SetupModel.isNeeded(isSetUp: false, startedByLink: true))
        #expect(!SetupModel.isNeeded(isSetUp: true, startedByLink: false))
    }

    @Test func updatesNeedAFeedAndAKey() {
        let key = Data(repeating: 7, count: 32).base64EncodedString(), feed = "https://example.com/appcast.xml"
        #expect(UpdateSource(feed: feed, publicKey: key, build: .real) == .feed(URL(string: feed)!))
        #expect(UpdateSource(feed: feed, publicKey: key, build: .test) == .testBuild)
        for (feed, key) in [("", ""), (feed, ""), ("", key), ("http://example.com/x", key), (feed, "short"), ("https:", key)] {
            #expect(UpdateSource(feed: feed, publicKey: key, build: .real) == .notConfigured)
        }
        #expect(UpdateSource(feed: nil, publicKey: nil, build: .real) == .notConfigured)
    }

    @Test func aTestOfUpdatesTakesOnlyAFeedOnThisMac() {
        let key = Data(repeating: 7, count: 32).base64EncodedString(), feed = "http://localhost:8000/appcast.xml"
        #expect(UpdateSource(feed: feed, publicKey: key, build: .testOfUpdates) == .feed(URL(string: feed)!))
        for feed in ["https://example.com/appcast.xml", "http://example.com/appcast.xml", "http://localhost.example.com/x"] {
            #expect(UpdateSource(feed: feed, publicKey: key, build: .testOfUpdates) == .notConfigured)
        }
    }
}

@MainActor
struct ControlAccessTests {
    @Test func macOSAsksOnlyAfterAClick() async throws {
        let all = try ManagedAccounts()
        let access = ControlAccess(directory: all.directory, runtime: all.runtime)
        await access.check()
        #expect(access.status == .noOpenAccount)
        all.runtime.permissionNow = .notAsked
        all.runtime.permissionAfterAsking = .denied
        all.runtime.start("work", app: ManagedAccounts.workCopy)
        await access.check()
        #expect(access.status == .notAsked)
        #expect(all.runtime.asked == 0)
        await access.ask()
        #expect(access.status == .denied)
        #expect(all.runtime.asked == 1)
    }
}

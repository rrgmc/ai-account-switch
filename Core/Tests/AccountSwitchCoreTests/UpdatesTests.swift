import Foundation
import Testing
import UpdateCheck
@testable import AccountSwitchCore

@MainActor
final class UpdatesTests {
    private let temporary: TemporaryFolder
    private var log: [String] = []

    init() throws { temporary = try TemporaryFolder() }

    private nonisolated static func result(_ version: String?, _ state: UpdateCheckState) -> UpdateChecker.Result {
        guard let version else { return .init(outcome: .failed(.noAnswer), state: state) }
        var state = state
        state.lastCheck = .now
        return .init(
            outcome: .upToDate, state: state,
            manifest: #"{"schema": 1, "version": "\#(version)", "url": "https://example.com/r"}"#)
    }

    /// One start of the app. `found` is the version in the manifest, or nil when the check fails.
    private func started(_ current: String = "1.0.0", finds found: String? = "1.1.0") throws -> Updates {
        let store = SettingsStore(file: SettingsFile(folder: temporary.url))
        try store.load()
        return Updates(currentVersion: current, settings: store, log: { [weak self] in self?.log.append($0) }) { state, _ in
            Self.result(found, state)
        }
    }

    @Test func aFoundVersionOutlastsANewStart() async throws {
        let updates = try started()
        #expect(updates.newest == nil)
        await updates.checkIfDue()
        #expect(updates.announced?.version == "1.1.0" && updates.answer == .none)
        #expect(try started().announced?.version == "1.1.0")
        // The user has installed it.
        #expect(try started("1.1.0").newest == nil)
    }

    @Test func aSkippedVersionStaysInTheSettings() async throws {
        let updates = try started()
        await updates.check()
        updates.skip()
        #expect(updates.announced == nil && updates.newest?.version == "1.1.0")
        let later = try started(finds: "1.2.0")
        #expect(later.announced == nil && later.newest?.version == "1.1.0")
        await later.check()
        #expect(later.announced?.version == "1.2.0")
    }

    @Test func onlyACheckThatTheUserAskedForAnswers() async throws {
        let updates = try started(finds: nil)
        await updates.checkIfDue()
        #expect(updates.answer == .none)
        await updates.check()
        #expect(updates.answer == .failed)
        #expect(log.last == "Looking for a newer version failed: noAnswer")
        let current = try started(finds: "1.0.0")
        await current.check()
        #expect(current.answer == .upToDate)
    }

    @Test func aFailureForgetsNothing() async throws {
        await (try started()).check()
        let updates = try started(finds: nil)
        await updates.check()
        #expect(updates.answer == .failed && updates.newest?.version == "1.1.0")
    }

    @Test func theSwitchIsSaved() throws {
        #expect(try started().checksAutomatically)
        try started().checksAutomatically = false
        #expect(try !started().checksAutomatically)
    }

    @Test func aChangeDuringACheckStays() async throws {
        let store = SettingsStore(file: SettingsFile(folder: temporary.url))
        let (answers, answer) = AsyncStream.makeStream(of: Void.self)
        let updates = Updates(currentVersion: "1.0.0", settings: store, log: { _ in }) { state, _ in
            for await _ in answers { break }
            return Self.result("1.1.0", state)
        }
        let automatic = Task { await updates.checkIfDue() }
        await Task.yield()
        // The running check answers this one too.
        await updates.check()
        #expect(updates.answer == .checking)
        updates.checksAutomatically = false
        answer.yield()
        await automatic.value
        #expect(!updates.checksAutomatically && updates.newest?.version == "1.1.0" && updates.answer == .none)
    }

    @Test func aBuildWithoutAnAddressNeverLooks() async throws {
        let store = SettingsStore(file: SettingsFile(folder: temporary.url))
        let updates = Updates(manifest: nil, currentVersion: "1.0.0", settings: store, log: { _ in })
        #expect(!updates.canCheck)
        await updates.run()
        #expect(store.value == PrivateSettings())
    }
}

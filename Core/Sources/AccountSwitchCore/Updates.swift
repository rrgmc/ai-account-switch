import Foundation
import Observation
import UpdateCheck

/// What we remember about newer versions of our app.
public struct UpdateSettings: Codable, Equatable, Sendable {
    public var state = UpdateCheckState()
    /// The last manifest, so that a newer version is still known after a new start.
    public var manifest: String?

    public init() {}

    private enum CodingKeys: String, CodingKey { case state, manifest }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? values.decode(UpdateCheckState.self, forKey: .state)) ?? UpdateCheckState()
        manifest = try? values.decode(String.self, forKey: .manifest)
    }
}

/// Says when a newer version of our app is out. The user downloads and installs it.
@MainActor @Observable
public final class Updates {
    /// What a check that the user asked for has to say. An automatic check says nothing.
    public enum Answer: Equatable, Sendable {
        case none, checking, upToDate, failed
    }

    public typealias Check = @Sendable (UpdateCheckState, UpdateTrigger) async -> UpdateChecker.Result

    public let currentVersion: String
    public private(set) var answer = Answer.none

    private let settings: SettingsStore
    /// Nil when this build has no address of a manifest. It then never looks for a newer version.
    @ObservationIgnored private let runCheck: Check?
    @ObservationIgnored private let log: (String) -> Void
    @ObservationIgnored private var isChecking = false

    public init(
        currentVersion: String, settings: SettingsStore, log: @escaping (String) -> Void, check: Check?
    ) {
        self.currentVersion = currentVersion
        self.settings = settings
        self.log = log
        runCheck = check
    }

    public convenience init(
        manifest: URL?, currentVersion: String, settings: SettingsStore, log: @escaping (String) -> Void
    ) {
        var check: Check?
        if let manifest {
            let checker = UpdateChecker(appName: "ai-account-switch", currentVersion: currentVersion, manifest: manifest)
            check = { state, trigger in await checker.check(state, trigger) }
        }
        self.init(currentVersion: currentVersion, settings: settings, log: log, check: check)
    }

    /// Whether this build can look for a newer version.
    public var canCheck: Bool { runCheck != nil }

    public var checksAutomatically: Bool {
        get { settings.value.updates.state.isEnabled }
        set { change { $0.state.isEnabled = newValue } }
    }

    /// The newest version that we know, when it is newer than this one. Also one that the user skipped.
    public var newest: Update? { update(.manual) }

    /// The newest version, unless the user skipped it. The menu bar shows this one.
    public var announced: Update? { update(.automatic) }

    /// Looks now, because the user asked.
    public func check() async {
        answer = .checking
        await check(.manual)
    }

    /// Looks when a day has passed since the last time.
    public func checkIfDue() async { await check(.automatic) }

    /// Looks once a day while the app runs.
    public func run() async {
        guard canCheck else { return }
        while !Task.isCancelled {
            await checkIfDue()
            try? await Task.sleep(for: .seconds(60 * 60), tolerance: .seconds(10 * 60))
        }
    }

    /// Never announces the newest version again.
    public func skip() {
        guard let newest else { return }
        change { $0.state.skippedVersion = newest.version }
    }

    private func update(_ trigger: UpdateTrigger) -> Update? {
        let saved = settings.value.updates
        guard canCheck, let manifest = saved.manifest.flatMap(UpdateManifest.init) else { return nil }
        return Update(manifest, currentVersion: currentVersion, state: saved.state, trigger: trigger)
    }

    private func check(_ trigger: UpdateTrigger) async {
        // The check that is running answers for both.
        guard let runCheck, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let result = await runCheck(settings.value.updates.state, trigger)
        if let manifest = result.manifest {
            // The user can have changed the other fields in the meantime.
            change {
                $0.state.lastCheck = result.state.lastCheck
                $0.manifest = manifest
            }
        }
        switch result.outcome {
        case .notDue: break
        case .upToDate: log("Looked for a newer version: none")
        case .available: log("Looked for a newer version: found one")
        case .failed(let problem): log("Looking for a newer version failed: \(problem)")
        }
        guard answer == .checking else { return }
        answer = if case .failed = result.outcome { .failed } else { newest == nil ? .upToDate : .none }
    }

    private func change(_ change: (inout UpdateSettings) -> Void) {
        do {
            // On a full disk, this lasts until the app quits.
            try settings.update(keepsUnsaved: true) { change(&$0.updates) }
        } catch {
            log("The settings for updates weren't saved")
        }
    }
}

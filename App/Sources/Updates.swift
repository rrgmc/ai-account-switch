import AccountSwitchCore
import Foundation
import Observation
import Sparkle

/// Looks for updates of our own app with Sparkle, when this build has a feed address and a key.
@MainActor @Observable
final class Updates {
    let source: UpdateSource
    /// Nil when this build has no updates. Sparkle then never starts.
    @ObservationIgnored private var sparkle: SPUStandardUpdaterController?
    var checksAutomatically: Bool {
        didSet { sparkle?.updater.automaticallyChecksForUpdates = checksAutomatically }
    }

    /// Without `starts`, this only looks like the real one, for the pictures of the windows.
    init(source: UpdateSource, starts: Bool = true) {
        self.source = source
        checksAutomatically = !starts
        guard starts, case .feed = source else { return }
        let sparkle = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.sparkle = sparkle
        checksAutomatically = sparkle.updater.automaticallyChecksForUpdates
    }

    /// The source in the Info.plist of this build.
    convenience init(isDemo: Bool) {
        #if DEBUG
        let isTestBuild = true
        #else
        let isTestBuild = isDemo
        #endif
        func value(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        self.init(source: UpdateSource(
            feed: value("SUFeedURL"), publicKey: value("SUPublicEDKey"), isTestBuild: isTestBuild))
    }

    func check() { sparkle?.checkForUpdates(nil) }
}

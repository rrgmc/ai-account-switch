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
    /// Sparkle keeps only a weak reference.
    @ObservationIgnored private var installer: InstallAtOnce?
    var checksAutomatically: Bool {
        didSet { sparkle?.updater.automaticallyChecksForUpdates = checksAutomatically }
    }

    /// Without `starts`, this only looks like the real one, for the pictures of the windows.
    init(source: UpdateSource, starts: Bool = true, installsAtOnce: Bool = false) {
        self.source = source
        checksAutomatically = !starts
        guard starts, case .feed = source else { return }
        installer = installsAtOnce ? InstallAtOnce() : nil
        let sparkle = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: installer, userDriverDelegate: nil)
        self.sparkle = sparkle
        checksAutomatically = sparkle.updater.automaticallyChecksForUpdates
    }

    /// The source in the Info.plist of this build.
    convenience init(demo: LaunchOptions.Demo?) {
        let build: UpdateSource.Build
        if demo?.testsUpdates == true {
            build = .testOfUpdates
        } else {
            #if DEBUG
            build = .test
            #else
            build = demo == nil ? .real : .test
            #endif
        }
        func value(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
        self.init(source: UpdateSource(
            feed: value("SUFeedURL"), publicKey: value("SUPublicEDKey"), build: build),
            installsAtOnce: build == .testOfUpdates)
    }

    func check() { sparkle?.checkForUpdates(nil) }
}

/// For the test of an update. An update that Sparkle downloaded by itself normally waits until the
/// user quits. This installs it at once, and the app starts again.
private final class InstallAtOnce: NSObject, SPUUpdaterDelegate {
    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        immediateInstallHandler()
        return true
    }
}

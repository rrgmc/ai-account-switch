import AccountSwitchCore
import AppKit

/// Reads and changes the default app for one scheme in macOS, and for no other scheme.
@MainActor
final class SystemDefaultApps: DefaultAppSystem {
    var onAppStart: ((String) -> Void)?
    var onActivity: (() -> Void)?
    let ownApp = LinkApp(bundleID: Bundle.main.bundleIdentifier ?? "", path: Bundle.main.bundlePath)
    private let scheme: String

    init(scheme: String) {
        self.scheme = scheme
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(self, selector: #selector(appChanged), name: name, object: nil)
        }
        // macOS doesn't tell us about a new default app, or about the start of a menu bar app that
        // takes the links.
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onActivity?() }
        }
        timer.tolerance = 15
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func appChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if notification.name == NSWorkspace.didLaunchApplicationNotification, let id = app?.bundleIdentifier {
            onAppStart?(id)
        } else {
            onActivity?()
        }
    }

    func canReceive(_ scheme: String) -> Bool {
        guard scheme == self.scheme else { return false }
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        return types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains(scheme) == true }
    }

    func defaultApp(for scheme: String) -> LinkApp? {
        guard scheme == self.scheme, let link = URL(string: "\(scheme)://x") else { return nil }
        return NSWorkspace.shared.urlForApplication(toOpen: link).flatMap(Self.app)
    }

    func setDefaultApp(_ app: LinkApp, for scheme: String) async {
        guard scheme == self.scheme else { return }
        do {
            try await NSWorkspace.shared.setDefaultApplication(
                at: URL(filePath: app.path), toOpenURLsWithScheme: scheme)
        } catch {
            Log.write("Changing the default app failed: \((error as NSError).code)")
        }
    }

    func app(at path: String) -> LinkApp? { Self.app(at: URL(filePath: path)) }

    func app(bundleID: String) -> LinkApp? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).flatMap(Self.app)
    }

    func wait(_ time: Duration) async { try? await Task.sleep(for: time) }

    private static func app(at url: URL) -> LinkApp? {
        guard FileManager.default.fileExists(atPath: url.path), let id = Bundle(url: url)?.bundleIdentifier
        else { return nil }
        return LinkApp(bundleID: id, path: url.path)
    }
}

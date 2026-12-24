import AppKit

/// Stands in for Claude or ChatGPT in delivery tests. It reads its data folder as they do, and writes each
/// link that it receives to `received-links` there, one per line. `events` says what happened when.
///
/// It doesn't quit while a file called `refuses-to-quit` is there.
@MainActor
final class Target: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let folder: URL = {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Link Target"
        let fallback = URL.temporaryDirectory.appending(path: name)
        if name.contains("ChatGPT") {
            let variable = ProcessInfo.processInfo.environment["CODEX_ELECTRON_USER_DATA_PATH"] ?? ""
            return variable.isEmpty ? fallback : URL(filePath: variable)
        }
        let prefix = "--user-data-dir="
        let argument = CommandLine.arguments.last { $0.hasPrefix(prefix) }?.dropFirst(prefix.count)
        return argument.map { URL(filePath: String($0)) } ?? fallback
    }()

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(receive(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = folder.lastPathComponent
        window.contentView = NSTextField(labelWithString: "Stands in for another app in tests.")
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        note("shown")
    }

    func applicationDidBecomeActive(_ notification: Notification) { note("active") }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        FileManager.default.fileExists(atPath: folder.appending(path: "refuses-to-quit").path)
            ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { note("quit") }

    @objc private func receive(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let link = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue else { return }
        append(link + "\n", to: "received-links")
        note("link")
    }

    /// With the time in milliseconds.
    private func note(_ name: String) {
        append("\(name) \(getpid()) \(Int(Date().timeIntervalSince1970 * 1000))\n", to: "events")
    }

    private func append(_ text: String, to name: String) {
        let file = folder.appending(path: name)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = (try? Data(contentsOf: file)) ?? Data()
        try? (old + Data(text.utf8)).write(to: file)
    }
}

let app = NSApplication.shared
let target = Target()
app.delegate = target
app.setActivationPolicy(.regular)
app.run()

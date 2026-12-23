import AppKit

/// Stands in for Claude in delivery tests. It reads its data folder as Claude does, and writes each
/// link that it receives to `received-links` there, one per line.
@MainActor
final class Target: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let folder: URL = {
        let prefix = "--user-data-dir="
        let argument = CommandLine.arguments.last { $0.hasPrefix(prefix) }?.dropFirst(prefix.count)
        return argument.map { URL(filePath: String($0)) } ?? URL.temporaryDirectory.appending(path: "Link Target")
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
        window.contentView = NSTextField(labelWithString: "Stands in for Claude in tests.")
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func applicationDidBecomeActive(_ notification: Notification) { append("active\n", to: "events") }

    @objc private func receive(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let link = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue else { return }
        append(link + "\n", to: "received-links")
        append("link\n", to: "events")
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

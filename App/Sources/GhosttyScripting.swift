import AccountSwitchCore
import AppKit

/// Opens a window of Ghostty through its scripting, which came with Ghostty 1.3.0. macOS asks the user
/// once for permission. The codes are from the file `Ghostty.sdef` in the app.
@MainActor
struct GhosttyScripting {
    static let bundleID = "com.mitchellh.ghostty"
    private nonisolated static let suite: AEEventClass = code("Ghst")
    private nonisolated static let newWindow: AEEventID = code("NWin")
    private nonisolated static let configuration: AEKeyword = code("GNwS")
    private nonisolated static let command: AEKeyword = code("GScC")
    private nonisolated static let folder: AEKeyword = code("GScD")
    /// How long Ghostty may take to start, and to answer.
    private nonisolated static let limit: Duration = .seconds(10)

    let app: URL
    let mayAskForPermission: Bool

    /// False when Ghostty can't do it, such as an old version, or without the permission.
    func openWindow(running line: String, in folder: String) async -> Bool {
        guard let ghostty = await running() else { return false }
        let pid = ghostty.processIdentifier
        var permission = await SystemRuntime.permission(for: pid, Self.suite, Self.newWindow, ask: false)
        if permission == .notAsked, mayAskForPermission {
            permission = await SystemRuntime.permission(for: pid, Self.suite, Self.newWindow, ask: true)
        }
        guard permission == .granted else {
            Log.write("Ghostty can't be controlled without the permission")
            return false
        }
        let problem = await Self.send(line, folder, to: pid)
        guard problem == 0 else {
            Log.write("Ghostty's scripting failed: \(problem)")
            return false
        }
        if !NSApp.isActive { NSApp.activate() }
        NSApp.yieldActivation(to: ghostty)
        ghostty.activate(from: .current, options: [])
        return true
    }

    /// Starts Ghostty when needed, without its usual first window.
    private func running() async -> NSRunningApplication? {
        let found = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first
        var ghostty = found
        if ghostty == nil {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.addsToRecentItems = false
            configuration.arguments = ["--initial-window=false"]
            ghostty = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        }
        guard let ghostty else { return nil }
        let end = ContinuousClock.now + Self.limit
        while !ghostty.isFinishedLaunching {
            guard !ghostty.isTerminated, ContinuousClock.now < end else { return nil }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return ghostty
    }

    /// Gives 0, or the number of the error. Its text could contain the folder.
    private nonisolated static func send(_ line: String, _ folder: String, to pid: Int32) async -> Int {
        await withCheckedContinuation { continuation in
            // This waits for the answer.
            DispatchQueue.global(qos: .userInitiated).async {
                let settings = NSAppleEventDescriptor.record()
                settings.setDescriptor(NSAppleEventDescriptor(string: line), forKeyword: command)
                settings.setDescriptor(NSAppleEventDescriptor(string: folder), forKeyword: Self.folder)
                let event = NSAppleEventDescriptor.appleEvent(
                    withEventClass: suite, eventID: newWindow,
                    targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                    returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
                event.setParam(settings, forKeyword: configuration)
                do {
                    let answer = try event.sendEvent(
                        options: [.waitForReply, .neverInteract], timeout: TimeInterval(limit.components.seconds))
                    let problem = answer.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))
                    continuation.resume(returning: Int(problem?.int32Value ?? 0))
                } catch {
                    continuation.resume(returning: (error as NSError).code)
                }
            }
        }
    }

    private nonisolated static func code(_ text: StaticString) -> UInt32 {
        text.withUTF8Buffer { $0.reduce(0) { $0 << 8 | UInt32($1) } }
    }
}

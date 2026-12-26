import AccountSwitchCore
import AppKit

/// Opens the real terminals. They run a `.command` file that they are asked to open, which needs no
/// permission to control them. Ghostty asks about each such file, so its scripting comes first.
@MainActor
final class SystemTerminals: TerminalSystem {
    /// Holds the files that the terminals run. macOS cleans the temporary folder, and only the user can read it.
    private let folder: URL

    private let mayAskForPermission: Bool

    /// Without `mayAskForPermission`, macOS never asks the user whether we may control Ghostty.
    init(mayAskForPermission: Bool, folder: URL = URL.temporaryDirectory.appending(path: "AI Account Switch Terminal", directoryHint: .isDirectory)) {
        self.mayAskForPermission = mayAskForPermission
        self.folder = folder
    }

    private func app(_ terminal: TerminalApp) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: terminal.bundleID)
    }

    func isInstalled(_ terminal: TerminalApp) -> Bool { app(terminal) != nil }

    func isFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// Reads the keyboard now. It works while another app is in front, and needs no permission.
    var isChoiceKeyDown: Bool { NSEvent.modifierFlags.contains(.option) }

    func run(_ command: TerminalCommand, in terminal: TerminalApp) async throws(TerminalFailure) {
        guard let app = app(terminal) else { throw .notOpened(Int(fnfErr)) }
        let file = try command.write(to: folder)
        if terminal.bundleID == GhosttyScripting.bundleID {
            let ghostty = GhosttyScripting(app: app, mayAskForPermission: mayAskForPermission)
            if await ghostty.openWindow(running: TerminalCommand.line(running: file), in: command.folderPath) { return }
            Log.write("Ghostty gets a file to open")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: configuration)
        } catch {
            try? FileManager.default.removeItem(at: file)
            // Keep only the number, because the error could describe the file.
            throw .notOpened((error as NSError).code)
        }
    }
}

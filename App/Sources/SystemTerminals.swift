import AccountSwitchCore
import AppKit

/// Opens the real terminals. They run a `.command` file that they are asked to open, so this needs no
/// permission to control them.
@MainActor
final class SystemTerminals: TerminalSystem {
    /// Holds the files that the terminals run. macOS cleans the temporary folder, and only the user can read it.
    private let folder: URL

    init(folder: URL = URL.temporaryDirectory.appending(path: "AI Account Switch Terminal", directoryHint: .isDirectory)) {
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

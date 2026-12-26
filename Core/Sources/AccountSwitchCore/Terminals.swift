import Foundation
import Observation

/// A terminal app that opens a `.command` file by running it.
public struct TerminalApp: Hashable, Sendable, Identifiable {
    /// Saved in the settings.
    public let id: String
    public let name: String
    public let bundleID: String

    public init(id: String, name: String, bundleID: String) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
    }

    public static let all = [
        TerminalApp(id: "terminal", name: "Terminal", bundleID: "com.apple.Terminal"),
        TerminalApp(id: "iterm", name: "iTerm", bundleID: "com.googlecode.iterm2"),
        TerminalApp(id: "ghostty", name: "Ghostty", bundleID: "com.mitchellh.ghostty"),
    ]
}

/// Why no terminal opened. The cases carry no text from the system, because it could contain the folder.
public enum TerminalFailure: Error, Equatable, Sendable {
    case folderMissing
    case notWritten
    /// The number that macOS gave for the failure.
    case notOpened(Int)
}

/// The part of the system that knows and opens the terminals.
@MainActor
public protocol TerminalSystem: AnyObject {
    func isInstalled(_ terminal: TerminalApp) -> Bool
    func isFolder(_ path: String) -> Bool
    /// The user holds the Option key, to choose where a link opens.
    var isChoiceKeyDown: Bool { get }
    func run(_ command: TerminalCommand, in terminal: TerminalApp) async throws(TerminalFailure)
}

/// The terminal that the user chose for links with a folder.
@MainActor @Observable
public final class Terminals {
    @ObservationIgnored let system: any TerminalSystem
    private let settings: SettingsStore
    @ObservationIgnored private let log: (String) -> Void
    public private(set) var installed: [TerminalApp] = []

    public init(system: any TerminalSystem, settings: SettingsStore, log: @escaping (String) -> Void = { _ in }) {
        self.system = system
        self.settings = settings
        self.log = log
        check()
    }

    /// Looks again for the installed terminals.
    public func check() {
        let found = TerminalApp.all.filter(system.isInstalled)
        if found != installed { installed = found }
    }

    /// Nil when the user chose none, or when it isn't installed any more.
    public var chosen: TerminalApp? { installed.first { $0.id == settings.value.terminal } }

    public func choose(_ terminal: TerminalApp?) {
        do {
            try settings.update { $0.terminal = terminal?.id }
        } catch {
            log("The terminal can't be saved")
        }
    }
}

/// Runs an account's command-line program in a folder.
public struct TerminalCommand: Sendable, CustomStringConvertible, CustomReflectable {
    let account: Account
    let app: SupportedApp
    let folder: LinkFolder
    /// The code folder, or nil for the default one.
    let codeFolder: String?

    public init(account: Account, app: SupportedApp, folder: LinkFolder, catalog: AppCatalog) {
        self.account = account
        self.app = app
        self.folder = folder
        let isDefault = FolderKey(account.codeFolder) == FolderKey(catalog.defaultCodeFolder(of: app))
        codeFolder = isDefault ? nil : account.codeFolder
    }

    public var description: String { "\(app.command) for \(account.id)" }
    public var customMirror: Mirror { Mirror(self, children: ["redacted": description]) }

    /// The content of a `.command` file at `path`, which deletes itself when it runs.
    ///
    /// It first starts the user's own shell, because only that knows where the program is. The shell's
    /// settings can also choose an account, so everything about the account is set after they have loaded.
    /// The user's shell may not be like `sh`, so it only starts this file again.
    func script(at path: String) -> String {
        let again = Self.quoted("exec /bin/sh \(Self.quoted(path)) run")
        var lines = [
            "#!/bin/sh",
            "if [ \"$1\" != run ]; then",
            "  shell=${SHELL:-/bin/zsh}",
            // These take no other option together with -l.
            "  case \"$shell\" in */csh|*/tcsh) exec \"$shell\" -i -c \(again) ;; esac",
            "  exec \"$shell\" -l -i -c \(again)",
            "fi",
            "rm -f -- \(Self.quoted(path))",
            "stop() { printf '%s\\n' \"$1 Press Return to close.\"; read -r _; exit 1; }",
            "cd -- \(Self.quoted(folder.path)) || stop \"This folder can't be opened.\"",
        ]
        if !app.signInVariables.isEmpty { lines.append("unset \(app.signInVariables.joined(separator: " "))") }
        if case .variable(let name) = app.codeFolder {
            lines.append(codeFolder.map { "export \(name)=\(Self.quoted($0))" } ?? "unset \(name)")
        }
        let command = Self.quoted(app.command)
        lines += [
            "command -v \(command) >/dev/null 2>&1 || stop \(Self.quoted("The program \(app.command) isn't installed, or your shell doesn't find it."))",
            "\(command) || stop \(Self.quoted("The program \(app.command) ended with an error."))",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// Read it only to open the folder.
    public var folderPath: String { folder.path }

    /// What a terminal runs in place of opening the file.
    public static func line(running file: URL) -> String { "/bin/sh \(quoted(file.path))" }

    /// Text that a shell takes literally.
    static func quoted(_ text: String) -> String {
        "'" + text.replacing("'", with: "'\\''") + "'"
    }

    /// Writes the file, which only the user can read and run. The folder should be a temporary one, because
    /// the file stays when the terminal doesn't run it.
    public func write(to folder: URL) throws(TerminalFailure) -> URL {
        let file = folder.appendingPathComponent("\(account.id)-\(UUID().uuidString.prefix(8)).command")
        do {
            try PrivateFile(url: file).replace(with: Data(script(at: file.path).utf8), permissions: 0o700)
        } catch {
            throw .notWritten
        }
        return file
    }
}

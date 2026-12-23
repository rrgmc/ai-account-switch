import Foundation

/// What the app's arguments ask for.
public struct LaunchOptions: Equatable, Sendable {
    public struct Demo: Equatable, Sendable {
        /// Holds the demo's own `accounts.json` and home folder.
        public var folder: URL
        /// An app to use in place of Claude, to test delivery between real processes.
        public var target: URL?
        /// Write a PNG of each window to this folder, and quit.
        public var renderFolder: URL?
        /// Choose this account in each chooser, because a test can't press a key.
        public var choice: AccountID?
    }

    public enum Problem: Error, Equatable {
        case missingValue(String)
        case demoOptionWithoutDemo
        /// The demo must never touch the real accounts.
        case realFolder
    }

    /// Nil when the app works with the real accounts.
    public var demo: Demo?

    /// `realFolder` is the data folder of the real accounts.
    public init(arguments: [String], demoByDefault: Bool, realFolder: URL, temporaryFolder: URL) throws {
        func value(of name: String) throws -> String? {
            guard let index = arguments.firstIndex(of: name) else { return nil }
            guard arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--") else {
                throw Problem.missingValue(name)
            }
            return arguments[index + 1]
        }
        let folder = try value(of: "--demo-folder")
        let target = try value(of: "--demo-target")
        let render = try value(of: "--demo-render")
        let choice = try value(of: "--demo-choose")

        guard arguments.contains("--demo") || (demoByDefault && !arguments.contains("--live")) else {
            guard folder == nil, target == nil, render == nil, choice == nil else {
                throw Problem.demoOptionWithoutDemo
            }
            return
        }
        let demo = Demo(
            folder: folder.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? temporaryFolder.appendingPathComponent("AI Account Switch Demo", isDirectory: true),
            target: target.map { URL(fileURLWithPath: $0) },
            renderFolder: render.map { URL(fileURLWithPath: $0, isDirectory: true) },
            choice: choice.flatMap(AccountID.init))
        let real = FolderKey(realFolder.path)
        guard !real.contains(FolderKey(demo.folder.path)), !FolderKey(demo.folder.path).contains(real) else {
            throw Problem.realFolder
        }
        self.demo = demo
    }
}

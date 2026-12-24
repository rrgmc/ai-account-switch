import Foundation
@testable import AccountSwitchCore

/// A second app, to test what only happens with more than one.
let otherApp = SupportedApp(
    id: "other", name: "Other", bundleID: "com.example.other", scheme: "other",
    appFolder: .variable("OTHER_APP_FOLDER"), codeFolder: .variable("OTHER_CODE_FOLDER"),
    defaultAppFolder: "~/Library/Application Support/Other", defaultCodeFolder: "~/.other",
    originalPaths: ["/Applications/Other.app"], variablePrefix: "OTHER_",
    linkPatterns: [
        LinkPattern(host: "threads", kind: LinkKind(name: "thread", purpose: "Open a thread", group: .chats)),
    ],
    groupNames: [.chats: LinkGroupName("Threads", inSentence: "threads")],
    unknownKind: LinkKind(name: "unknown link", purpose: "Open an Other link", group: .unknown),
    folderContents: "")

let catalog = AppCatalog(apps: [.claude, otherApp], home: "/Users/you")

/// Looks like a sign-in code, and must never appear in a log line, a message or a file.
let fakeCode = "FAKECODE-7f3a9b"

func account(_ id: String, name: String? = nil, app: String = "claude") -> Account {
    Account(
        id: AccountID(id)!, name: name ?? id.capitalized, app: app,
        appFolder: "/Users/you/Library/Application Support/\(app)-\(id)", codeFolder: "/Users/you/.\(app)-\(id)")
}

/// An account that uses the original app with its default folders.
func originalAccount(_ id: String, app: SupportedApp = .claude) -> Account {
    Account(
        id: AccountID(id)!, name: id.capitalized, app: app.id,
        appFolder: catalog.defaultAppFolder(of: app), codeFolder: catalog.defaultCodeFolder(of: app))
}

/// A folder that is deleted at the end of a test.
final class TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("account-switch-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        unregisterApps()
        try? FileManager.default.removeItem(at: url)
    }

    /// macOS remembers each app that a test makes, also when it is gone.
    private func unregisterApps() {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        let apps = (files?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "app" }
        guard !apps.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/System/Library/Frameworks/CoreServices.framework/Frameworks/"
            + "LaunchServices.framework/Support/lsregister")
        process.arguments = ["-u"] + apps.map(\.path)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        process.waitUntilExit()
    }
}

func details(
    pid: Int32 = 100, started: Int64 = 1, app: String = "/Applications/Claude.app",
    executable: String = "Contents/MacOS/Claude", arguments: [String] = [],
    environment: [String: String]? = ["HOME": "/Users/you"]
) -> ProcessDetails {
    ProcessDetails(
        identity: ProcessIdentity(pid: pid, started: started), executable: "\(app)/\(executable)",
        arguments: arguments, environment: environment)
}

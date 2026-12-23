import Foundation
import Testing
@testable import AccountSwitchCore

struct ProcessParsingTests {
    func fixture(count: Int32, _ strings: [String], end: [UInt8] = []) -> [UInt8] {
        withUnsafeBytes(of: count.littleEndian, Array.init) + strings.flatMap { Array($0.utf8) + [0] } + end
    }

    @Test func readsArgumentsAndEnvironment() {
        let bytes = fixture(count: 3, [
            "/Applications/Claude.app/Contents/MacOS/Claude", "", "", "",
            "/Applications/Claude.app/Contents/MacOS/Claude", "--user-data-dir=/Users/you/My Claude", "",
            "HOME=/Users/you", "CLAUDE_CONFIG_DIR=/Users/you/.claude-work", "EMPTY=", "A=b=c", "HOME=/second", "",
            "ptr_munge=", "main_stack=",
        ])
        #expect(ProcessDetails.parse(bytes) == .init(
            executable: "/Applications/Claude.app/Contents/MacOS/Claude",
            arguments: ["--user-data-dir=/Users/you/My Claude", ""],
            environment: [
                "HOME": "/Users/you", "CLAUDE_CONFIG_DIR": "/Users/you/.claude-work", "EMPTY": "", "A": "b=c",
            ]))
    }

    @Test func missingEnvironmentIsNotAnEmptyOne() {
        #expect(ProcessDetails.parse(fixture(count: 2, ["/bin/sleep", "/bin/sleep", "5"]))
            == .init(executable: "/bin/sleep", arguments: ["5"], environment: nil))
    }

    @Test func damagedDataGivesNothing() {
        #expect(ProcessDetails.parse([]) == nil)
        #expect(ProcessDetails.parse([1, 0, 0, 0]) == nil)
        #expect(ProcessDetails.parse(fixture(count: 0, ["/x", "/x"])) == nil)
        #expect(ProcessDetails.parse(fixture(count: 5, ["/x", "/x", "one"])) == nil)
        #expect(ProcessDetails.parse(fixture(count: 1, ["/x"], end: Array("cut off".utf8))) == nil)
        #expect(ProcessDetails.parse(fixture(count: 2, ["/x", "/x"], end: [0xFF, 0xFE, 0])) == nil)
        #expect(ProcessDetails.parse(fixture(count: 1, ["/x", "/x"], end: [0xFF, 0])) ==
            .init(executable: "/x", arguments: [], environment: nil))
    }

    @Test func readsARealProcess() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        let pid = process.processIdentifier
        let first = try #require(ProcessDetails.read(pid: pid))
        #expect(first.executable == "/bin/sleep")
        #expect(first.arguments == ["30"])
        #expect(first.identity.pid == pid && first.identity.started > 0)
        #expect(ProcessDetails.read(pid: pid)?.identity == first.identity)
        process.terminate()
        process.waitUntilExit()
        #expect(ProcessDetails.read(pid: pid)?.identity != first.identity)
    }

    @Test func readsItsOwnEnvironment() throws {
        let own = try #require(ProcessDetails.read(pid: getpid()))
        #expect(own.environment?["HOME"] != nil)
    }
}

struct ProcessRoleTests {
    let copy = "/Users/you/Apps/Claude Work.app"

    func role(_ details: ProcessDetails?, appPath: String = "/Applications/Claude.app") -> ProcessRole {
        ProcessRole(of: details, app: .claude, appPath: appPath, catalog: catalog)
    }

    @Test func originalWithoutSettingsIsTheDefaultAccount() {
        let expected = FoundAccount(
            app: "claude", appFolder: "/Users/you/Library/Application Support/Claude",
            codeFolder: .notSet("/Users/you/.claude"), appPath: "/Applications/Claude.app", isDefault: true)
        #expect(role(details()) == .account(expected))
        #expect(role(details(arguments: ["--user-data-dir=/users/YOU/library/Application Support/claude/"]))
            == .account(expected))
    }

    @Test func copyWithBothFolders() {
        let process = details(
            app: copy, arguments: ["--flag", "--user-data-dir=/Users/you/Library/Application Support/Claude-Work"],
            environment: ["CLAUDE_CONFIG_DIR": "/Users/you/.claude-work"])
        #expect(role(process, appPath: copy) == .account(FoundAccount(
            app: "claude", appFolder: "/Users/you/Library/Application Support/Claude-Work",
            codeFolder: .set("/Users/you/.claude-work"), appPath: copy, isDefault: false)))
    }

    @Test func copyWithoutItsFolderIsNotTheDefaultAccount() {
        #expect(role(details(app: copy), appPath: copy) == .copyWithoutFolder(appPath: copy))
    }

    @Test func codeFolderWithoutItsVariable() throws {
        let arguments = ["--user-data-dir=/x/Claude-Work"]
        func codeFolder(_ environment: [String: String]?) -> FoundAccount.CodeFolder? {
            guard case .account(let found) = role(details(arguments: arguments, environment: environment)) else {
                return nil
            }
            return found.codeFolder
        }
        #expect(codeFolder(["HOME": "/Users/you"]) == .notSet("/Users/you/.claude"))
        #expect(codeFolder(["CLAUDE_CONFIG_DIR": ""]) == .notSet("/Users/you/.claude"))
        #expect(codeFolder(["CLAUDE_CONFIG_DIR": "relative"]) == .unreadable)
        #expect(codeFolder(nil) == .unreadable)
    }

    @Test func whatCannotBeReadIsUnknown() {
        #expect(role(nil) == .unknown)
        #expect(role(details(arguments: ["--user-data-dir=relative"])) == .unknown)
        #expect(role(details(arguments: ["--user-data-dir"])) == .unknown)
        #expect(role(details(arguments: ["--user-data-dir="])) == .unknown)
        #expect(role(details(environment: ["CLAUDE_USER_DATA_DIR": "/x"])) == .unknown)
        // A reused process ID belongs to another program.
        #expect(role(details(app: "/Applications/Else.app")) == .unknown)
    }

    @Test func switchesFollowChromium() {
        func folder(_ arguments: [String]) -> String? {
            guard case .account(let found) = role(details(arguments: arguments)) else { return nil }
            return found.appFolder
        }
        #expect(folder(["--user-data-dir=/a", "--user-data-dir=/b"]) == "/b")
        #expect(folder(["-user-data-dir=/a"]) == "/a")
        #expect(folder(["--user-data-dir=/a", "--", "--user-data-dir=/b"]) == "/a")
        #expect(folder(["--user-data-dirs=/a"]) == "/Users/you/Library/Application Support/Claude")
    }

    @Test func helpersAreNotAccounts() {
        #expect(role(details(arguments: ["--type=renderer", "--user-data-dir=/a"])) == .helper)
        #expect(role(details(environment: ["ELECTRON_RUN_AS_NODE": "1"])) == .helper)
        #expect(role(details(
            executable: "Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper")) == .helper)
    }

    @Test func otherAppReadsItsFolderFromTheEnvironment() {
        let process = details(
            app: "/Applications/Other.app", executable: "Contents/MacOS/Other",
            environment: ["OTHER_APP_FOLDER": "/o"])
        #expect(ProcessRole(of: process, app: otherApp, appPath: "/Applications/Other.app", catalog: catalog)
            == .account(FoundAccount(
                app: "other", appFolder: "/o", codeFolder: .notSet("/Users/you/.other"),
                appPath: "/Applications/Other.app", isDefault: false)))
        let hidden = details(app: "/Applications/Other.app", executable: "Contents/MacOS/Other", environment: nil)
        #expect(ProcessRole(of: hidden, app: otherApp, appPath: "/Applications/Other.app", catalog: catalog) == .unknown)
    }
}

struct FolderKeyTests {
    @Test func ignoresLetterCaseLinksAndDots() throws {
        let temporary = try TemporaryFolder()
        let real = temporary.url.appendingPathComponent("Claude-Work")
        let link = temporary.url.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let key = FolderKey(real.path)
        #expect(FolderKey(link.path) == key)
        #expect(FolderKey(real.path + "/") == key)
        #expect(FolderKey(real.path + "/../claude-WORK/.") == key)
        #expect(FolderKey(link.path + "/not/there") == FolderKey(real.path + "/Not/There"))
        #expect(FolderKey(real.path + "2") != key)
        #expect(key.contains(FolderKey(link.path + "/x")))
        #expect(!key.contains(FolderKey(real.path + "2")))
        #expect(FolderKey("/tmp") == FolderKey("/private/tmp"))
        #expect(FolderKey("/x/caf\u{e9}") == FolderKey("/x/cafe\u{301}"))
    }
}

import Foundation
import Testing
@testable import AccountSwitchCore

struct AccountsFileTests {
    let temporary: TemporaryFolder
    let folder: URL
    let file: AccountsFile

    init() throws {
        temporary = try TemporaryFolder()
        folder = temporary.url.appendingPathComponent("data", isDirectory: true)
        file = AccountsFile(folder: folder)
    }

    func store(_ text: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file.url)
    }

    func permissions(_ url: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    @Test func hasTheDocumentedFormat() throws {
        try file.write([Account(
            id: AccountID("work")!, name: "Work", app: "claude",
            appFolder: "/Users/you/Library/Application Support/Claude-Work", codeFolder: "/Users/you/.claude-work")])
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? NSDictionary
        #expect(written == [
            "version": 1,
            "accounts": [[
                "id": "work", "name": "Work", "app": "claude",
                "app_folder": "/Users/you/Library/Application Support/Claude-Work",
                "code_folder": "/Users/you/.claude-work",
            ]],
        ])
        #expect(try String(contentsOf: file.url, encoding: .utf8).contains("/Users/you/.claude-work"))
    }

    @Test func readsWhatItWrote() throws {
        #expect(try file.read() == [])
        let accounts = [account("home"), account("work", name: "Trabalho “ação”"), account("x", app: "future")]
        try file.write(accounts)
        #expect(try file.read() == accounts)
    }

    @Test func ignoresFieldsThatItDoesNotKnow() throws {
        try store("""
            {"version": 1, "later": {}, "accounts": [{"id": "work", "name": "Work", "app": "claude", "color": "green",
            "app_folder": "/a", "code_folder": "/b"}]}
            """)
        #expect(try file.read().map(\.appFolder) == ["/a"])
    }

    @Test func refusesFilesThatItCannotUnderstand() throws {
        try store("not JSON")
        #expect(throws: AccountsFile.Problem.unreadable) { try file.read() }
        try store(#"{"version": 2, "accounts": "changed"}"#)
        #expect(throws: AccountsFile.Problem.unsupportedVersion(2)) { try file.read() }
        try store(#"{"version": 1, "accounts": [{"id": "Bad ID", "name": "", "app": "", "app_folder": "/a", "code_folder": "/b"}]}"#)
        #expect(throws: AccountsFile.Problem.invalidAccount("Bad ID")) { try file.read() }
        try store(#"{"version": 1, "accounts": [{"id": "a", "name": "", "app": "", "app_folder": "~/a", "code_folder": "/b"}]}"#)
        #expect(throws: AccountsFile.Problem.invalidAccount("a")) { try file.read() }
    }

    @Test func neverWritesRelativePathsOrDuplicateIDs() throws {
        try file.write([account("home")])
        var relative = account("work")
        relative.codeFolder = "~/.claude-work"
        #expect(throws: AccountsFile.Problem.invalidAccount("work")) { try file.write([relative]) }
        #expect(throws: AccountsFile.Problem.duplicateID("work")) { try file.write([account("work"), account("work")]) }
        #expect(try file.read() == [account("home")])
    }

    @Test func onlyTheUserCanReadIt() throws {
        try file.write([account("work")])
        #expect(try permissions(file.url) == 0o600)
        #expect(try permissions(folder) == 0o700)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.url.path)
        try file.write([account("work")])
        #expect(try permissions(file.url) == 0o600)
    }

    @Test func replacesTheWholeFileAtOnce() throws {
        try file.write([account("home")])
        let reader = try FileHandle(forReadingFrom: file.url)
        let before = try Data(contentsOf: file.url)
        try file.write([account("home"), account("work")])
        // An open file keeps its old content only when the file was replaced, not rewritten.
        #expect(try reader.readToEnd() == before)
        #expect(try file.read().count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [AccountsFile.name])
    }

    @Test func readersNeverSeeHalfAFile() async throws {
        let many = (0..<200).map { account("account-\($0)") }
        try file.write(many)
        let file = file
        let writer = Task.detached {
            for count in 1...200 { try file.write(Array(many.prefix(count))) }
        }
        for _ in 0..<500 { #expect(try !file.read().isEmpty) }
        try await writer.value
    }

    @Test func failedWriteLeavesTheOldFileAndNoRest() throws {
        try file.write([account("home")])
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        #expect(throws: (any Error).self) { try file.write([account("work")]) }
        #expect(try file.read() == [account("home")])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [AccountsFile.name])
    }

    @Test func settingsAreSeparateAndPrivate() throws {
        let settings = SettingsFile(folder: folder)
        #expect(try settings.read() == PrivateSettings())
        var value = PrivateSettings()
        value.appPaths["work"] = "/Applications/Claude Work.app"
        try settings.write(value)
        #expect(try settings.read() == value)
        #expect(try permissions(settings.url) == 0o600)
        try Data("{}".utf8).write(to: settings.url)
        #expect(try settings.read() == PrivateSettings())
    }
}

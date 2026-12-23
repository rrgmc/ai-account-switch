import Foundation
import Testing
@testable import AccountSwitchCore

struct SessionTests {
    let temporary: TemporaryFolder
    /// The invented processes. Process 7 started long ago, and process 8 starts in the future.
    let folders = SessionFolders(startTime: { pid in
        switch pid {
        case 7, 9: 1_000_000
        case 8: Int64(Date.now.timeIntervalSince1970 + 3600) * 1_000_000
        default: nil
        }
    })

    init() throws { temporary = try TemporaryFolder() }

    func account(_ id: String) -> Account {
        var account = AccountSwitchCoreTests.account(id)
        account.codeFolder = temporary.url.appendingPathComponent(id).path
        return account
    }

    @discardableResult
    func store(_ content: String, _ name: String = "7.json", in id: String = "work") throws -> URL {
        let folder = temporary.url.appendingPathComponent("\(id)/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url
    }

    func find(
        _ link: String = "claude://claude.ai/epitaxy/local_1a-2b", in finder: SessionFolders? = nil
    ) async throws -> [String] {
        let session = try #require(SupportedApp.claude.session(in: RawLink(link)))
        let found = await (finder ?? folders).accounts(with: session, among: [account("home"), account("work")])
        return found.map(\.text).sorted()
    }

    let file = #"{"sessionId": "11-22", "hostSessionId": "local_1a-2b", "bridgeSessionId": "session_AB12", "x": [1]}"#

    @Test(arguments: [
        "claude://claude.ai/epitaxy/local_1a-2b", "claude://claude.ai/epitaxy/local_1a-2b?x=1#y",
        "claude://claude.ai/code/session_AB12", "claude://claude.ai/code/cse_AB12", "claude://resume?session=11-22",
        "claude://resume/?a=1&session=11-22#x",
    ])
    func findsTheAccountOfEachKindOfLink(_ link: String) async throws {
        try store(file)
        try store(#"{"hostSessionId": "local_other"}"#, in: "home")
        #expect(try await find(link) == ["work"])
    }

    @Test(arguments: [
        "claude://claude.ai/epitaxy/local_1A-2b", "claude://claude.ai/epitaxy/local_1a", "claude://claude.ai/code/session_ab12",
        "claude://claude.ai/code/session_11-22", "claude://resume?session=local_1a-2b",
    ])
    func onlyTheSameIDCounts(_ link: String) async throws {
        try store(file)
        #expect(try await find(link) == [])
    }

    @Test func anotherPrefixInTheFileIsTheSameSession() async throws {
        try store(#"{"bridgeSessionId": "cse_AB12"}"#)
        #expect(try await find("claude://claude.ai/code/session_AB12") == ["work"])
    }

    @Test func twoAccountsWithTheSessionAreBothFound() async throws {
        try store(file)
        try store(file, in: "home")
        #expect(try await find() == ["home", "work"])
    }

    @Test func stoppedAndReusedProcessesDoNotCount() async throws {
        try store(file, "6.json")
        try store(file, "8.json")
        #expect(try await find() == [])
        try store(file, "9.json")
        #expect(try await find() == ["work"])
    }

    @Test(arguments: [
        "", "not JSON", "[]", "null", #"{"hostSessionId": 5}"#, #"{"hostSessionId": {"a": "local_1a-2b"}}"#,
        #"{"hostSessionId": "local_1a-2b""#, #"{"hostSessionId": "local_1a-2b\u0000"}"#,
    ])
    func filesThatMakeNoSenseAreIgnored(_ content: String) async throws {
        try store(content)
        #expect(try await find() == [])
        try store(file, "9.json")
        #expect(try await find() == ["work"])
    }

    @Test func largeFilesLinksAndPipesAreIgnored() async throws {
        try store(file + String(repeating: " ", count: SessionFolders.maximumFileSize))
        let real = temporary.url.appendingPathComponent("elsewhere.json")
        try Data(file.utf8).write(to: real)
        let folder = temporary.url.appendingPathComponent("work/sessions")
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("9.json"), withDestinationURL: real)
        #expect(mkfifo(folder.appendingPathComponent("8.json").path, 0o600) == 0)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("10.json"), withIntermediateDirectories: true)
        #expect(try await find() == [])
    }

    @Test(arguments: ["7.txt", "x.json", "-7.json", "+7.json", "07.json", ".json", "7.json.json", "99999999999.json", "0.json"])
    func otherFileNamesAreIgnored(_ name: String) async throws {
        try store(file, name)
        #expect(SessionFolders.processID(fileName: name) == nil)
        #expect(try await find() == [])
    }

    @Test func folderThatCannotBeReadMakesUsAsk() async throws {
        try store(file)
        try store(file, in: "home")
        let locked = temporary.url.appendingPathComponent("home/sessions").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
        #expect(try await find() == [])
    }

    @Test func slowSearchEndsWithoutAnAnswer() async throws {
        try store(file)
        let slow = SessionFolders(limit: .milliseconds(100), startTime: { _ in
            sleep(2)
            return 1
        })
        let start = ContinuousClock.now
        #expect(try await find(in: slow) == [])
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    @Test(arguments: [
        "claude://claude.ai/epitaxy", "claude://claude.ai/epitaxy/", "claude://claude.ai/epitaxy/a/b",
        "claude://claude.ai/epitaxy/..", "claude://claude.ai/epitaxy/../../etc", "claude://claude.ai/epitaxy/a%2Fb",
        "claude://claude.ai/epitaxy/a.json", "claude://claude.ai/code", "claude://claude.ai/code/new",
        "claude://claude.ai/code/session_", "claude://code/session_1", "claude://resume", "claude://resume?session=",
        "claude://resume?session=../x", "claude://resume?session=1&session=2", "claude://resume?sess%69on=2&session=1",
        "claude://resume/x?session=1", "claude://claude.ai/chat/local_1", "claude://claude.ai/magic-link",
        "claude://claude.ai/epitaxy/caf\u{e9}",
    ])
    func linksThatNameNoPlainSession(_ link: String) {
        #expect(SupportedApp.claude.session(in: RawLink(link)) == nil)
    }

    @Test func veryLongIDIsRefused() {
        let link = "claude://claude.ai/epitaxy/" + String(repeating: "a", count: 129)
        #expect(SupportedApp.claude.session(in: RawLink(link)) == nil)
    }

    @Test func printingASessionNeverShowsItsID() throws {
        let session = try #require(SupportedApp.claude.session(in: RawLink("claude://claude.ai/epitaxy/\(fakeCode)")))
        var dumped = ""
        dump(session, to: &dumped)
        #expect(!"\(session) \(String(reflecting: session)) \([session]) \(dumped)".contains(fakeCode))
    }

    @Test func ourOwnProcessIsRunning() throws {
        #expect(try #require(ProcessDetails.startTime(of: getpid())) > 0)
        #expect(ProcessDetails.startTime(of: -5) == nil)
    }
}

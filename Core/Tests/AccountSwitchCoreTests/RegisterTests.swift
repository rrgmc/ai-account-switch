import Foundation
import Testing
@testable import AccountSwitchCore

struct AccountRegisterTests {
    func found(
        _ folder: String, code: FoundAccount.CodeFolder = .set("/c"), app: String = "/Apps/A.app",
        isDefault: Bool = false
    ) -> FoundAccount {
        FoundAccount(app: "claude", appFolder: folder, codeFolder: code, appPath: app, isDefault: isDefault)
    }

    @Test func newAccountsGetANameAndAnID() {
        var register = AccountRegister()
        #expect(register.record(found("/s/Claude", isDefault: true), app: .claude)?.text == "default")
        #expect(register.record(found("/s/Claude-Work"), app: .claude)?.text == "work")
        #expect(register.record(found("/t/claude work"), app: .claude)?.text == "work-2")
        #expect(register.accounts.map(\.name) == ["Default", "Work", "Work"])
        #expect(register.appPaths.count == 3)
    }

    @Test func originalAccountDoesNotTakeTheIDFromAnotherDefault() {
        var register = AccountRegister()
        let id = register.record(found("/s/Claude", isDefault: true), app: .claude, canHaveIDDefault: false)
        #expect(id?.text == "default-2")
    }

    @Test func onlyTheDefaultAccountGetsTheIDDefault() {
        var register = AccountRegister()
        #expect(register.record(found("/s/Claude-Default"), app: .claude)?.text == "default-2")
        #expect(register.record(found("/s/Claude", isDefault: true), app: .claude)?.text == "default")
    }

    @Test(arguments: [
        ("/s/Claude-Work", "Work"), ("/s/claude_big client", "Big client"), ("/s/Claudette", "Claudette"),
        ("/s/client", "client"), ("/s/Work/Claude", "Work"), ("/Claude/Claude", "Claude"),
    ])
    func namesComeFromTheFolder(_ folder: String, _ name: String) {
        #expect(AccountRegister.name(forAppFolder: folder, app: .claude) == name)
    }

    @Test func sameFolderIsTheSameAccount() {
        var register = AccountRegister()
        let id = register.record(found("/s/Claude-Work"), app: .claude)
        #expect(register.record(found("/S/claude-work/", code: .set("/new"), app: "/Apps/B.app"), app: .claude) == id)
        #expect(register.accounts.count == 1)
        #expect(register.accounts[0].codeFolder == "/new")
        #expect(register.appPaths[id!] == "/Apps/B.app")
    }

    @Test func missingCodeFolderSettingKeepsTheKnownFolder() {
        var register = AccountRegister()
        _ = register.record(found("/s/Claude-Work", code: .set("/known")), app: .claude)
        _ = register.record(found("/s/Claude-Work", code: .notSet("/default")), app: .claude)
        _ = register.record(found("/s/Claude-Work", code: .unreadable), app: .claude)
        #expect(register.accounts[0].codeFolder == "/known")
    }

    @Test func newAccountNeedsAReadableCodeFolder() {
        var register = AccountRegister()
        #expect(register.record(found("/s/Claude-Work", code: .unreadable), app: .claude) == nil)
        #expect(register.accounts.isEmpty)
        #expect(register.record(found("/s/Claude-Work", code: .notSet("/default")), app: .claude) != nil)
        #expect(register.accounts[0].codeFolder == "/default")
    }
}

struct LaunchSettingsTests {
    @Test func passesBothFolders() {
        let settings = LaunchSettings(account: account("work"), app: .claude, catalog: catalog)
        #expect(settings.arguments == ["--user-data-dir=/Users/you/Library/Application Support/claude-work"])
        #expect(settings.environment == ["CLAUDE_CONFIG_DIR": "/Users/you/.claude-work"])
        let other = LaunchSettings(account: account("x", app: "other"), app: otherApp, catalog: catalog)
        #expect(other.arguments.isEmpty && other.environment.count == 2)
    }

    @Test func ourOwnEnvironmentDoesNotChangeTheFolders() {
        let names = LaunchSettings.variablesToRemove(
            from: ["HOME": "/x", "PATH": "/bin", "CLAUDE_CONFIG_DIR": "/y", "CLAUDECODE": "1", "OTHER_CODE_FOLDER": ""],
            catalog: catalog)
        #expect(Set(names) == ["CLAUDE_CONFIG_DIR", "CLAUDECODE", "OTHER_CODE_FOLDER"])
    }

    @Test func leavesOutDefaultFolders() {
        var value = account("home")
        value.appFolder = "/Users/you/Library/Application Support/Claude"
        value.codeFolder = "/Users/you/.claude"
        let settings = LaunchSettings(account: value, app: .claude, catalog: catalog)
        #expect(settings.arguments.isEmpty && settings.environment.isEmpty)
    }
}

struct LaunchOptionsTests {
    let real = URL(fileURLWithPath: "/Users/you/Library/Application Support/AI Account Switch")

    func options(_ arguments: String..., demoByDefault: Bool = false) throws -> LaunchOptions {
        try LaunchOptions(
            arguments: arguments, demoByDefault: demoByDefault, realFolder: real,
            temporaryFolder: URL(fileURLWithPath: "/tmp"))
    }

    @Test func demoIsAChoice() throws {
        #expect(try options().demo == nil)
        #expect(try options("--demo").demo?.folder.path == "/tmp/AI Account Switch Demo")
        #expect(try options(demoByDefault: true).demo != nil)
        #expect(try options("--live", demoByDefault: true).demo == nil)
        #expect(try options("--live", "--demo").demo != nil)
    }

    @Test func demoOptionsNeedTheDemo() throws {
        #expect(throws: LaunchOptions.Problem.demoOptionWithoutDemo) { try options("--demo-render", "/tmp/x") }
        #expect(throws: LaunchOptions.Problem.missingValue("--demo-folder")) { try options("--demo", "--demo-folder") }
        #expect(throws: LaunchOptions.Problem.missingValue("--demo-target")) {
            try options("--demo", "--demo-target", "--demo-render", "/x")
        }
        for flag in ["--demo-default-app", "--demo-copies", "--demo-setup"] {
            #expect(throws: LaunchOptions.Problem.demoOptionWithoutDemo) { try options(flag) }
        }
        #expect(throws: LaunchOptions.Problem.demoOptionWithoutDemo) { try options("--demo-settings", "links") }
        #expect(throws: LaunchOptions.Problem.unknownPage("x")) { try options("--demo", "--demo-settings", "x") }
        #expect(try options("--demo").demo?.usesRealDefaultApp == false)
        #expect(try options("--demo").demo?.updateManifest == nil)
        let manifest = "http://localhost:8000/update.json"
        #expect(try options("--demo", "--demo-updates", manifest).demo?.updateManifest == URL(string: manifest))
        #expect(throws: LaunchOptions.Problem.demoOptionWithoutDemo) { try options("--demo-updates", manifest) }
        for other in ["https://github.com/x/update.json", "http://localhost.example.com/x", "/tmp/update.json"] {
            #expect(throws: LaunchOptions.Problem.manifestNotOnThisMac) { try options("--demo", "--demo-updates", other) }
        }
        #expect(try options("--demo", "--demo-default-app").demo?.usesRealDefaultApp == true)
        let flags = try options("--demo", "--demo-copies", "--demo-setup").demo
        #expect(flags?.makesCopies == true && flags?.showsSetup == true && flags?.usesRealDefaultApp == false)
        let demo = try options("--demo", "--demo-target", "/x/T.app", "--demo-choose", "work").demo
        #expect(demo?.targets.map(\.path) == ["/x/T.app"] && demo?.choice == AccountID("work"))
    }

    @Test(arguments: ["", "/inside", "/..", "/../ai account switch"])
    func demoRefusesTheRealFolder(_ suffix: String) {
        #expect(throws: LaunchOptions.Problem.realFolder) {
            try options("--demo", "--demo-folder", real.path + suffix)
        }
    }
}

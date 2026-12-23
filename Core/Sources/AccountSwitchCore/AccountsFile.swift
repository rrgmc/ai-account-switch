import Foundation

/// `accounts.json`, which other programs read. `docs/design.md` describes its format.
public struct AccountsFile: Sendable {
    public static let name = "accounts.json"
    public static let version = 1

    public enum Problem: Error, Equatable {
        case unreadable
        /// A newer version of the app wrote the file.
        case unsupportedVersion(Int)
        case invalidAccount(String)
        case duplicateID(String)
    }

    public let url: URL

    public init(folder: URL) {
        url = folder.appendingPathComponent(Self.name)
    }

    /// An empty list when the file doesn't exist yet.
    public func read() throws -> [Account] {
        guard let data = try PrivateFile(url: url).read() else { return [] }
        struct Header: Decodable { let version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Problem.unreadable }
        guard header.version == Self.version else { throw Problem.unsupportedVersion(header.version) }
        guard let content = try? JSONDecoder().decode(Content.self, from: data) else { throw Problem.unreadable }

        let accounts = try content.accounts.map { entry in
            guard let account = entry.account else { throw Problem.invalidAccount(entry.id) }
            return account
        }
        try Self.check(accounts)
        return accounts
    }

    public func write(_ accounts: [Account]) throws {
        try Self.check(accounts)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(Content(version: Self.version, accounts: accounts.map(Entry.init)))
        data.append(UInt8(ascii: "\n"))
        try PrivateFile(url: url).replace(with: data)
    }

    private static func check(_ accounts: [Account]) throws {
        var seen = Set<AccountID>()
        for account in accounts {
            guard account.appFolder.hasPrefix("/"), account.codeFolder.hasPrefix("/") else {
                throw Problem.invalidAccount(account.id.text)
            }
            guard seen.insert(account.id).inserted else { throw Problem.duplicateID(account.id.text) }
        }
    }

    private struct Content: Codable {
        let version: Int
        let accounts: [Entry]
    }

    private struct Entry: Codable {
        let id: String
        let name: String
        let app: String
        let appFolder: String
        let codeFolder: String

        enum CodingKeys: String, CodingKey {
            case id, name, app
            case appFolder = "app_folder"
            case codeFolder = "code_folder"
        }

        init(_ account: Account) {
            id = account.id.text
            name = account.name
            app = account.app
            appFolder = account.appFolder
            codeFolder = account.codeFolder
        }

        var account: Account? {
            AccountID(id).map {
                Account(id: $0, name: name, app: app, appFolder: appFolder, codeFolder: codeFolder)
            }
        }
    }
}

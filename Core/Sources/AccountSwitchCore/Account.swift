import Foundation

/// 1 to 32 lowercase letters, digits and hyphens, starting with a letter or a digit.
public struct AccountID: Hashable, Sendable, CustomStringConvertible {
    public static let maximumLength = 32
    /// In an account link, this names the default account, whatever that account's own ID is.
    public static let `default` = AccountID("default")!

    public let text: String

    public init?(_ text: String) {
        let bytes = text.utf8
        guard (1...Self.maximumLength).contains(bytes.count), bytes.first != UInt8(ascii: "-"),
              bytes.allSatisfy({ byte in
                  (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                      || byte.isASCIIDigit || byte == UInt8(ascii: "-")
              })
        else { return nil }
        self.text = text
    }

    /// Makes an ID from a name. When it is taken, adds the first free number from 2 up.
    public init(name: String, taken: Set<AccountID>) {
        let base = Self.slug(name)
        var candidate = base
        var number = 2
        while true {
            if let id = AccountID(candidate), !taken.contains(id) {
                self = id
                return
            }
            let suffix = "-\(number)"
            candidate = Self.trim(base.prefix(Self.maximumLength - suffix.count)) + suffix
            number += 1
        }
    }

    /// Prefers `work-chatgpt` to `work-2` when an account of another app has the ID `work`.
    /// With `reservesDefault`, the ID "default" counts as taken by the app that can have it.
    init(name: String, app: SupportedApp, accounts: [Account], reservesDefault: Bool) {
        let plain = AccountID(name: name, taken: [])
        let taken = Set(accounts.map(\.id)).union(reservesDefault ? [.default] : [])
        let owner = accounts.first { $0.id == plain }?.app
            ?? (reservesDefault && plain == .default ? SupportedApp.claude.id : app.id)
        guard owner != app.id,
              let withApp = AccountID("\(plain)-\(app.id)"), !taken.contains(withApp)
        else {
            self.init(name: name, taken: taken)
            return
        }
        self = withApp
    }

    public var description: String { text }

    private static func slug(_ name: String) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var slug = ""
        for scalar in plain.unicodeScalars {
            if scalar.isASCII, let byte = UInt8(exactly: scalar.value), byte.isASCIILetter || byte.isASCIIDigit {
                slug.unicodeScalars.append(scalar)
            } else if !slug.isEmpty, slug.last != "-" {
                slug.append("-")
            }
        }
        let trimmed = trim(slug.prefix(maximumLength))
        return trimmed.isEmpty ? "account" : trimmed
    }

    private static func trim(_ text: Substring) -> String {
        var text = text
        while text.last == "-" { text.removeLast() }
        return String(text)
    }
}

/// One sign-in to one app, with its own folders.
public struct Account: Hashable, Sendable, Identifiable {
    public var id: AccountID
    public var name: String
    /// The ID of an entry in the table of supported apps.
    public var app: String
    /// Both folders are absolute paths.
    public var appFolder: String
    public var codeFolder: String

    public init(id: AccountID, name: String, app: String, appFolder: String, codeFolder: String) {
        self.id = id
        self.name = name
        self.app = app
        self.appFolder = appFolder
        self.codeFolder = codeFolder
    }

    /// Tells the account apart also when its ID has changed.
    public struct Key: Hashable, Sendable {
        let app: String
        let appFolder: String
    }

    public var key: Key { Key(app: app, appFolder: appFolder) }

    /// The account link that opens this account.
    public var link: String { "\(AccountLink.scheme)://open/\(id)" }
}

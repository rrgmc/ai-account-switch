/// A link of our own: `ai-account-switch://open/<account ID>` or
/// `ai-account-switch://open/<account ID>/<real link>`. With `terminal` in place of `open`, the folder of
/// the real link opens in a terminal.
public struct AccountLink: Sendable, Equatable {
    public static let scheme = "ai-account-switch"

    public enum Place: String, Sendable {
        case app = "open"
        case terminal
    }

    public let place: Place
    /// The text in the place of the ID. It may not be a valid ID, so don't log it.
    public let accountText: String
    /// Everything after the slash that follows the ID, byte for byte. Nil when nothing follows.
    public let realLink: RawLink?

    public var accountID: AccountID? { AccountID(accountText) }

    /// Nil when the text isn't an account link, or names no account.
    ///
    /// This works on bytes. A URL parser could change the real link, and Swift's characters could
    /// join a slash with a combining mark after it.
    public init?(_ link: RawLink) {
        let parts = link.parts
        guard parts.scheme == Self.scheme, let authority = parts.authority,
              let place = Place(rawValue: authority.lowercased())
        else { return nil }
        var rest = link.text.utf8.dropFirst(Self.scheme.utf8.count + "://".utf8.count + authority.utf8.count)
        guard rest.first == UInt8(ascii: "/") else { return nil }
        rest = rest.dropFirst()

        let end = rest.firstIndex(of: UInt8(ascii: "/")) ?? rest.endIndex
        guard end != rest.startIndex else { return nil }
        self.place = place
        accountText = String(decoding: rest[..<end], as: UTF8.self)
        let real = rest[end...].dropFirst()
        realLink = real.isEmpty ? nil : RawLink(String(decoding: real, as: UTF8.self))
    }
}

extension AccountLink: CustomStringConvertible, CustomReflectable {
    public var description: String { "account link with \(realLink?.redacted ?? "no real link")" }
    public var customMirror: Mirror { Mirror(self, children: ["redacted": description]) }
}

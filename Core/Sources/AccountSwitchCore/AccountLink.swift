/// A link of our own: `ai-account-switch://open/<account ID>` or
/// `ai-account-switch://open/<account ID>/<real link>`.
public struct AccountLink: Sendable, Equatable {
    public static let scheme = "ai-account-switch"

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
        guard parts.scheme == Self.scheme, parts.authority?.lowercased() == "open" else { return nil }
        var rest = link.text.utf8.dropFirst(Self.scheme.utf8.count + "://open".utf8.count)
        guard rest.first == UInt8(ascii: "/") else { return nil }
        rest = rest.dropFirst()

        let end = rest.firstIndex(of: UInt8(ascii: "/")) ?? rest.endIndex
        guard end != rest.startIndex else { return nil }
        accountText = String(decoding: rest[..<end], as: UTF8.self)
        let real = rest[end...].dropFirst()
        realLink = real.isEmpty ? nil : RawLink(String(decoding: real, as: UTF8.self))
    }
}

extension AccountLink: CustomStringConvertible, CustomReflectable {
    public var description: String { "account link with \(realLink?.redacted ?? "no real link")" }
    public var customMirror: Mirror { Mirror(self, children: ["redacted": description]) }
}

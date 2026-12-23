/// A link exactly as it arrived.
///
/// Printing or interpolating a `RawLink` gives only its scheme and host, because the rest can carry
/// a sign-in code. Read `text` only to deliver the link.
public struct RawLink: Sendable {
    public let text: String

    public init(_ text: String) {
        var text = text
        text.makeContiguousUTF8()
        self.text = text
    }

    /// The scheme in lower case, or nil when the text doesn't start with one.
    public var scheme: String? { parts.scheme }

    /// The scheme and the host, which are safe to log.
    public var redacted: String {
        let parts = parts
        guard let scheme = parts.scheme else { return "text that isn't a link" }
        guard let host = parts.safeHost else { return "\(scheme):" }
        return "\(scheme)://\(host)"
    }

    var parts: LinkParts { LinkParts(text) }
}

// Swift compares strings by canonical equivalence, which treats some different byte sequences as
// equal. Links are the same only when their bytes are.
extension RawLink: Hashable {
    public static func == (a: RawLink, b: RawLink) -> Bool {
        a.text.utf8.elementsEqual(b.text.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        for byte in text.utf8 { hasher.combine(byte) }
    }
}

extension RawLink: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { redacted }
    public var debugDescription: String { redacted }
    public var customMirror: Mirror { Mirror(self, children: ["redacted": redacted]) }
}

/// The parts of a link that say what it is for. They are never used to build a link again.
struct LinkParts {
    var scheme: String?
    /// Everything between `//` and the path, or nil when the link has no `//`.
    var authority: String?
    /// The path, without the query and the fragment.
    var path = ""
    /// Everything between `?` and the fragment.
    var query = ""

    init(_ text: String) {
        let bytes = text.utf8
        guard let colon = bytes.firstIndex(of: UInt8(ascii: ":")) else { return }
        let scheme = bytes[..<colon]
        guard let first = scheme.first, first.isASCIILetter,
              scheme.allSatisfy({ $0.isASCIILetter || $0.isASCIIDigit || "+-.".utf8.contains($0) })
        else { return }
        self.scheme = String(decoding: scheme, as: UTF8.self).lowercased()

        var rest = bytes[bytes.index(after: colon)...]
        if rest.starts(with: "//".utf8) {
            rest = rest.dropFirst(2)
            let end = rest.firstIndex { "/?#".utf8.contains($0) } ?? rest.endIndex
            authority = String(decoding: rest[..<end], as: UTF8.self)
            rest = rest[end...]
        }
        let end = rest.firstIndex { "?#".utf8.contains($0) } ?? rest.endIndex
        path = String(decoding: rest[..<end], as: UTF8.self)
        rest = rest[end...]
        if rest.first == UInt8(ascii: "?") {
            query = String(decoding: rest.dropFirst().prefix { $0 != UInt8(ascii: "#") }, as: UTF8.self)
        }
    }

    /// The host without a user name, a password or a port. A host with unexpected characters could
    /// hide other text, so it gives nil.
    var safeHost: String? {
        guard let authority, !authority.utf8.contains(UInt8(ascii: "@")) else { return nil }
        let host = authority.utf8.prefix { $0 != UInt8(ascii: ":") }
        guard !host.isEmpty, host.count <= 253,
              host.allSatisfy({ $0.isASCIILetter || $0.isASCIIDigit || "-.".utf8.contains($0) })
        else { return nil }
        return String(decoding: host, as: UTF8.self)
    }
}

extension UInt8 {
    var isASCIILetter: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
    }

    var isASCIIDigit: Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self) }
}

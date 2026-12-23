/// The groups that the rules use.
public enum LinkGroup: String, Sendable, CaseIterable {
    case signIn = "sign_in"
    case unknown
    case chats
    case sessions
    case cowork

    /// Links of these groups can sign an account in, so the user always chooses the account.
    public var alwaysAsks: Bool { self == .signIn || self == .unknown }

    /// Shown in the settings, and after "Remember for" in the chooser.
    public var name: String {
        switch self {
        case .signIn: "Sign-in and connectors"
        case .unknown: "Unknown links"
        case .chats: "Chats and projects"
        case .sessions: "Claude Code sessions"
        case .cowork: "Cowork"
        }
    }

    var nameInSentence: String { self == .chats ? "chats and projects" : name }
}

/// What a link is for.
public struct LinkKind: Hashable, Sendable {
    /// Used in the log and in "chat, sent to Work".
    public let name: String
    /// The title of the chooser, such as "Open a chat".
    public let purpose: String
    public let group: LinkGroup

    public init(name: String, purpose: String, group: LinkGroup) {
        self.name = name
        self.purpose = purpose
        self.group = group
    }
}

/// An entry of the table of link kinds: a host, and the first parts of the path.
public struct LinkPattern: Hashable, Sendable {
    public let host: String
    public let path: String
    public let kind: LinkKind

    /// `path` is empty, or starts with a slash and doesn't end with one.
    public init(host: String, path: String = "", kind: LinkKind) {
        self.host = host
        self.path = path
        self.kind = kind
    }

    /// Matches whole path parts only, so `/chat` doesn't match `/chatter`.
    func matches(_ parts: LinkParts) -> Bool {
        parts.authority == host && (parts.path == path || parts.path.hasPrefix(path + "/"))
    }
}

extension SupportedApp {
    /// The kind of a link of this app. A link that isn't plainly one of the known kinds is unknown.
    public func kind(of link: RawLink) -> LinkKind {
        let parts = link.parts
        guard parts.scheme == scheme, Self.isPlain(link, path: parts.path),
              let pattern = linkPatterns.first(where: { $0.matches(parts) })
        else { return unknownKind }
        return pattern.kind
    }

    /// The link in a form that is safe to log: its kind when we recognize it, or its scheme and host.
    public func redacted(_ link: RawLink) -> String {
        let kind = kind(of: link)
        return kind.group == .unknown ? link.redacted : kind.name
    }

    /// The receiving app can turn `/chat/../magic-link` into `/magic-link`, and can drop tabs and
    /// line breaks. Such a link must not pass as a chat, because it could sign an account in.
    private static func isPlain(_ link: RawLink, path: String) -> Bool {
        guard link.text.utf8.allSatisfy({ $0 > 0x20 && $0 != 0x7F && $0 != UInt8(ascii: "\\") }) else {
            return false
        }
        let path = path.lowercased()
        guard !path.contains("%2e"), !path.contains("%2f"), !path.contains("%5c") else { return false }
        return !path.utf8.split(separator: UInt8(ascii: "/")).contains {
            $0.elementsEqual(".".utf8) || $0.elementsEqual("..".utf8)
        }
    }
}

/// What the user saved for one group of links.
public enum LinkRule: Hashable, Sendable {
    /// Nothing is saved. Claude Code sessions open in the account that has them, and other links ask.
    case automatic
    case ask
    case account(AccountID)
}

/// The saved rules, by app and group. Sign-in and unknown links can't have one, whatever the
/// settings file says.
public struct LinkRules: Equatable, Sendable {
    private var rules: [String: [LinkGroup: LinkRule]] = [:]

    public init() {}

    public subscript(app: String, group: LinkGroup) -> LinkRule {
        get { group.alwaysAsks ? .automatic : rules[app]?[group] ?? .automatic }
        set {
            guard !group.alwaysAsks else { return }
            var groups = rules[app] ?? [:]
            groups[group] = newValue == .automatic ? nil : newValue
            rules[app] = groups.isEmpty ? nil : groups
        }
    }

    /// Keeps the rules of an account whose ID changes.
    mutating func changeID(from old: AccountID, to new: AccountID) {
        for (app, groups) in rules {
            rules[app] = groups.mapValues { $0 == .account(old) ? .account(new) : $0 }
        }
    }

    mutating func remove(_ id: AccountID) {
        for (app, groups) in rules {
            for (group, rule) in groups where rule == .account(id) { self[app, group] = .automatic }
        }
    }
}

/// Saved as `{"claude": {"chats": "account:work", "sessions": "ask"}}`. A colon can't be in an ID, so
/// an account called "ask" stays possible.
extension LinkRules: Codable {
    private static let accountPrefix = "account:"

    /// Leaves out everything that isn't a valid rule. Such a link then asks.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.singleValueContainer().decode([String: [String: String]].self)
        for (app, groups) in saved {
            for (name, text) in groups {
                guard let group = LinkGroup(rawValue: name) else { continue }
                if text == "ask" {
                    self[app, group] = .ask
                } else if text.hasPrefix(Self.accountPrefix) {
                    // An ID that isn't valid belongs to no account, and the user did save a rule.
                    let id = AccountID(String(text.dropFirst(Self.accountPrefix.count)))
                    self[app, group] = id.map(LinkRule.account) ?? .ask
                }
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var saved: [String: [String: String]] = [:]
        for (app, groups) in rules {
            for (group, rule) in groups {
                switch rule {
                case .automatic: continue
                case .ask: saved[app, default: [:]][group.rawValue] = "ask"
                case .account(let id): saved[app, default: [:]][group.rawValue] = Self.accountPrefix + id.text
                }
            }
        }
        var container = encoder.singleValueContainer()
        try container.encode(saved)
    }
}

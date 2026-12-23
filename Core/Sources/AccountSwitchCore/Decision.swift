/// Why an account is preselected in the chooser.
public enum PreselectionReason: Sendable, Equatable {
    case namedByLink
}

public struct Preselection: Sendable, Equatable {
    public let account: AccountID
    public let reason: PreselectionReason

    public init(account: AccountID, reason: PreselectionReason) {
        self.account = account
        self.reason = reason
    }
}

/// What the chooser asks.
public struct Question: Sendable, Equatable {
    /// Something that the user should know first.
    public enum Notice: Sendable, Equatable {
        case unknownAccount
        /// The link names this account, which belongs to another app than the link.
        case otherApp(named: AccountID)
    }

    /// Nil when there is no real link, and the user chooses an account to open.
    public var kind: LinkKind?
    public var accounts: [AccountID]
    public var preselection: Preselection?
    public var notice: Notice?

    public init(
        kind: LinkKind?, accounts: [AccountID], preselection: Preselection? = nil, notice: Notice? = nil
    ) {
        self.kind = kind
        self.accounts = accounts
        self.preselection = preselection
        self.notice = notice
    }
}

public enum Refusal: Sendable, Equatable {
    case notAnAccountLink
    case unsupportedLink
    case noAccounts
}

/// What to do with a link.
public enum Decision: Sendable, Equatable {
    /// Open the account, or bring it forward. There is nothing to deliver.
    case show(AccountID)
    case send(AccountID)
    case openThenSend(AccountID)
    case ask(Question)
    case refuse(Refusal)
}

/// What a decision depends on, besides the link. Saved rules, the account that has a session, and
/// other ways to preselect an account belong here.
public struct DecisionContext: Sendable {
    public var catalog: AppCatalog
    public var accounts: [Account]
    public var open: Set<AccountID>

    public init(catalog: AppCatalog, accounts: [Account], open: Set<AccountID>) {
        self.catalog = catalog
        self.accounts = accounts
        self.open = open
    }
}

extension Decision {
    /// Decides about an account link. This has no side effects.
    ///
    /// Any web page can open an account link. A sign-in link therefore asks even when it names an
    /// account, and even when only one account exists.
    public static func decide(_ link: AccountLink, in context: DecisionContext) -> Decision {
        let catalog = context.catalog
        let usable = context.accounts.filter { catalog.app(id: $0.app) != nil }
        let named = link.accountID.flatMap { id in usable.first { $0.id == id } }

        guard let realLink = link.realLink else {
            if let named { return .show(named.id) }
            guard !usable.isEmpty else { return .refuse(.noAccounts) }
            return .ask(Question(kind: nil, accounts: usable.map(\.id), notice: .unknownAccount))
        }
        guard let app = catalog.app(for: realLink) else { return .refuse(.unsupportedLink) }

        let kind = app.kind(of: realLink)
        let choices = usable.filter { $0.app == app.id }.map(\.id)
        guard !choices.isEmpty else { return .refuse(.noAccounts) }
        guard let named else {
            return .ask(Question(kind: kind, accounts: choices, notice: .unknownAccount))
        }
        guard named.app == app.id else {
            return .ask(Question(kind: kind, accounts: choices, notice: .otherApp(named: named.id)))
        }
        if kind.group.alwaysAsks {
            let preselection = Preselection(account: named.id, reason: .namedByLink)
            return .ask(Question(kind: kind, accounts: choices, preselection: preselection))
        }
        return context.open.contains(named.id) ? .send(named.id) : .openThenSend(named.id)
    }
}

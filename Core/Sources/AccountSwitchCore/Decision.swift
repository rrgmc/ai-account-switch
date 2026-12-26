/// Why an account is preselected in the chooser.
public enum PreselectionReason: Sendable, Equatable {
    case namedByLink
    /// It was in front when a browser last came forward.
    case beforeBrowser
    case usedLast
}

public struct Preselection: Sendable, Equatable {
    public let account: AccountID
    public let reason: PreselectionReason

    public init(account: AccountID, reason: PreselectionReason) {
        self.account = account
        self.reason = reason
    }
}

/// What a terminal has to do with a question.
public enum TerminalUse: Sendable, Equatable {
    case none
    /// The user can open the link's folder in a terminal in place of the app.
    case offered
    /// The link is for a terminal.
    case only
}

/// What the chooser asks.
public struct Question: Sendable, Equatable {
    /// Something that the user should know first.
    public enum Notice: Sendable, Equatable {
        case unknownAccount
        /// The link names this account, which belongs to another app than the link.
        case otherApp(named: AccountID)
        /// The saved rule names an account that doesn't exist.
        case ruleWithoutAccount
        /// A process of the link's app is running whose account we can't tell, so the list may not be complete.
        case unrecognizedApp
    }

    /// Nil when there is no real link, and the user chooses an account to open.
    public var kind: LinkKind?
    public var accounts: [AccountID]
    public var preselection: Preselection?
    public var notice: Notice?
    /// The user can save the answer as the rule of the link's group.
    public var canRemember: Bool
    public var terminal: TerminalUse

    public init(
        kind: LinkKind?, accounts: [AccountID], preselection: Preselection? = nil, notice: Notice? = nil,
        canRemember: Bool = false, terminal: TerminalUse = .none
    ) {
        self.kind = kind
        self.accounts = accounts
        self.preselection = preselection
        self.notice = notice
        self.canRemember = canRemember
        self.terminal = terminal
    }
}

public enum Refusal: Sendable, Equatable {
    case notAnAccountLink
    case unsupportedLink
    case noAccounts
    /// The link is for a terminal, and the user chose none.
    case noTerminal
    /// The link is for a terminal, and has no folder that exists.
    case noFolder
}

/// What to do with a link.
public enum Decision: Sendable, Equatable {
    /// Open the account, or bring it forward. There is nothing to deliver.
    case show(AccountID)
    case send(AccountID)
    case openThenSend(AccountID)
    /// Open the link's folder in a terminal, with the account's command-line program.
    case openTerminal(AccountID)
    case ask(Question)
    case refuse(Refusal)
}

/// What we found out about one link when it arrived.
public struct LinkClues: Sendable, Equatable {
    /// The accounts that have the link's session. Empty when we don't know.
    public var withSession: Set<AccountID>
    /// The account that was in front when a browser last came forward.
    public var beforeBrowser: AccountID?
    public var usedLast: AccountID?
    /// The link was probably opened in an app that is no browser.
    public var isFromOtherApp: Bool
    /// The link names a folder that exists.
    public var hasFolder: Bool
    /// The user held the key that asks where to open the link.
    public var wantsChoice: Bool

    public init(
        withSession: Set<AccountID> = [], beforeBrowser: AccountID? = nil, usedLast: AccountID? = nil,
        isFromOtherApp: Bool = false, hasFolder: Bool = false, wantsChoice: Bool = false
    ) {
        self.withSession = withSession
        self.beforeBrowser = beforeBrowser
        self.usedLast = usedLast
        self.isFromOtherApp = isFromOtherApp
        self.hasFolder = hasFolder
        self.wantsChoice = wantsChoice
    }
}

/// What a decision depends on, besides the link.
public struct DecisionContext: Sendable {
    public var catalog: AppCatalog
    public var accounts: [Account]
    public var open: Set<AccountID>
    public var rules: LinkRules
    /// The accounts that the user marked as default, by app.
    public var defaultAccounts: [String: AccountID]
    public var clues: LinkClues
    /// The link's app has a running process whose account we can't tell.
    public var hasUnknownAccount: Bool
    /// The user chose a terminal.
    public var hasTerminal: Bool

    public init(
        catalog: AppCatalog, accounts: [Account], open: Set<AccountID>, rules: LinkRules = LinkRules(),
        defaultAccounts: [String: AccountID] = [:], clues: LinkClues = LinkClues(), hasUnknownAccount: Bool = false,
        hasTerminal: Bool = false
    ) {
        self.catalog = catalog
        self.accounts = accounts
        self.open = open
        self.rules = rules
        self.defaultAccounts = defaultAccounts
        self.clues = clues
        self.hasUnknownAccount = hasUnknownAccount
        self.hasTerminal = hasTerminal
    }

    fileprivate var offersTerminal: Bool { hasTerminal && clues.hasFolder }
    /// The key does nothing when there is no terminal to choose.
    fileprivate var asksForChoice: Bool { offersTerminal && clues.wantsChoice }

    fileprivate func deliver(to id: AccountID) -> Decision {
        open.contains(id) ? .send(id) : .openThenSend(id)
    }

    fileprivate func accounts(of app: SupportedApp) -> [AccountID] {
        accounts.filter { $0.app == app.id }.map(\.id)
    }
}

extension Decision {
    /// Decides about an account link. This has no side effects.
    ///
    /// Any web page can open an account link. A sign-in link therefore asks even when it names an
    /// account, and even when only one account exists. Saved rules don't apply, because the link
    /// itself names the account.
    public static func decide(_ link: AccountLink, in context: DecisionContext) -> Decision {
        let catalog = context.catalog
        let usable = context.accounts.filter { catalog.app(id: $0.app) != nil }
        let named = link.accountID.flatMap { id in
            catalog.account(
                named: id, in: usable, marked: context.defaultAccounts,
                for: link.realLink.flatMap(catalog.app(for:)))
        }

        guard let realLink = link.realLink else {
            guard link.place == .app else { return .refuse(.noFolder) }
            if let named { return .show(named.id) }
            guard !usable.isEmpty else { return .refuse(.noAccounts) }
            return .ask(Question(kind: nil, accounts: usable.map(\.id), notice: .unknownAccount))
        }
        guard let app = catalog.app(for: realLink) else { return .refuse(.unsupportedLink) }

        let kind = app.kind(of: realLink)
        let choices = context.accounts(of: app)
        guard !choices.isEmpty else { return .refuse(.noAccounts) }
        var terminal = context.offersTerminal ? TerminalUse.offered : .none
        if link.place == .terminal {
            guard context.hasTerminal else { return .refuse(.noTerminal) }
            guard context.clues.hasFolder else { return .refuse(.noFolder) }
            terminal = .only
        }
        guard let named else {
            return .ask(Question(kind: kind, accounts: choices, notice: .unknownAccount, terminal: terminal))
        }
        guard named.app == app.id else {
            return .ask(Question(kind: kind, accounts: choices, notice: .otherApp(named: named.id), terminal: terminal))
        }
        if kind.group.alwaysAsks || context.asksForChoice {
            let preselection = Preselection(account: named.id, reason: .namedByLink)
            return .ask(Question(kind: kind, accounts: choices, preselection: preselection, terminal: terminal))
        }
        if link.place == .terminal { return .openTerminal(named.id) }
        return context.deliver(to: named.id)
    }

    /// Decides about a link that names no account, with the rules in "Choosing the account" of the
    /// design. This has no side effects.
    public static func decide(_ link: RawLink, in context: DecisionContext) -> Decision {
        guard let app = context.catalog.app(for: link) else { return .refuse(.unsupportedLink) }
        let choices = context.accounts(of: app)
        guard let first = choices.first else { return .refuse(.noAccounts) }
        let kind = app.kind(of: link)
        var question = Question(
            kind: kind, accounts: choices, preselection: preselection(kind.group, choices, context.clues),
            notice: context.hasUnknownAccount ? .unrecognizedApp : nil,
            terminal: context.offersTerminal ? .offered : .none)

        // 1. An app that we can't recognize could be a second account.
        if choices.count == 1, !context.hasUnknownAccount, !context.asksForChoice { return context.deliver(to: first) }
        // 2.
        if kind.group.alwaysAsks { return .ask(question) }
        question.canRemember = true
        // The user holds the key to choose, whatever is saved.
        if context.asksForChoice { return .ask(question) }
        // 3.
        switch context.rules[app.id, kind.group] {
        case .account(let id):
            if choices.contains(id) { return context.deliver(to: id) }
            question.notice = .ruleWithoutAccount
            return .ask(question)
        case .ask:
            return .ask(question)
        case .automatic:
            break
        }
        // 4.
        let withSession = choices.filter(context.clues.withSession.contains)
        if kind.group == .sessions, withSession.count == 1 { return context.deliver(to: withSession[0]) }
        // 5.
        return .ask(question)
    }

    /// The session to look for before the decision. Nil when it can't change the decision.
    static func sessionToFind(for link: RawLink, in context: DecisionContext) -> SessionReference? {
        guard let app = context.catalog.app(for: link), case .ask(let question) = decide(link, in: context),
              question.kind?.group == .sessions, context.rules[app.id, .sessions] == .automatic
        else { return nil }
        return app.session(in: link)
    }

    private static func preselection(
        _ group: LinkGroup, _ choices: [AccountID], _ clues: LinkClues
    ) -> Preselection? {
        // A connector sign-in can come back as a link to the page where it started, such as a new chat.
        if group == .signIn || !clues.isFromOtherApp, let account = clues.beforeBrowser, choices.contains(account) {
            return Preselection(account: account, reason: .beforeBrowser)
        }
        guard group != .signIn, let account = clues.usedLast, choices.contains(account) else { return nil }
        return Preselection(account: account, reason: .usedLast)
    }
}

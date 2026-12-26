/// Everything that is specific to one app. Adding an app means adding an entry here.
public struct SupportedApp: Sendable, Hashable {
    /// Where an app reads one of its folders from.
    public enum FolderSetting: Sendable, Hashable {
        /// `--name=<folder>`, stored without the hyphens.
        case argument(String)
        case variable(String)
    }

    /// The value of `app` in `accounts.json`.
    public var id: String
    public var name: String
    public var bundleID: String
    /// The scheme of its links, in lower case.
    public var scheme: String
    public var appFolder: FolderSetting
    /// A second setting that must have the same app folder. We pass both. A process where they differ
    /// can't be matched to an account.
    public var appFolderAgain: FolderSetting?
    public var codeFolder: FolderSetting
    /// The folders that the app uses when nothing is set. `~` is the home folder.
    public var defaultAppFolder: String
    public var defaultCodeFolder: String
    /// Where the original app can be. An app in any other place is a copy.
    public var originalPaths: [String]
    /// Variables that also change the folders, in a way that we don't support. A process that has
    /// one can't be matched to an account.
    public var unsupportedVariables: [String] = []
    /// The app's own variables start with this.
    public var variablePrefix: String
    public var linkPatterns: [LinkPattern]
    /// What the settings call the groups of links whose rule can be changed.
    public var groupNames: [LinkGroup: LinkGroupName]
    public var unknownKind: LinkKind
    /// The links that name a session, and where the code folder has the sessions.
    public var sessionPatterns: [SessionPattern] = []
    public var sessionStore = SessionStore.runningProcesses(folder: "sessions")
    /// What the app calls a session.
    public var sessionNoun = "session"
    /// The links that can name a folder to work in.
    public var folderPatterns: [FolderPattern] = []
    /// The app's program for the terminal, which uses the same code folder.
    public var command = ""
    /// Variables that sign that program in to another account than the one of the code folder.
    public var signInVariables: [String] = []
    /// What each of the two folders keeps, for the user.
    public var folderContents: String
}

/// What the user sees for a group of links.
public struct LinkGroupName: Sendable, Hashable {
    public let title: String
    /// After "Remember for" and "Saved for".
    public let inSentence: String

    public init(_ title: String, inSentence: String? = nil) {
        self.title = title
        self.inSentence = inSentence ?? title
    }
}

extension SupportedApp {
    /// The groups of this app's links whose rule can be changed, in the order of the settings.
    public var changeableGroups: [LinkGroup] {
        LinkGroup.allCases.filter { group in
            !group.alwaysAsks && linkPatterns.contains { $0.kind.group == group }
        }
    }

    public func name(of group: LinkGroup) -> LinkGroupName {
        switch group {
        case .signIn: LinkGroupName("Sign-in and connectors", inSentence: "sign-in and connectors")
        case .unknown: LinkGroupName("Unknown links", inSentence: "unknown links")
        case .chats, .sessions, .cowork: groupNames[group] ?? LinkGroupName(group.rawValue)
        }
    }
}

extension SupportedApp {
    public static let claude = SupportedApp(
        id: "claude",
        name: "Claude",
        bundleID: "com.anthropic.claudefordesktop",
        scheme: "claude",
        appFolder: .argument("user-data-dir"),
        codeFolder: .variable("CLAUDE_CONFIG_DIR"),
        defaultAppFolder: "~/Library/Application Support/Claude",
        defaultCodeFolder: "~/.claude",
        originalPaths: ["/Applications/Claude.app", "~/Applications/Claude.app"],
        unsupportedVariables: ["CLAUDE_USER_DATA_DIR"],
        variablePrefix: "CLAUDE",
        linkPatterns: claudeLinks,
        groupNames: [
            .chats: LinkGroupName("Chats and projects", inSentence: "chats and projects"),
            .sessions: LinkGroupName("Claude Code sessions"),
            .cowork: LinkGroupName("Cowork"),
        ],
        unknownKind: LinkKind(name: "unknown link", purpose: "Open a Claude link", group: .unknown),
        sessionPatterns: [
            SessionPattern(host: "claude.ai", path: "/epitaxy", place: .path, field: "hostSessionId"),
            SessionPattern(
                host: "claude.ai", path: "/code", place: .path, field: "bridgeSessionId",
                prefixes: ["session_", "cse_"]),
            SessionPattern(host: "resume", place: .query("session"), field: "sessionId"),
        ],
        folderPatterns: [FolderPattern(host: "code", path: "/new", entry: "folder", remotePrefix: "ssh_")],
        command: "claude",
        signInVariables: [
            "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_SECURESTORAGE_CONFIG_DIR",
        ],
        folderContents:
            "The app folder keeps the sign-in and the connectors. The code folder keeps the Claude Code sessions."
    )

    private static let claudeLinks: [LinkPattern] = {
        let connector = LinkKind(
            name: "connector sign-in", purpose: "Finish connecting a connector", group: .signIn)
        let signIn = LinkKind(name: "account sign-in", purpose: "Finish signing in", group: .signIn)
        let chat = LinkKind(name: "chat", purpose: "Open a chat", group: .chats)
        let project = LinkKind(name: "project", purpose: "Open a project", group: .chats)
        let newChat = LinkKind(name: "new chat", purpose: "Start a new chat", group: .chats)
        let session = LinkKind(
            name: "Claude Code session", purpose: "Open a Claude Code session", group: .sessions)
        let cowork = LinkKind(name: "Cowork", purpose: "Open in Cowork", group: .cowork)
        return [
            LinkPattern(host: "claude.ai", path: "/mcp-auth-callback", kind: connector),
            LinkPattern(host: "login", path: "/google-auth", kind: signIn),
            LinkPattern(host: "claude.ai", path: "/magic-link", kind: signIn),
            LinkPattern(host: "claude.ai", path: "/sso-callback", kind: signIn),
            LinkPattern(host: "claude.ai", path: "/chat", kind: chat),
            LinkPattern(host: "claude.ai", path: "/project", kind: project),
            LinkPattern(host: "claude.ai", path: "/new", kind: newChat),
            LinkPattern(host: "claude.ai", path: "/epitaxy", kind: session),
            LinkPattern(host: "claude.ai", path: "/code", kind: session),
            LinkPattern(host: "code", kind: session),
            LinkPattern(host: "resume", kind: session),
            LinkPattern(host: "cowork", kind: cowork),
        ]
    }()
}

extension SupportedApp {
    /// The ChatGPT desktop app, which grew out of the Codex app and still has its names.
    ///
    /// Its own code reads the variable, and its browser engine reads the argument. ChatGPT passes both
    /// when it opens a second profile, and so do we.
    public static let chatGPT = SupportedApp(
        id: "chatgpt",
        name: "ChatGPT",
        bundleID: "com.openai.codex",
        scheme: "codex",
        appFolder: .variable("CODEX_ELECTRON_USER_DATA_PATH"),
        appFolderAgain: .argument("user-data-dir"),
        codeFolder: .variable("CODEX_HOME"),
        defaultAppFolder: "~/Library/Application Support/Codex",
        defaultCodeFolder: "~/.codex",
        originalPaths: ["/Applications/ChatGPT.app", "~/Applications/ChatGPT.app"],
        variablePrefix: "CODEX",
        linkPatterns: chatGPTLinks,
        groupNames: [
            .chats: LinkGroupName("New and shared chats", inSentence: "new and shared chats"),
            .sessions: LinkGroupName("Existing chats", inSentence: "existing chats"),
        ],
        unknownKind: LinkKind(name: "unknown link", purpose: "Open a ChatGPT link", group: .unknown),
        sessionPatterns: [
            SessionPattern(host: "threads", path: "/wake", place: .path, form: .uuid),
            SessionPattern(host: "threads", place: .path, form: .uuid),
        ],
        sessionStore: .fileNames(folders: ["sessions", "archived_sessions"], prefix: "rollout-"),
        sessionNoun: "chat",
        folderPatterns: [
            FolderPattern(host: "threads", path: "/new", entry: "path"), FolderPattern(host: "new", entry: "path"),
        ],
        command: "codex",
        signInVariables: ["CODEX_API_KEY", "CODEX_ACCESS_TOKEN"],
        folderContents:
            "The app folder keeps the browser sessions. The code folder keeps the sign-in, the settings and the chats."
    )

    private static let chatGPTLinks: [LinkPattern] = {
        let connector = LinkKind(
            name: "connector sign-in", purpose: "Finish connecting a connector", group: .signIn)
        let newChat = LinkKind(name: "new chat", purpose: "Start a new chat", group: .chats)
        let shared = LinkKind(name: "shared chat", purpose: "Open a shared chat", group: .chats)
        let chat = LinkKind(name: "chat", purpose: "Open a chat", group: .sessions)
        return [
            LinkPattern(host: "connector", path: "/oauth_callback", kind: connector),
            LinkPattern(host: "new", kind: newChat),
            LinkPattern(host: "threads", path: "/new", kind: newChat),
            LinkPattern(host: "chatgpt", path: "/share", kind: shared),
            LinkPattern(host: "shared-thread", kind: shared),
            LinkPattern(host: "threads", kind: chat),
        ]
    }()
}

/// The supported apps, and the home folder that their default folders are in.
public struct AppCatalog: Sendable {
    public let apps: [SupportedApp]
    public let home: String

    public init(apps: [SupportedApp] = [.claude, .chatGPT], home: String) {
        self.apps = apps
        self.home = home
    }

    public func app(id: String) -> SupportedApp? { apps.first { $0.id == id } }
    public func app(bundleID: String) -> SupportedApp? { apps.first { $0.bundleID == bundleID } }
    public func app(for link: RawLink) -> SupportedApp? {
        guard let scheme = link.scheme else { return nil }
        return apps.first { $0.scheme == scheme }
    }

    /// "Claude or ChatGPT".
    public var appNames: String { apps.map(\.name).joined(separator: " or ") }

    public func defaultAppFolder(of app: SupportedApp) -> String { expand(app.defaultAppFolder) }
    public func defaultCodeFolder(of app: SupportedApp) -> String { expand(app.defaultCodeFolder) }

    /// The original app can be in any of these places.
    public func originalPaths(of app: SupportedApp) -> [String] { app.originalPaths.map(expand) }

    /// The account uses the original app with its default folder.
    public func usesOriginalApp(_ account: Account) -> Bool {
        app(id: account.app).map { FolderKey(defaultAppFolder(of: $0)) == FolderKey(account.appFolder) } ?? false
    }

    /// The default account of an app, which account links with "default" go to. `marked` holds what the
    /// user chose, by app. Without a choice, it is the account of the original app.
    ///
    /// An account that has the ID "default" itself comes first, so that no link goes to an account
    /// other than the one with its ID.
    public func defaultAccount(
        of app: SupportedApp, in accounts: [Account], marked: [String: AccountID]
    ) -> Account? {
        let accounts = accounts.filter { $0.app == app.id }
        return accounts.first { $0.id == .default } ?? accounts.first { $0.id == marked[app.id] }
            ?? accounts.first(where: usesOriginalApp)
    }

    /// Only accounts of the first app can have the ID "default". A link that has only this ID goes to the
    /// first app's default account, and never past an account that has the ID itself.
    public func canHaveIDDefault(_ app: SupportedApp) -> Bool { app.id == apps.first?.id }

    /// The account that an account link with this ID names. `app` is the app of the real link.
    func account(
        named id: AccountID, in accounts: [Account], marked: [String: AccountID], for app: SupportedApp?
    ) -> Account? {
        guard id == .default else { return accounts.first { $0.id == id } }
        let apps = (app.map { [$0] } ?? []) + apps
        return apps.lazy.compactMap { defaultAccount(of: $0, in: accounts, marked: marked) }.first
    }

    func expand(_ path: String) -> String {
        path.hasPrefix("~/") ? home + path.dropFirst() : path
    }
}

/// The arguments and variables that open an account with both its folders.
public struct LaunchSettings: Equatable, Sendable {
    public var arguments: [String] = []
    public var environment: [String: String] = [:]

    /// A default folder isn't passed. Claude Code keeps some of its files in other places when
    /// `CLAUDE_CONFIG_DIR` is set, even when it is set to the default folder.
    public init(account: Account, app: SupportedApp, catalog: AppCatalog) {
        for setting in [app.appFolder, app.appFolderAgain].compactMap(\.self) {
            add(account.appFolder, as: setting, unless: catalog.defaultAppFolder(of: app))
        }
        add(account.codeFolder, as: app.codeFolder, unless: catalog.defaultCodeFolder(of: app))
    }

    /// The variables to remove from our own environment when we start. An app that we open inherits
    /// it, so a `CLAUDE_CONFIG_DIR` from the shell that started us would give an account the wrong
    /// folder.
    public static func variablesToRemove(from environment: [String: String], catalog: AppCatalog) -> [String] {
        environment.keys.filter { name in
            catalog.apps.contains { app in
                name.hasPrefix(app.variablePrefix) || app.codeFolder == .variable(name)
                    || app.appFolder == .variable(name)
            }
        }
    }

    private mutating func add(
        _ folder: String, as setting: SupportedApp.FolderSetting, unless defaultFolder: String
    ) {
        guard FolderKey(folder) != FolderKey(defaultFolder) else { return }
        switch setting {
        case .argument(let name): arguments.append("--\(name)=\(folder)")
        case .variable(let name): environment[name] = folder
        }
    }
}

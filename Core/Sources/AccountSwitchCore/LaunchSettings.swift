/// The arguments and variables that open an account with both its folders.
public struct LaunchSettings: Equatable, Sendable {
    public var arguments: [String] = []
    public var environment: [String: String] = [:]

    /// A default folder isn't passed. Claude Code keeps some of its files in other places when
    /// `CLAUDE_CONFIG_DIR` is set, even when it is set to the default folder.
    public init(account: Account, app: SupportedApp, catalog: AppCatalog) {
        add(account.appFolder, as: app.appFolder, unless: catalog.defaultAppFolder(of: app))
        add(account.codeFolder, as: app.codeFolder, unless: catalog.defaultCodeFolder(of: app))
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

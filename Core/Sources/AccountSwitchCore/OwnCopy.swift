/// The color and the letter on the icon of a copy.
public struct CopyIcon: Codable, Hashable, Sendable {
    /// Raise this when the drawing changes, so that the existing copies get the new one.
    /// In style 1, only the badge had the color. In style 2, the whole icon has it.
    static let currentStyle = 2

    public var color: AccountColor
    public var letter: String
    private var style = Self.currentStyle

    public init(color: AccountColor, letter: String) {
        self.color = color
        self.letter = letter
    }

    /// The first letter of the account's name.
    public init(color: AccountColor, name: String) {
        self.init(color: color, letter: name.first.map { String($0).uppercased() } ?? "?")
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        color = try values.decode(AccountColor.self, forKey: .color)
        letter = try values.decode(String.self, forKey: .letter)
        // Version 1.1.0 and older don't write it.
        style = try values.decodeIfPresent(Int.self, forKey: .style) ?? 1
    }
}

/// A copy of an app that we made for one account.
public struct OwnCopy: Codable, Equatable, Sendable {
    public var path: String
    /// The icon that we gave it. Nil when macOS refused.
    public var icon: CopyIcon?

    public init(path: String, icon: CopyIcon?) {
        self.path = path
        self.icon = icon
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = try values.decode(String.self, forKey: .path)
        icon = try? values.decodeIfPresent(CopyIcon.self, forKey: .icon)
    }
}

/// Why a copy can't be made or changed.
public enum CopyProblem: Error, Equatable, Hashable, Sendable {
    case originalMissing
    /// The original changed while we copied it.
    case originalChanging
    case originalDamaged
    case diskCannotClone
    case diskFull
    /// macOS protects apps from other apps. The user can allow it under App Management.
    case notAllowed
    case folderNotWritable
    /// Our own settings can't be saved.
    case notSaved
    /// Something already has this name.
    case nameTaken
    /// The path isn't a copy that we made.
    case notOurs
    case accountOpen
    /// The number that macOS gave for the failure.
    case failed(Int32)
}

/// A finished copy that isn't in its place yet.
public struct PreparedCopy: Equatable, Sendable {
    public let path: String
    public let hasIcon: Bool

    public init(path: String, hasIcon: Bool) {
        self.path = path
        self.hasIcon = hasIcon
    }
}

/// The copies on the disk. The app has one for real files and one with invented copies.
@MainActor
public protocol CopyStore: AnyObject {
    /// Whether the path is in our own folder of copies.
    func isOurs(_ path: String) -> Bool
    func exists(_ path: String) -> Bool
    func hasIcon(_ path: String) -> Bool
    func isOriginalNewer(than path: String, app: SupportedApp) -> Bool
    /// A path for a new copy, which nothing has yet.
    func freePath(for name: String, app: SupportedApp) -> String

    /// Copies the original to a temporary name. Refusing the icon isn't a failure.
    func prepare(_ app: SupportedApp, icon: CopyIcon) async throws(CopyProblem) -> PreparedCopy
    /// Moves a finished copy to its place in one step. The copy that was there is deleted, and it
    /// stays when this fails.
    func install(_ copy: PreparedCopy, at path: String) throws(CopyProblem)
    func discard(_ copy: PreparedCopy)
    /// False when macOS refuses.
    func setIcon(_ icon: CopyIcon, of path: String, app: SupportedApp) -> Bool
    func moveToTrash(_ path: String) throws(CopyProblem)
    /// Deletes copies that we couldn't finish before our app stopped.
    func removeLeftovers()
}

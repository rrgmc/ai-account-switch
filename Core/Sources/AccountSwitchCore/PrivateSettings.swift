import Foundation
import Observation

/// What our app remembers for itself, in `settings.json`. Other programs must not read this file.
///
/// Every field needs a default in `init(from:)`, so that an older file still loads.
public struct PrivateSettings: Codable, Equatable, Sendable {
    /// The app that each account was last opened from, by account ID.
    public var appPaths: [String: String] = [:]
    /// The colors that the user picked, by account ID.
    public var colors: [String: AccountColor] = [:]
    public var rules = LinkRules()
    /// The IDs of the accounts that the user marked as default, by app.
    public var defaultAccounts: [String: String] = [:]
    /// Who receives the links of each app, by the app's ID.
    public var links: [String: LinkReceiving] = [:]
    /// The copies that we made, by account ID.
    public var copies: [String: OwnCopy] = [:]
    public var updates = UpdateSettings()
    /// The ID of the terminal for links with a folder. Nil when the user wants none.
    public var terminal: String?
    /// The user has seen the setup, or closed it.
    public var isSetUp = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case appPaths = "app_paths"
        case colors, rules, copies, updates, terminal
        case links = "received_links"
        case defaultAccounts = "default_accounts"
        case isSetUp = "set_up"
    }

    private enum OldKeys: String, CodingKey {
        /// Up to 0.4.0, only the links of Claude.
        case claudeLinks = "links"
    }

    /// Nil for a value that can't be read.
    private struct Readable<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        appPaths = try values.decodeIfPresent([String: String].self, forKey: .appPaths) ?? [:]
        // One wrong value in a file that was edited by hand must not make the accounts unusable.
        let colorNames = try? values.decodeIfPresent([String: String].self, forKey: .colors)
        colors = (colorNames ?? [:]).compactMapValues(AccountColor.init)
        rules = (try? values.decodeIfPresent(LinkRules.self, forKey: .rules)) ?? LinkRules()
        defaultAccounts = (try? values.decodeIfPresent([String: String].self, forKey: .defaultAccounts)) ?? [:]
        let receiving = try? values.decodeIfPresent([String: Readable<LinkReceiving>].self, forKey: .links)
        links = (receiving ?? [:]).compactMapValues(\.value)
        if !values.contains(.links), let old = try? decoder.container(keyedBy: OldKeys.self),
           let claude = try? old.decodeIfPresent(LinkReceiving.self, forKey: .claudeLinks) {
            links[SupportedApp.claude.id] = claude
        }
        let saved = try? values.decodeIfPresent([String: Readable<OwnCopy>].self, forKey: .copies)
        copies = (saved ?? [:]).compactMapValues(\.value)
        updates = (try? values.decodeIfPresent(UpdateSettings.self, forKey: .updates)) ?? UpdateSettings()
        terminal = try? values.decodeIfPresent(String.self, forKey: .terminal)
        isSetUp = (try? values.decodeIfPresent(Bool.self, forKey: .isSetUp)) ?? false
    }
}

/// What we remember about receiving the links of one app.
public struct LinkReceiving: Codable, Equatable, Sendable {
    /// The user turned it on.
    public var isOn = false
    /// We took the links and haven't returned them yet. Still true after a crash.
    public var isHolding = false
    /// The app that had the links before us.
    public var previousApp: LinkApp?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case isOn = "receive"
        case isHolding = "holding"
        case previousApp = "previous_app"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try values.decodeIfPresent(Bool.self, forKey: .isOn) ?? false
        isHolding = try values.decodeIfPresent(Bool.self, forKey: .isHolding) ?? false
        previousApp = try? values.decodeIfPresent(LinkApp.self, forKey: .previousApp)
    }
}

public struct SettingsFile: Sendable {
    public static let name = "settings.json"

    public let url: URL

    public init(folder: URL) {
        url = folder.appendingPathComponent(Self.name)
    }

    public func read() throws -> PrivateSettings {
        guard let data = try PrivateFile(url: url).read() else { return PrivateSettings() }
        return try JSONDecoder().decode(PrivateSettings.self, from: data)
    }

    public func write(_ settings: PrivateSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try PrivateFile(url: url).replace(with: encoder.encode(settings))
    }
}

/// The private settings in memory and on disk. Everything that changes them goes through here.
@MainActor @Observable
public final class SettingsStore {
    public enum Problem: Error {
        case locked
    }

    public private(set) var value = PrivateSettings()

    @ObservationIgnored private let file: SettingsFile
    @ObservationIgnored private var written = PrivateSettings()
    /// The saved files can't be read. We then never write, so that nothing is lost.
    @ObservationIgnored private var isLocked = false

    init(file: SettingsFile) { self.file = file }

    var folder: String { file.url.deletingLastPathComponent().path }

    func load() throws {
        value = try file.read()
        written = value
    }

    func lock() { isLocked = true }

    /// Changes the settings and saves them. When saving fails, the settings stay as they were.
    ///
    /// With `keepsUnsaved`, the change then stays in memory, and the next change saves it too.
    public func update(keepsUnsaved: Bool = false, _ change: (inout PrivateSettings) -> Void) throws {
        let old = value
        change(&value)
        guard value != written else { return }
        do {
            guard !isLocked else { throw Problem.locked }
            try file.write(value)
            written = value
        } catch {
            if !keepsUnsaved { value = old }
            throw error
        }
    }
}

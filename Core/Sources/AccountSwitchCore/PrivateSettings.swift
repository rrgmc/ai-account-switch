import Foundation

/// What our app remembers for itself, in `settings.json`. Other programs must not read this file.
///
/// Every field needs a default in `init(from:)`, so that an older file still loads.
public struct PrivateSettings: Codable, Equatable, Sendable {
    /// The app that each account was last opened from, by account ID.
    public var appPaths: [String: String] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case appPaths = "app_paths"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        appPaths = try values.decodeIfPresent([String: String].self, forKey: .appPaths) ?? [:]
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

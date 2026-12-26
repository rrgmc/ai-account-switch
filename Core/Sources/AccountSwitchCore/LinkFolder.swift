import Foundation

/// The kind of link that can carry a folder to work in, and the name of the query entry with it.
public struct FolderPattern: Hashable, Sendable {
    public let host: String
    /// Empty, or starts with a slash.
    public let path: String
    public let entry: String
    /// A link with an entry that starts with this is about a folder of another computer.
    public let remotePrefix: String?

    public init(host: String, path: String = "", entry: String, remotePrefix: String? = nil) {
        self.host = host
        self.path = path
        self.entry = entry
        self.remotePrefix = remotePrefix
    }
}

/// The folder that a link names. Printing it doesn't show the path.
public struct LinkFolder: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    /// An absolute path. Read it only to open the folder.
    public let path: String

    public var description: String { "a folder" }
    public var customMirror: Mirror { Mirror(self, children: ["redacted": description]) }
}

extension SupportedApp {
    /// Nil when the link doesn't plainly name one folder of this Mac. The folder may not exist.
    public func folder(in link: RawLink) -> LinkFolder? {
        guard kind(of: link).group != .unknown else { return nil }
        let parts = link.parts
        guard let pattern = folderPatterns.first(where: {
            parts.authority == $0.host && (parts.path == $0.path || parts.path == $0.path + "/")
        }) else { return nil }

        let entries = parts.query.split(separator: "&").map { entry in
            let sides = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return (name: Self.decoded(sides[0]), value: sides.count == 2 ? sides[1] : "")
        }
        if let prefix = pattern.remotePrefix, entries.contains(where: { $0.name?.hasPrefix(prefix) != false }) {
            return nil
        }
        // Two folders, or a name that we can't read, could mean another folder to the app.
        guard !entries.contains(where: { $0.name == nil }) else { return nil }
        let values = entries.filter { $0.name == pattern.entry }.map(\.value)
        guard values.count == 1, let path = Self.decoded(values[0]), path.hasPrefix("/"),
              path.utf8.count < Int(PATH_MAX),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) })
        else { return nil }
        return LinkFolder(path: path)
    }

    /// Both apps read a plus sign as a space, as web forms do. Nil when the text isn't valid.
    private static func decoded(_ text: Substring) -> String? {
        text.replacing("+", with: " ").removingPercentEncoding
    }
}

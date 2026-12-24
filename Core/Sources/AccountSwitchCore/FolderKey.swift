import Foundation

/// A path in a form that can be compared. Two keys are equal when the paths lead to the same place
/// after symbolic links are resolved, ignoring letter case.
public struct FolderKey: Hashable, Sendable {
    private let text: String

    public init(_ path: String) {
        // `realpath` needs an existing path, and an account's folder can be missing. Resolve the
        // part that exists, and keep the rest.
        var existing = URL(fileURLWithPath: path).standardizedFileURL.path
        var missing: [String] = []
        while existing != "/" {
            if let resolved = realpath(existing, nil) {
                existing = String(cString: resolved)
                free(resolved)
                break
            }
            missing.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
        let full = missing.reduce(existing) { ($0 as NSString).appendingPathComponent($1) }
        text = full.precomposedStringWithCanonicalMapping.lowercased()
    }

    public func contains(_ other: FolderKey) -> Bool {
        other == self || other.text.hasPrefix(text == "/" ? "/" : text + "/")
    }

    /// One is the other, or is inside it.
    func overlaps(_ other: FolderKey) -> Bool { contains(other) || other.contains(self) }
}

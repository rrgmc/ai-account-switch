import Foundation

/// Whether this build can update itself.
public enum UpdateSource: Equatable, Sendable {
    case feed(URL)
    /// The build has no feed address or no public key.
    case notConfigured
    /// A Debug or demo build never looks for updates, except in a test of the updates.
    case testBuild

    public enum Build: Sendable {
        case real
        case test
        /// Accepts only a feed on this Mac, so a test never installs a real release.
        case testOfUpdates
    }

    public init(feed: String?, publicKey: String?, build: Build) {
        guard build != .test else {
            self = .testBuild
            return
        }
        guard let feed, let url = URL(string: feed), let host = url.host, !host.isEmpty,
              build == .real ? url.scheme == "https" : url.scheme == "http" && host == "localhost",
              let publicKey, Data(base64Encoded: publicKey)?.count == 32
        else {
            self = .notConfigured
            return
        }
        self = .feed(url)
    }
}

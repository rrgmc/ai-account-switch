import Foundation

/// Whether this build can update itself.
public enum UpdateSource: Equatable, Sendable {
    case feed(URL)
    /// The build has no feed address or no public key.
    case notConfigured
    /// A Debug or demo build never looks for updates.
    case testBuild

    public init(feed: String?, publicKey: String?, isTestBuild: Bool) {
        guard !isTestBuild else {
            self = .testBuild
            return
        }
        guard let feed, let url = URL(string: feed), url.scheme == "https", url.host?.isEmpty == false,
              let publicKey, Data(base64Encoded: publicKey)?.count == 32
        else {
            self = .notConfigured
            return
        }
        self = .feed(url)
    }
}

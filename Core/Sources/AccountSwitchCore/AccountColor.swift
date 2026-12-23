/// The color that tells an account apart.
public enum AccountColor: String, CaseIterable, Sendable, Codable {
    case blue, green, orange, purple, pink, teal, indigo, brown

    /// The color of an account until the user picks one.
    public init(for id: AccountID) {
        self = Self.allCases[id.text.utf8.reduce(0) { $0 + Int($1) } % Self.allCases.count]
    }

    public var name: String { rawValue.capitalized }
}

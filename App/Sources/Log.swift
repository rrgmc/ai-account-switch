import os

/// The app's log. Every line is public, so it must never contain a link or the text of an error from
/// macOS. Use `RawLink.redacted` or `SupportedApp.redacted` for links.
enum Log {
    private static let logger = Logger(subsystem: "com.rrgmc.ai-account-switch", category: "app")

    static func write(_ line: String) {
        logger.notice("\(line, privacy: .public)")
    }
}

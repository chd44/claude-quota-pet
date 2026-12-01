import Foundation

public enum ClaudeSetupStage: Equatable {
    case checking, install, initialize, retry, ready
    public static func resolve(reading: ClaudeUsageReading?, querying: Bool, now: Date) -> Self {
        if reading?.snapshot(now: now).hasData == true { return .ready }
        if querying { return .checking }
        switch reading?.status {
        case .unavailable: return .install
        case .signInRequired, .confirmationRequired: return .initialize
        default: return .retry
        }
    }
}

public enum ClaudeSetupCommand {
    public static let installationGuide = URL(string: "https://code.claude.com/docs/en/setup#install-claude-code")!

    /// Use the exact CLI used by the quota probe, including desktop-bundled installs outside PATH.
    public static func start(binary: URL?, home: URL) -> String {
        let path = (binary ?? home.appendingPathComponent(".local/bin/claude")).path
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

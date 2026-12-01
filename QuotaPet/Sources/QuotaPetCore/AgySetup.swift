import Foundation

public enum AgyCLILocator {
    public static let installationGuide = URL(string: "https://antigravity.google/docs/getting-started?tab=cli")!

    /// The app does not source a shell profile or search the current project directory.
    public static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              searchPath: String = "/opt/homebrew/bin:/usr/local/bin:" + (ProcessInfo.processInfo.environment["PATH"] ?? "")) -> URL? {
        let directories = [home.appendingPathComponent(".local/bin"), home.appendingPathComponent("bin")]
            + searchPath.split(separator: ":").filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: String($0)) }
        return directories.map { $0.appendingPathComponent("agy") }.first {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory)
                && !isDirectory.boolValue && FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }
}

public struct CLISetupRetryPolicy {
    public enum Step: Equatable { case wait, retry, finished }
    public private(set) var watching = false
    private var deadline: Date?
    private var lastAttempt: Date?
    public init() {}
    public mutating func start(now: Date) {
        watching = true
        deadline = now.addingTimeInterval(15 * 60)
        lastAttempt = nil
    }
    public mutating func step(now: Date, hasCLI: Bool, querying: Bool, sleeping: Bool, usable: Bool) -> Step {
        guard watching, let deadline else { return .wait }
        if usable || now >= deadline {
            watching = false
            return .finished
        }
        guard hasCLI, !querying, !sleeping else { return .wait }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < 30 { return .wait }
        lastAttempt = now
        return .retry
    }
}

public enum AgySetupStage: Equatable {
    case checking, install, initialize, retry, ready
    public static func resolve(reading: AgyQuotaReading?, querying: Bool, now: Date) -> Self {
        if !AgyQuotaPresentation(reading: reading, now: now).windows.isEmpty { return .ready }
        if querying { return .checking }
        switch reading?.status {
        case .unavailable: return .install
        case .signInRequired, .confirmationRequired: return .initialize
        default: return .retry
        }
    }
}

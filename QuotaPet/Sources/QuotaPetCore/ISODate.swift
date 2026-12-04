import Foundation

/// 日志里的 ISO 8601 时间（带或不带小数秒）。
/// 原来是估算代码里的 ClaudeTranscriptScanner.parseDate；活动判断（ActivityLedger）和 Codex 日志也用它，所以放在这里。
public enum ISODate {
    private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func parse(_ string: String) -> Date? {
        fractional.date(from: string) ?? plain.date(from: string)
    }
}

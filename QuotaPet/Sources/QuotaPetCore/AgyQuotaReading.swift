import Foundation

public struct AgyQuotaReading: Codable, Sendable {
    public enum Status: String, Codable, Sendable { case available, unknown, signInRequired, confirmationRequired, unavailable }
    /// One explicitly labelled remaining-percentage row of the official panel, in panel order.
    public struct Window: Equatable, Codable, Sendable {
        public let group: String
        /// "每周" or "五小时", as labelled by the official panel.
        public let window: String
        public let remainingPercent: Double
        public let resetsAt: Date?
        public init(group: String, window: String, remainingPercent: Double, resetsAt: Date? = nil) {
            self.group = group; self.window = window; self.remainingPercent = remainingPercent; self.resetsAt = resetsAt
        }
    }
    public let status: Status
    public let remainingPercent: Double?
    public let groupName: String?
    public let groupTitle: String?
    public let windowTitle: String?
    public let resetsAt: Date?
    public let checkedAt: Date
    public let message: String
    /// Every window the official panel listed; the tightest fields above summarise these.
    public let windows: [Window]
    /// 官方写明「五小时限制暂不适用」的模型组，按面板顺序；可选，旧缓存里没有这一项也能读
    public let fiveHourDisabledGroups: [String]?
    public init(status: Status, remainingPercent: Double? = nil, groupName: String? = nil, checkedAt: Date = Date(), message: String = "", groupTitle: String? = nil, windowTitle: String? = nil, resetsAt: Date? = nil, windows: [Window] = [], fiveHourDisabledGroups: [String]? = nil) {
        self.status = status; self.remainingPercent = remainingPercent; self.groupName = groupName
        self.checkedAt = checkedAt; self.message = message
        self.groupTitle = groupTitle; self.windowTitle = windowTitle; self.resetsAt = resetsAt
        self.windows = windows
        self.fiveHourDisabledGroups = fiveHourDisabledGroups
    }
}

/// Only accepts an explicitly labelled remaining percentage column. A changed or
/// unrecognised official terminal layout is unknown, never zero or an estimate.
public enum AgyQuotaParser {
    static let signInMarkers = ["not signed in", "sign in to", "log in to", "select login method", "not logged in", "please run /login"]
    static let startupLoginMarkers = ["select login method", "please sign in", "sign in to", "log in to", "please run /login", "not logged in"]
    static let confirmMarkers = ["do you trust", "enter confirm", "permission required"]
    /// 某组每周额度用完时，五小时窗口不画进度条，改写
    /// 「Disabled: You have hit your weekly limit, the 5-hour limit does not currently apply.」
    /// （已对照 2026-12-05 agy 1.5.24 真实画面核实，见 AgyQuotaChecks.swift）。
    /// 这句话本身就是官方对该组五小时窗口的明确说明：出现在某组里（「Five Hour Limit Remaining」标签之下，
    /// 或官方不画这个标签时直接出现在组内，含窄容器跨行折行）就算这一组的五小时窗口停用；每周标签下还没给出进度条时出现则不算
    static let fiveHourDisabledMarkers = ["the 5-hour limit does not currently apply"]

    /// 启动阶段（还没发 /usage）就已经明确停在登录交互界面（不含启动横幅里瞬时的 "You are currently not signed in"）
    public static func startupSignInRequired(_ terminal: VirtualTerminal) -> Bool {
        let lower = terminal.normalizedText.lowercased()
        return startupLoginMarkers.contains { lower.contains($0) }
    }

    /// 屏幕上带登录或确认提示的去重标准化行集合
    public static func noticeSet(_ terminal: VirtualTerminal) -> Set<String> {
        Set(terminal.lines.compactMap { line -> String? in
            let normalized = line.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
                .lowercased()
            guard !normalized.isEmpty else { return nil }
            return (signInMarkers + confirmMarkers).contains { normalized.contains($0) } ? normalized : nil
        })
    }

    /// 发出 /usage 之后的这次解析能不能当最终结果。读到额度就算；「要登录」「要确认」只有在发命令之后
    /// 屏幕上出现了此前没有的新提示内容才算：既不受启动横幅重画多出一份的影响，也能在横幅被清掉、换出真正登录提示时立即认出
    public static func settles(_ reading: AgyQuotaReading, notices: Set<String>, baseline: Set<String>) -> Bool {
        switch reading.status {
        case .available: return true
        case .signInRequired, .confirmationRequired: return !notices.subtracting(baseline).isEmpty
        case .unknown, .unavailable: return false
        }
    }

    /// 从还原好的终端屏幕解析：只看现在显示的这一屏（局部重画、清屏后的旧帧不算）
    public static func parse(terminal: VirtualTerminal, now: Date = Date()) -> AgyQuotaReading {
        parse(terminal.lines.joined(separator: "\n"), now: now)
    }

    public static func parse(_ output: String, now: Date = Date()) -> AgyQuotaReading {
        let plain = output
            .replacingOccurrences(of: "\u{1B}\\][^\\u0007]*(?:\\u0007|\u{1B}\\\\)", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{1B}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
        let lower = plain.lowercased()
        // 额度面板在屏幕上就以面板为准：agy 启动横幅里即使已登录也会写「You are currently not signed in」，
        // 还原整屏后它会留在面板上方，不能因此判成未登录
        let hasPanel = lower.contains("quota") && lower.contains("within each group") && lower.contains("5-hour limit")
        if !hasPanel {
            if signInMarkers.contains(where: { lower.contains($0) }) {
                return .init(status: .signInRequired, checkedAt: now, message: "请先在官方 agy CLI 登录")
            }
            if confirmMarkers.contains(where: { lower.contains($0) }) {
                return .init(status: .confirmationRequired, checkedAt: now, message: "官方 CLI 需要交互确认")
            }
            return .init(status: .unknown, checkedAt: now, message: "未识别官方额度面板")
        }
        var group: String?
        var window: String?
        var candidates: [(Double, String, String, Date?)] = []
        var unpairedPercent = false
        /// 官方明确写了停用的窗口：没有百分比，也不当作缺项
        var disabled: Set<String> = []
        var disabledGroups: [String] = []
        /// 停用说明之后的「Refreshes in」不属于上一个有百分比的窗口
        var afterDisabled = false
        /// 同一组内可能跨多行折行的停用说明缓冲（遇到空行、换组、标签或进度条立即清空）
        var disabledBuffer = ""
        for line in plain.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { disabledBuffer = ""; continue }
            let text = trimmed.lowercased()
            if text == "gemini models" {
                group = "Gemini"; window = nil; afterDisabled = false; disabledBuffer = ""; continue
            } else if text == "claude and gpt models" {
                group = "Claude / GPT"; window = nil; afterDisabled = false; disabledBuffer = ""; continue
            } else if text.contains("argon") && trimmed == trimmed.uppercased() {
                // agy 1.5.15 起 Argon 并入 GEMINI MODELS 组（只在「Models within this group」里列名，不单独计额度）；
                // 下面两条只为还没更新的旧版 CLI 保留它单独的每周窗口
                group = "Gemini Argon"; window = nil; afterDisabled = false; disabledBuffer = ""; continue
            }
            if text == "gemini 4 argon weekly limit" {
                group = "Gemini Argon"; window = "每周"; afterDisabled = false; disabledBuffer = ""; continue
            }
            if text == "weekly limit remaining" {
                window = "每周"; disabledBuffer = ""; continue
            } else if text == "five hour limit remaining" {
                window = "五小时"; disabledBuffer = ""; continue
            }
            let prose = text.trimmingCharacters(in: CharacterSet(charactersIn: "│| \t"))
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            let looksLikeUnknownGroupHeader = trimmed == trimmed.uppercased()
                && trimmed.range(of: "[A-Z]", options: .regularExpression) != nil
                // 句子标点（冒号、逗号、句末或后跟空格的句点）说明这是全大写的说明文字；模型名里的「5.5」不算
                && trimmed.range(of: "[:,]|\\.(\\s|$)", options: .regularExpression) == nil
            // 先判定停用说明（支持单行、全大写、窄容器跨行折行、带框线前缀），避免全大写说明被未知组头规则误清
            if let group, window != "每周", !prose.isEmpty, !trimmed.hasPrefix("["),
               !prose.hasPrefix("refreshes in "), !prose.hasPrefix("models within this group"),
               !prose.hasPrefix("within each group"), !prose.hasPrefix("quota ") {
                let combined = disabledBuffer.isEmpty ? prose : (disabledBuffer + " " + prose)
                if fiveHourDisabledMarkers.contains(where: { combined.contains($0) }) {
                    if disabled.insert(group + " · 五小时").inserted { disabledGroups.append(group) }
                    window = nil; afterDisabled = true; disabledBuffer = ""; continue
                }
                if !looksLikeUnknownGroupHeader {
                    disabledBuffer = String(combined.prefix(500))
                }
            }
            if looksLikeUnknownGroupHeader {
                group = nil; window = nil; afterDisabled = false; disabledBuffer = ""; continue
            }
            if text.hasPrefix("refreshes in "), !candidates.isEmpty, !afterDisabled {
                disabledBuffer = ""
                let parts = text.dropFirst("refreshes in ".count).split(separator: " ")
                var seconds: Double = 0
                var valid = !parts.isEmpty
                for part in parts {
                    guard let suffix = part.last, let number = Double(part.dropLast()), number.isFinite, number >= 0 else { valid = false; break }
                    switch suffix { case "d": seconds += number * 86400; case "h": seconds += number * 3600; case "m": seconds += number * 60; case "s": seconds += number; default: valid = false }
                }
                if valid { candidates[candidates.count - 1].3 = now.addingTimeInterval(seconds) }
                continue
            }
            guard trimmed.contains("%") else { continue }
            disabledBuffer = ""
            // Only the bar line immediately following an explicit remaining label.
            guard let group, let label = window,
                  let range = trimmed.range(of: "[0-9]+(?:\\.[0-9]+)?%$", options: .regularExpression),
                  trimmed.hasPrefix("["),
                  let value = Double(trimmed[range].dropLast()), value.isFinite, (0...100).contains(value) else {
                unpairedPercent = true; continue
            }
            candidates.append((value, group, label, nil)); window = nil; afterDisabled = false
        }
        let required = Set(["Gemini · 每周", "Gemini · 五小时", "Claude / GPT · 每周", "Claude / GPT · 五小时"])
        let received = Set(candidates.map { $0.1 + " · " + $0.2 })
        // 停用的窗口只能顶替自己那一项，不能和百分比同时出现
        guard required.isSubset(of: received.union(disabled)), received.isDisjoint(with: disabled), !unpairedPercent, let tightest = candidates.min(by: { $0.0 < $1.0 }) else {
            return .init(status: .unknown, checkedAt: now, message: "官方额度格式未确认，未推算百分比")
        }
        return .init(status: .available, remainingPercent: tightest.0, groupName: tightest.1 + " · " + tightest.2, checkedAt: now, message: "官方 CLI 剩余额度", groupTitle: tightest.1, windowTitle: tightest.2, resetsAt: tightest.3,
                     windows: candidates.map { AgyQuotaReading.Window(group: $0.1, window: $0.2, remainingPercent: $0.0, resetsAt: $0.3) },
                     fiveHourDisabledGroups: disabledGroups.isEmpty ? nil : disabledGroups)
    }
}

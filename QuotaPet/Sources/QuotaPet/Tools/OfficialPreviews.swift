import AppKit
import SwiftUI
import QuotaPetCore

/// QuotaPet --render-official-previews <dir>：正常模式额度面板的预览图。
/// 只用合成读数，不运行 agy CLI，不读本机设置或账号。
@MainActor
enum OfficialPreviews {
    static func renderAll(to dir: URL) {
        _ = NSApplication.shared
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let now = Date()
        let reading = sampleReading(now: now)
        let unknown = AgyQuotaReading(status: .signInRequired, checkedAt: now.addingTimeInterval(-60))
        let gardener = OfficialPetChoice(rawValue: "agy-stargazer")!
        let samples: [(String, OfficialQuotaEntry, OfficialPetChoice, AgyQuotaReading?, String)] = [
            ("official-agy", .antigravity, .antigravity, reading, ""),
            ("official-agy-gardener", .antigravity, gardener, reading, ""),
            // 某组每周额度用完、官方注明五小时窗口停用时：这组只显示每周窗口
            ("official-agy-five-hour-disabled", .antigravity, .antigravity, weeklyExhaustedReading(now: now), ""),
            ("official-agy-unknown", .antigravity, .antigravity, unknown, tr("额度未知 · 请先在 agy CLI 登录", "Quota unknown · Sign in to agy CLI first")),
            // 选中 Claude / Codex 时 agy 不读取，页签上的 agy 也是「–」
            ("official-claude", .claude, OfficialPetChoice(rawValue: PetStyle.classic.rawValue)!, nil, ""),
            ("official-codex", .codex, OfficialPetChoice(rawValue: PetStyle.dragon.rawValue)!, nil, ""),
            ("official-claude-empty", .claude, OfficialPetChoice(rawValue: PetStyle.classic.rawValue)!, nil, "empty"),
        ]
        let usage = sampleUsage(now: now)
        // First-use fixtures: do not inspect or change the local CLI, account, or preferences.
        let setupStates: [(String, AgyQuotaReading, Bool)] = [
            ("missing", .init(status: .unavailable, message: "未找到官方 agy CLI"), false),
            ("login", .init(status: .signInRequired), false),
            ("confirm", .init(status: .confirmationRequired), false),
            ("retry", .init(status: .unknown, message: "官方额度查询超时或面板格式未识别"), false),
            ("checking", .init(status: .unavailable), true),
        ]
        for language in Language.allCases {
            L10n.language = language
            for (name, setupReading, checking) in setupStates {
                for dark in [false, true] {
                    let view = OfficialOverviewView(entry: .antigravity, choice: .antigravity, artwork: artwork,
                                                    reading: setupReading, querying: checking,
                                                    canOpenAntigravity: true, agySetupWatching: true, fixedNow: now)
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(view, dark: dark),
                                          to: dir.appendingPathComponent("setup-\(name)-\(language.rawValue)\(dark ? "-dark" : "").png"))
                }
            }
        }
        // 过期：上次 CLI 读数是 40 分钟前
        let staleClaude = ClaudeUsageReading(status: .available, windows: [.init(kind: .session, usedPercent: 40, resetsAt: nil)],
                                             checkedAt: now.addingTimeInterval(-40 * 60)).snapshot(now: now)
        // 边界：读数是 14 分钟前的（仍新鲜），最紧张的 Claude / GPT 五小时窗口 5 分钟前已重置
        let resetSoon = sampleReading(now: now.addingTimeInterval(-600), tightResetIn: 300)
        for dark in [false, true] {
            L10n.language = .zhHans
            let view = OfficialOverviewView(entry: .antigravity, choice: .antigravity, artwork: artwork, reading: resetSoon,
                                            agyStatus: tr("额度未知 · 读数已过期或不完整", "Quota unknown · Reading expired or incomplete"),
                                            canOpenAntigravity: true, fixedNow: now)
            PreviewRenderer.write(PreviewRenderer.renderInWindow(view, dark: dark),
                                  to: dir.appendingPathComponent("official-agy-tight-reset\(dark ? "-dark" : "").png"))
        }
        for language in Language.allCases {
            L10n.language = language
            let lang = language == .zhHans ? "" : "-\(language.rawValue)"
            for (name, entry, choice, reading, status) in samples {
                for dark in [false, true] {
                    let view = OfficialOverviewView(entry: entry, choice: choice, artwork: artwork,
                                                    reading: reading, agyStatus: status == "empty" ? "" : status,
                                                    usage: status == "empty" ? [staleClaude] : usage,
                                                    desktopRunning: entry == .claude, canOpenAntigravity: true,
                                                    fixedNow: now)
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(view, dark: dark),
                                          to: dir.appendingPathComponent("\(name)\(lang)\(dark ? "-dark" : "").png"))
                }
            }
        }
        // Claude first-use states use synthetic data, never the local account or CLI.
        let claudeSetupStates: [(String, ClaudeUsageReading, Bool)] = [
            ("missing", .init(status: .unavailable), false),
            ("login", .init(status: .signInRequired), false),
            ("confirm", .init(status: .confirmationRequired), false),
            ("retry", .init(status: .unknown), false),
            ("checking", .init(status: .unavailable), true),
        ]
        for language in Language.allCases {
            L10n.language = language
            for (name, setupReading, checking) in claudeSetupStates {
                for dark in [false, true] {
                    let view = OfficialOverviewView(entry: .claude, choice: OfficialPetChoice(rawValue: PetStyle.classic.rawValue)!,
                                                    artwork: artwork, claudeStatus: checking ? "" : setupReading.problem ?? "",
                                                    usage: [setupReading.snapshot(now: now)], canOpenAntigravity: true,
                                                    claudeReading: setupReading, claudeSetupWatching: true,
                                                    refreshing: checking, fixedNow: now)
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(view, dark: dark),
                                          to: dir.appendingPathComponent("claude-setup-\(name)-\(language.rawValue)\(dark ? "-dark" : "").png"))
                }
            }
        }
        // 有新版本、自动更新没成功时页脚上方的更新条（合成的版本号和地址，不联网）
        let offer = UpdateOffer(version: "0.4.5", pageURL: AppUpdate.releasesPage,
                                download: .init(url: AppUpdate.releasesPage, sha256: String(repeating: "0", count: 64), size: 1))
        for language in Language.allCases {
            L10n.language = language
            let lang = language == .zhHans ? "" : "-\(language.rawValue)"
            let updates: [(String, UpdateStatus)] = [
                ("official-update", .available(offer)),
                // 还没有安装包信息（取它时被限流，或重启后只记得版本号）：点了先重查
                ("official-update-no-package", .available(UpdateOffer(version: "0.4.5", pageURL: AppUpdate.releasesPage, download: nil))),
                ("official-update-failed", .failed(offer, tr("下载失败", "Download failed"))),
                // 检查更新被 GitHub 限流、手动重查中、重查非限流失败：到时间前给发布页，到时间后给「重新检查」
                ("official-update-ratelimited", .rateLimited(until: now.addingTimeInterval(40 * 60))),
                ("official-update-ratelimited-ready", .rateLimited(until: now.addingTimeInterval(-60))),
                ("official-update-checking", .checking),
                ("official-update-recheck-failed", .recheckFailed(until: now.addingTimeInterval(60))),
            ]
            for (name, status) in updates {
                for dark in [false, true] {
                    let view = OfficialOverviewView(entry: .claude, choice: OfficialPetChoice(rawValue: PetStyle.classic.rawValue)!,
                                                    artwork: artwork, usage: usage, desktopRunning: true, canOpenAntigravity: true,
                                                    update: status, fixedNow: now)
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(view, dark: dark),
                                          to: dir.appendingPathComponent("\(name)\(lang)\(dark ? "-dark" : "").png"))
                }
            }
        }
        renderCodexResets(to: dir, now: now, usage: usage)
        for language in Language.allCases {
            L10n.language = language
            let lang = language == .zhHans ? "" : "-\(language.rawValue)"
            let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
            L10n.language = language  // 新建设置时会按系统语言重设一次
            // 自定义形象：临时文件夹里放自带的图当样例，不读本机用户加的图片
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("QuotaPetPreview-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = CustomPetStore(directory: folder)
            var sample: OfficialPetChoice?
            if let art = PaintedArt.root?.appendingPathComponent("agy"),
               let pet = try? store.add(from: art.appendingPathComponent("gardener-panel.png")) {
                try? store.setImage(art.appendingPathComponent("gardener-panel-sleeping.png"), state: .sleeping, of: pet.id)
                try? store.rename(pet.id, to: tr("小花", "Flora"))
                sample = .custom(pet.id, for: .codex)
            }
            let empty = CustomPetStore(directory: nil)
            // 后面几张是鼠标停在某个头像上时的样子
            let classic = OfficialPetChoice(rawValue: PetStyle.classic.rawValue)!
            let pages: [(String, OfficialPetChoice?, PetPreviewStyle, Int)] = [
                ("official-settings", nil, .stage, 0),
                ("official-settings-hover", classic, .stage, 0),
                ("official-settings-hover-agy", .antigravity, .stage, 3),
                ("official-settings-hover-custom", sample, .stage, 0),
                ("official-settings-list", classic, .list, 2),
                ("official-settings-list-agy", .antigravity, .list, 11),
                ("official-settings-list-custom", sample, .list, 0),
            ]
            for (name, previewing, style, start) in pages {
                settings.petPreview = style
                for dark in [false, true] {
                    let store = previewing?.customID == nil ? empty : store
                    let view = OfficialSettingsView(settings: settings, customPets: store,
                                                    stateArt: { choice, state in
                                                        choice.customID.map { store.image($0, state) } ?? stateArt(choice, state)
                                                    }, appVersion: "0.4.15",
                                                    family: previewing?.entry, previewing: previewing,
                                                    previewStart: start, onBack: {})
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(view, dark: dark),
                                          to: dir.appendingPathComponent("\(name)\(lang)\(dark ? "-dark" : "").png"))
                }
            }
            if let id = sample?.customID {
                for dark in [false, true] {
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(CustomPetEditor(store: store, id: id, onBack: {}), dark: dark),
                                          to: dir.appendingPathComponent("official-custom-pet\(lang)\(dark ? "-dark" : "").png"))
                }
                // 默认图丢了：设置页显示问号，编辑页可以重新选图或删除
                try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id)-normal.png"))
                for dark in [false, true] {
                    let settingsPage = OfficialSettingsView(settings: settings, customPets: store,
                                                            stateArt: { choice, state in
                                                                choice.customID.map { store.image($0, state) } ?? stateArt(choice, state)
                                                            }, appVersion: "0.4.15", family: .codex, onBack: {})
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(settingsPage, dark: dark),
                                          to: dir.appendingPathComponent("official-settings-missing\(lang)\(dark ? "-dark" : "").png"))
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(CustomPetEditor(store: store, id: id, onBack: {}), dark: dark),
                                          to: dir.appendingPathComponent("official-custom-pet-missing\(lang)\(dark ? "-dark" : "").png"))
                }
            }
        }
        print("正常模式面板预览图已写入 \(dir.path)")
    }

    /// Codex 重置卡那一行的各种情况
    private static func renderCodexResets(to dir: URL, now: Date, usage: [UsageSnapshot]) {
        func cards(_ count: Int, _ expirations: [Date?]?) -> CodexResetState {
            CodexResetState(cached: CodexResetCredits(availableCount: count, expirations: expirations,
                                                      checkedAt: now.addingTimeInterval(-20 * 60)), now: now)
        }
        var unknown = CodexResetState()
        unknown.apply(.failed)
        let week = now.addingTimeInterval(7 * 86400 + 8 * 3600), later = now.addingTimeInterval(12 * 86400)
        // Codex 日志读数是 2 小时前的：额度变灰，重置卡不跟着灰
        let stale = usage.map { snapshot in
            var snapshot = snapshot
            if snapshot.provider == .codex { snapshot.officialAt = now.addingTimeInterval(-2 * 3600) }
            return snapshot
        }
        let samples: [(String, CodexResetState, Bool, [UsageSnapshot])] = [
            ("two", cards(2, [week, later]), false, usage),
            ("one", cards(1, [week]), false, usage),
            ("truncated", cards(5, [week, later]), false, usage),
            ("count-only", cards(2, nil), false, usage),
            ("no-expiry", cards(2, [nil, nil]), false, usage),
            ("urgent", cards(2, [now.addingTimeInterval(26 * 3600), week]), false, usage),
            ("unknown", unknown, false, usage),
            ("expanded", cards(5, [week, later]), true, usage),
            ("stale-quota", cards(2, [week, later]), false, stale),
        ]
        for language in Language.allCases {
            L10n.language = language
            let lang = language == .zhHans ? "" : "-\(language.rawValue)"
            for (name, resets, expanded, usage) in samples {
                for dark in [false, true] {
                    let view = OfficialOverviewView(entry: .codex, choice: OfficialPetChoice(rawValue: PetStyle.dragon.rawValue)!,
                                                    artwork: artwork, usage: usage, canOpenAntigravity: true,
                                                    codexResets: resets, resetsExpanded: .constant(expanded), fixedNow: now)
                    PreviewRenderer.write(PreviewRenderer.renderInWindow(view, dark: dark),
                                          to: dir.appendingPathComponent("official-codex-resets-\(name)\(lang)\(dark ? "-dark" : "").png"))
                }
            }
        }
    }

    /// 合成的官方面板：两组各有每周和五小时窗口（agy 1.5.15 起 Argon 并入 Gemini 组，不再单列）
    static func sampleReading(now: Date, tightResetIn: TimeInterval = 95 * 60) -> AgyQuotaReading {
        let checked = now.addingTimeInterval(-4 * 60)
        let windows = [
            AgyQuotaReading.Window(group: "Gemini", window: "每周", remainingPercent: 62.5, resetsAt: now.addingTimeInterval(3 * 86400 + 5 * 3600)),
            AgyQuotaReading.Window(group: "Gemini", window: "五小时", remainingPercent: 81, resetsAt: now.addingTimeInterval(2 * 3600 + 40 * 60)),
            AgyQuotaReading.Window(group: "Claude / GPT", window: "每周", remainingPercent: 91, resetsAt: nil),
            AgyQuotaReading.Window(group: "Claude / GPT", window: "五小时", remainingPercent: 18, resetsAt: now.addingTimeInterval(tightResetIn)),
        ]
        let top = windows[3]
        return AgyQuotaReading(status: .available, remainingPercent: top.remainingPercent,
                               groupName: top.group + " · " + top.window, checkedAt: checked, message: "",
                               groupTitle: top.group, windowTitle: top.window, resetsAt: top.resetsAt, windows: windows)
    }

    /// 合成的官方面板：Claude / GPT 每周额度用完，官方写明五小时窗口不适用，只有三个窗口
    static func weeklyExhaustedReading(now: Date) -> AgyQuotaReading {
        let windows = sampleReading(now: now).windows.filter { !($0.group == "Claude / GPT" && $0.window == "五小时") }.map {
            $0.group == "Claude / GPT" ? AgyQuotaReading.Window(group: $0.group, window: $0.window, remainingPercent: 0,
                                                                  resetsAt: now.addingTimeInterval(2 * 86400 + 3 * 3600)) : $0
        }
        let top = windows[2]
        return AgyQuotaReading(status: .available, remainingPercent: top.remainingPercent,
                               groupName: top.group + " · " + top.window, checkedAt: now.addingTimeInterval(-4 * 60), message: "",
                               groupTitle: top.group, windowTitle: top.window, resetsAt: top.resetsAt, windows: windows,
                               fiveHourDisabledGroups: ["Claude / GPT"])
    }

    /// 合成的 Claude（CLI /usage 读数，带 30 分钟前的一次用来算速度）和 Codex（日志里带重置时间的读数）
    static func sampleUsage(now: Date) -> [UsageSnapshot] {
        let session = now.addingTimeInterval(2 * 3600 + 7 * 60), week = now.addingTimeInterval(4 * 86400 + 11 * 3600)
        func reading(_ ago: TimeInterval, _ s: Double, _ w: Double) -> ClaudeUsageReading {
            ClaudeUsageReading(status: .available, windows: [
                .init(kind: .session, usedPercent: s, resetsAt: session),
                .init(kind: .week, usedPercent: w, resetsAt: week),
            ], checkedAt: now.addingTimeInterval(-ago))
        }
        let claude = reading(4 * 60, 66, 41).snapshot(now: now, history: [reading(34 * 60, 58, 40)])
        let read = now.addingTimeInterval(-6 * 60)
        let codex = UsageSnapshot(provider: .codex, windows: [
            UsageWindow(id: "five_hour", title: UsageWindow.title(minutes: 300), duration: 5 * 3600, percent: 34, official: 34,
                        officialAt: read, startedAt: now.addingTimeInterval(-2 * 3600), resetsAt: now.addingTimeInterval(3 * 3600)),
            UsageWindow(id: "seven_day", title: UsageWindow.title(minutes: 10080), duration: 7 * 86400, percent: 57, official: 57,
                        officialAt: read, startedAt: now.addingTimeInterval(-4 * 86400), resetsAt: now.addingTimeInterval(3 * 86400),
                        burnLookback: 86400),
        ], generatedAt: now, officialAt: read, lastActiveAt: read, notes: [])
        return [claude, codex]
    }

    static func stateArt(_ choice: OfficialPetChoice, _ state: PetState) -> NSImage? {
        let file = choice.file(state: state, panel: true)
        guard OfficialMenuController.artExists(file) else { return nil }
        return PaintedArt.root.flatMap { NSImage(contentsOf: $0.appendingPathComponent(file)) }
    }

    static func artwork(_ choice: OfficialPetChoice, _ mood: PetMood) -> NSImage {
        let file = OfficialPetChoice.resolved(choice.file(mood: mood, panel: true), exists: OfficialMenuController.artExists)
        let url = PaintedArt.root?.appendingPathComponent(file)
        return url.flatMap { NSImage(contentsOf: $0) } ?? NSImage(systemSymbolName: "pawprint", accessibilityDescription: nil)!
    }
}

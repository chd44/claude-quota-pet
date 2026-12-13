import Combine
import Foundation
import ServiceManagement
import QuotaPetCore

/// 用户设置，存在 UserDefaults 里
@MainActor
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults
    let allowsSystemActions: Bool

    @Published var menuBarText: MenuBarTextMode {
        didSet { defaults.set(menuBarText.rawValue, forKey: Keys.menuBarText) }
    }
    /// 什么时候出现在菜单栏：Claude 打开时 / 一直
    @Published var visibility: MenuBarVisibility {
        didSet { defaults.set(visibility.rawValue, forKey: Keys.visibility) }
    }
    /// Claude 的宠物形象
    @Published var petStyle: PetStyle {
        didSet { defaults.set(petStyle.rawValue, forKey: Keys.petStyle) }
    }
    /// 正常模式的静态宠物：独立保存，允许 Claude 和 Codex 的全部形象。
    @Published var officialPetChoice: OfficialPetChoice {
        didSet { defaults.set(officialPetChoice.rawValue, forKey: Keys.officialPetStyle) }
    }
    /// 每家记住的形象（自带的或自定义的），看别家时不丢
    private var officialClaudePet: OfficialPetChoice {
        didSet { defaults.set(officialClaudePet.rawValue, forKey: Keys.officialClaudePetStyle) }
    }

    private var officialCodexPet: OfficialPetChoice {
        didSet { defaults.set(officialCodexPet.rawValue, forKey: Keys.officialCodexPetStyle) }
    }

    private var officialAntigravityPet: OfficialPetChoice {
        didSet { defaults.set(officialAntigravityPet.rawValue, forKey: Keys.officialAntigravityPetChoice) }
    }

    /// 现在跟着哪家，以及每家记住的形象
    var officialSelection: OfficialPetSelection {
        OfficialPetSelection(choice: officialPetChoice, claude: officialClaudePet, codex: officialCodexPet,
                             antigravity: officialAntigravityPet)
    }

    /// 只有真正的点选才保护十分钟。重选同一项也算，自动切换、启动修复和删除回退不算。
    private(set) var lastManualSelection: TimeInterval?

    func selectOfficialPet(_ choice: OfficialPetChoice) {
        lastManualSelection = ProcessInfo.processInfo.systemUptime
        var selection = officialSelection
        selection.select(choice)
        saveOfficialSelection(selection)
    }

    func selectOfficialEntry(_ entry: OfficialQuotaEntry, manually: Bool = true) {
        if manually { lastManualSelection = ProcessInfo.processInfo.systemUptime }
        var selection = officialSelection
        selection.select(entry: entry)
        saveOfficialSelection(selection)
    }

    /// 删掉自定义形象时调用：用着它的几家换回自己的第一款
    func forgetCustomPet(_ id: String) {
        var selection = officialSelection
        guard OfficialQuotaEntry.allCases.contains(where: { selection.choice(for: $0).customID == id }) else { return }
        selection.forget(customID: id)
        saveOfficialSelection(selection)
    }

    private func saveOfficialSelection(_ selection: OfficialPetSelection) {
        officialClaudePet = selection.choice(for: .claude)
        officialCodexPet = selection.choice(for: .codex)
        officialAntigravityPet = selection.choice(for: .antigravity)
        if officialPetChoice != selection.choice { officialPetChoice = selection.choice }
    }

    /// Codex 的宠物形象（和 Claude 各选各的，见 PetStyle.codexChoices）
    @Published var codexPetStyle: PetStyle {
        didSet { defaults.set(codexPetStyle.rawValue, forKey: Keys.codexPetStyle) }
    }
    /// 本机有 Codex 的记录时，在面板、菜单栏上显示它、给它发提醒
    @Published var showCodex: Bool {
        didSet { defaults.set(showCodex, forKey: Keys.showCodex) }
    }
    /// 菜单栏和面板自动跟随正在用的那家（ActiveService）
    @Published var autoFollowActive: Bool {
        didSet { defaults.set(autoFollowActive, forKey: Keys.autoFollowActive) }
    }
    /// 设置页里鼠标停在头像上时的预览排法
    @Published var petPreview: PetPreviewStyle {
        didSet { defaults.set(petPreview.rawValue, forKey: Keys.petPreview) }
    }
    /// 每小时通过官方 Codex CLI 查一次重置卡（CodexResetMonitor）；只查看，不会使用
    @Published var showCodexResets: Bool {
        didSet { defaults.set(showCodexResets, forKey: Keys.showCodexResets) }
    }
    /// 每天向 GitHub 查一次有没有新版本（AppUpdate）；有新版时面板和菜单里出现更新按钮
    @Published var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: Keys.checkForUpdates) }
    }
    /// 上一次检查新版本有结果的时间（查到、被限流、或明天多半还一样的失败），满一天再查；
    /// 没联网、没拿到 GitHub 答复的失败不记这里（见 updateRetryAt）
    var updateLastAttempt: Date? {
        get { defaults.object(forKey: Keys.updateLastAttempt) as? Date }
        set { defaults.set(newValue, forKey: Keys.updateLastAttempt) }
    }
    /// 没拿到 GitHub 答复（超时、DNS、连不上等）后，下一次自动重试最早的时间
    var updateRetryAt: Date? {
        get { defaults.object(forKey: Keys.updateRetryAt) as? Date }
        set { defaults.set(newValue, forKey: Keys.updateRetryAt) }
    }
    /// 这一轮已经连续没拿到 GitHub 答复的次数；用完退避次数就等明天
    var updateTransientFailures: Int {
        get { defaults.integer(forKey: Keys.updateTransientFailures) }
        set {
            if newValue == 0 { defaults.removeObject(forKey: Keys.updateTransientFailures) }
            else { defaults.set(newValue, forKey: Keys.updateTransientFailures) }
        }
    }
    /// 上次检查新版本被 GitHub 限流时，可以手动重查的时间；重启后接着显示限流提示。查成功就清掉
    var updateRateLimitedUntil: Date? {
        get { defaults.object(forKey: Keys.updateRateLimitedUntil) as? Date }
        set { defaults.set(newValue, forKey: Keys.updateRateLimitedUntil) }
    }
    /// 已经查到、还没装的新版本号（只有版本号）；重启后更新按钮还在，装好或 GitHub 说已是最新就清掉
    var updateKnownVersion: String? {
        get { defaults.string(forKey: Keys.updateKnownVersion) }
        set { defaults.set(newValue, forKey: Keys.updateKnownVersion) }
    }
    @Published var animatePet: Bool {
        didSet { defaults.set(animatePet, forKey: Keys.animatePet) }
    }
    /// legacy：只给演示模式的旧设置页。正常模式不发通知（NotificationManager 已删除）
    @Published var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Keys.notificationsEnabled) }
    }
    /// legacy：用量提醒的阈值（百分比），只给演示模式的旧设置页
    @Published var thresholds: [Int] {
        didSet { defaults.set(thresholds, forKey: Keys.thresholds) }
    }
    /// legacy：照最近的速度快用完时提前提醒（见 UsageWindow.warningLead），只给演示模式的旧设置页
    @Published var notifyRunningOut: Bool {
        didSet { defaults.set(notifyRunningOut, forKey: Keys.notifyRunningOut) }
    }
    /// legacy：额度恢复时提醒，只给演示模式的旧设置页
    @Published var notifyOnReset: Bool {
        didSet { defaults.set(notifyOnReset, forKey: Keys.notifyOnReset) }
    }
    /// 界面语言；nil = 跟随系统
    @Published var language: Language? {
        // 在 willSet 里切换：@Published 赋值时就会通知订阅者（早于 didSet），它们要读到新语言
        willSet { L10n.language = newValue ?? .preferred() }
        didSet { defaults.set(language?.rawValue, forKey: Keys.language) }
    }
    /// 开机自启设置失败时系统给的原因（界面上再套一句提示，跟着界面语言走）
    @Published private(set) var launchAtLoginError: String?
    /// 打开了开机自启，但要用户在「系统设置 → 通用 → 登录项」里允许（以前在那里关掉过）。已经帮用户打开了那一页
    var launchAtLoginNeedsApproval: Bool { allowsSystemActions && SMAppService.mainApp.status == .requiresApproval }
    var desktopAutoLaunchNeedsApproval: Bool { allowsSystemActions && desktopService.status == .requiresApproval }
    /// 系统设置里没允许 QuotaPet 发通知时设置页要说一声。原来由已删除的 NotificationManager 更新，现在没有地方写它，恒为 false（只有演示设置页读）
    @Published var notificationsDenied = false

    /// defaults：渲染预览图时用临时的一份，不动本机真实的设置
    init(defaults: UserDefaults = .standard, allowsSystemActions: Bool = true) {
        self.defaults = defaults
        self.allowsSystemActions = allowsSystemActions
        defaults.register(defaults: [
            Keys.animatePet: true,
            Keys.autoFollowActive: true,
            Keys.showCodexResets: true,
            Keys.checkForUpdates: true,
            Keys.notificationsEnabled: true,
            Keys.thresholds: [75, 90, 100],
            Keys.notifyRunningOut: true,
            Keys.notifyOnReset: true,
            Keys.showCodex: true,
        ])
        menuBarText = MenuBarTextMode(rawValue: defaults.string(forKey: Keys.menuBarText) ?? "") ?? .session
        visibility = MenuBarVisibility(rawValue: defaults.string(forKey: Keys.visibility) ?? "") ?? .withClaude
        // 存的形象不在这家的那一组里（比如以前的版本存的）就用那组的第一款
        petStyle = PetStyle(rawValue: defaults.string(forKey: Keys.petStyle) ?? "").flatMap { PetStyle.claudeChoices.contains($0) ? $0 : nil }
            ?? PetStyle.claudeChoices[0]
        let initialOfficialPet = OfficialPetChoice(rawValue: defaults.string(forKey: Keys.officialPetStyle) ?? "")
            ?? OfficialPetChoice(rawValue: defaults.string(forKey: Keys.petStyle) ?? "")
            ?? OfficialPetChoice(rawValue: PetStyle.classic.rawValue)!
        officialPetChoice = initialOfficialPet
        func saved(_ key: String, for entry: OfficialQuotaEntry) -> OfficialPetChoice? {
            guard let pet = OfficialPetChoice(rawValue: defaults.string(forKey: key) ?? ""), pet.entry == entry else { return nil }
            return pet
        }
        let initialOfficialSelection = OfficialPetSelection(choice: initialOfficialPet,
            claude: saved(Keys.officialClaudePetStyle, for: .claude) ?? saved(Keys.petStyle, for: .claude),
            codex: saved(Keys.officialCodexPetStyle, for: .codex) ?? saved(Keys.codexPetStyle, for: .codex),
            antigravity: saved(Keys.officialAntigravityPetChoice, for: .antigravity))
        officialClaudePet = initialOfficialSelection.choice(for: .claude)
        officialCodexPet = initialOfficialSelection.choice(for: .codex)
        officialAntigravityPet = initialOfficialSelection.choice(for: .antigravity)
        codexPetStyle = PetStyle(rawValue: defaults.string(forKey: Keys.codexPetStyle) ?? "")
            .flatMap { PetStyle.codexChoices.contains($0) ? $0 : nil } ?? PetStyle.codexChoices[0]
        showCodex = defaults.bool(forKey: Keys.showCodex)
        animatePet = defaults.bool(forKey: Keys.animatePet)
        autoFollowActive = defaults.bool(forKey: Keys.autoFollowActive)
        petPreview = PetPreviewStyle(rawValue: defaults.string(forKey: Keys.petPreview) ?? "") ?? .stage
        showCodexResets = defaults.bool(forKey: Keys.showCodexResets)
        checkForUpdates = defaults.bool(forKey: Keys.checkForUpdates)
        notificationsEnabled = defaults.bool(forKey: Keys.notificationsEnabled)
        thresholds = (defaults.array(forKey: Keys.thresholds) as? [Int]) ?? [75, 90, 100]
        notifyRunningOut = defaults.bool(forKey: Keys.notifyRunningOut)
        notifyOnReset = defaults.bool(forKey: Keys.notifyOnReset)
        language = Language(rawValue: defaults.string(forKey: Keys.language) ?? "")
        L10n.language = language ?? .preferred()  // init 里不会触发 willSet
    }

    /// 用户在设置里关掉、不在面板和菜单栏上显示的几家
    var hiddenProviders: Set<ProviderID> { Self.hiddenProviders(showCodex: showCodex) }

    nonisolated static func hiddenProviders(showCodex: Bool) -> Set<ProviderID> { showCodex ? [] : [.codex] }

    /// 开机自启（SMAppService，macOS 13+）。设置页的开关用它：是用户自己开关的
    var launchAtLogin: Bool {
        get { allowsSystemActions && (SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval) }
        set { setLaunchAtLogin(newValue, byUser: true) }
    }

    /// 开关开机自启。开关成功过一次就不再替用户自动打开（FirstLaunch.loginItemPendingKey，规则见 clearsLoginItemPending）。
    /// byUser：用户在设置里点的。要在系统设置里允许时，只有用户自己点的才帮他打开「登录项」那一页
    func setLaunchAtLogin(_ on: Bool, byUser: Bool) {
        guard allowsSystemActions else { return }
        objectWillChange.send()
        let service = SMAppService.mainApp
        var succeeded = true
        do {
            if on {
                try service.register()
            } else {
                try service.unregister()
            }
            launchAtLoginError = nil
        } catch {
            succeeded = false
            launchAtLoginError = error.localizedDescription
        }
        // 注册上了，只是用户以前在系统设置里关掉过：报错没用，要去「登录项」里允许
        if on && launchAtLoginNeedsApproval {
            succeeded = true
            launchAtLoginError = nil
            if byUser { SMAppService.openSystemSettingsLoginItems() }
        }
        if LaunchModeTransition.shouldDisablePrevious(enabling: on, succeeded: succeeded,
                                                       active: service.status == .enabled,
                                                       needsApproval: launchAtLoginNeedsApproval) {
            do {
                if desktopService.status == .enabled || desktopService.status == .requiresApproval {
                    try desktopService.unregister()
                }
                defaults.set(false, forKey: "desktopAutoLaunchEnabled")
                defaults.synchronize()
                desktopAutoLaunchError = nil
            } catch {
                launchAtLoginError = tr("主程序登录启动已开启，但关闭桌面助手失败：\(error.localizedDescription)",
                                        "Main app login launch is on, but the desktop helper could not be disabled: \(error.localizedDescription)")
            }
        }
        if FirstLaunch.clearsLoginItemPending(enabling: on, succeeded: succeeded, bundlePath: Bundle.main.bundlePath) {
            defaults.removeObject(forKey: FirstLaunch.loginItemPendingKey)
        }
    }

    private var desktopService: SMAppService { .agent(plistName: "dev.quotapet.launcher.plist") }
    @Published private(set) var desktopAutoLaunchError: String?
    var desktopAutoLaunch: Bool {
        get { allowsSystemActions && defaults.bool(forKey: "desktopAutoLaunchEnabled") && (desktopService.status == .enabled || desktopService.status == .requiresApproval) }
        set {
            guard allowsSystemActions else { return }
            objectWillChange.send()
            do {
                if newValue { try desktopService.register() } else { try desktopService.unregister() }
                defaults.set(newValue, forKey: "desktopAutoLaunchEnabled")
                defaults.set(false, forKey: "desktopAutoLaunchPaused")
                defaults.synchronize()
                desktopAutoLaunchError = desktopService.status == .requiresApproval
                    ? tr("请在系统设置的登录项中允许后台助手", "Allow the background helper in System Settings → Login Items") : nil
                if LaunchModeTransition.shouldDisablePrevious(enabling: newValue, succeeded: true,
                                                               active: desktopService.status == .enabled,
                                                               needsApproval: desktopAutoLaunchNeedsApproval) {
                    do {
                        let previous = SMAppService.mainApp
                        if previous.status == .enabled || previous.status == .requiresApproval {
                            try previous.unregister()
                        }
                        launchAtLoginError = nil
                    } catch {
                        desktopAutoLaunchError = tr("桌面助手已开启，但关闭主程序登录启动失败：\(error.localizedDescription)",
                                                    "Desktop helper is on, but main app login launch could not be disabled: \(error.localizedDescription)")
                    }
                }

            } catch { desktopAutoLaunchError = error.localizedDescription }
        }
    }
    /// 自动跟随：每家最近一次「主动开始」的时间（只存时间，不存内容）。重启后恢复，长任务跨重启仍保持跟随优先。
    /// 比 now 还晚的（系统时间往回拨之前存的）不恢复，并且从设置里永久删掉：时间追上以后、下次启动都不能再冒出来
    func followStarts(now: Date) -> [OfficialQuotaEntry: Date] {
        let stored = defaults.dictionary(forKey: Keys.followStarts) as? [String: Double] ?? [:]
        let limit = now.addingTimeInterval(ActivityLedger.futureTolerance)
        var result: [OfficialQuotaEntry: Date] = [:]
        for entry in OfficialQuotaEntry.allCases {
            if let seconds = stored[String(describing: entry)], seconds.isFinite {
                let date = Date(timeIntervalSince1970: seconds)
                if date <= limit { result[entry] = date }
            }
        }
        if result.count != stored.count { saveFollowStarts(result) }
        return result
    }

    /// QuotaPet 自己最近一次用 Claude Code CLI 查额度的起止时间（只存两个时间）。重启后补扫到的 history.jsonl
    /// 如果是那次查询留下的，不能算成用户的主动开始（本次运行的查询时段只在内存里）
    func ownClaudeQuery() -> (started: Date, ended: Date)? {
        guard let pair = defaults.array(forKey: Keys.ownClaudeQuery) as? [Double], pair.count == 2,
              pair.allSatisfy(\.isFinite), pair[1] >= pair[0] else { return nil }
        return (Date(timeIntervalSince1970: pair[0]), Date(timeIntervalSince1970: pair[1]))
    }

    func saveOwnClaudeQuery(started: Date, ended: Date) {
        defaults.set([started.timeIntervalSince1970, ended.timeIntervalSince1970], forKey: Keys.ownClaudeQuery)
    }

    /// Codex 日志里已经判定无效的未来记录（只存会话文件名的指纹和记录时间，见 CodexRejectedRecords）：重启后冷扫描也不读回来
    func codexRejectedRecords() -> CodexRejectedRecords {
        let defaults = defaults
        let stored = defaults.dictionary(forKey: Keys.codexRejected) as? [String: Double] ?? [:]
        return CodexRejectedRecords(stored: stored, save: { defaults.set($0, forKey: Keys.codexRejected) })
    }

    func saveFollowStarts(_ starts: [OfficialQuotaEntry: Date]) {
        defaults.set(Dictionary(uniqueKeysWithValues: starts.map { (String(describing: $0.key), $0.value.timeIntervalSince1970) }),
                     forKey: Keys.followStarts)
    }

    func pauseDesktopAutoLaunch() {
        defaults.set(true, forKey: "desktopAutoLaunchPaused")
        defaults.synchronize()
    }
    func resumeDesktopAutoLaunch() {
        defaults.set(false, forKey: "desktopAutoLaunchPaused")
        defaults.synchronize()
    }

    private enum Keys {
        static let menuBarText = "menuBarText"
        static let visibility = "visibility"
        static let petStyle = "petStyle"
        static let officialPetStyle = "officialPetStyle"
        static let officialClaudePetStyle = "officialClaudePetStyle"
        static let officialCodexPetStyle = "officialCodexPetStyle"
        static let officialAntigravityPetChoice = "officialAntigravityPetChoice"
        static let codexPetStyle = "codexPetStyle"
        static let showCodex = "showCodex"
        static let animatePet = "animatePet"
        static let autoFollowActive = "autoFollowActive"
        static let petPreview = "petPreviewStyle"
        static let showCodexResets = "showCodexResets"
        static let checkForUpdates = "checkForUpdates"
        static let updateLastAttempt = "updateLastAttempt"
        static let updateRateLimitedUntil = "updateRateLimitedUntil"
        static let updateRetryAt = "updateRetryAt"
        static let updateTransientFailures = "updateTransientFailures"
        static let updateKnownVersion = "updateKnownVersion"
        static let followStarts = "followStarts"
        static let ownClaudeQuery = "lastOwnClaudeQuery"
        static let codexRejected = "codexRejectedRecords"
        static let notificationsEnabled = "notificationsEnabled"
        static let thresholds = "thresholds"
        static let notifyRunningOut = "notifyRunningOut"
        static let notifyOnReset = "notifyOnReset"
        static let language = "language"
    }
}

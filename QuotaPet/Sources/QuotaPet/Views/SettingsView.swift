import ServiceManagement
import SwiftUI
import QuotaPetCore

/// 设置页：顶部按「通用 / Claude / Codex」分页，和面板上的切换条对应；本机没有 Codex 的记录时没有 Codex 这一页
struct SettingsView: View {
    enum Page: Hashable { case general, claude, codex }

    @ObservedObject var settings: AppSettings
    /// 本机有 Codex 的额度记录：多一个 Codex 分页，「什么时候出现」也看 Codex 桌面端（设置里关掉显示时不看）
    var hasCodex = false
    /// Codex 最近一次读数的时间，Codex 分页里说明用
    var codexReadingAt: Date?
    /// 在用 Codex（有数据、没在设置里关掉）：「打开时出现」「什么时候藏起来」要把 Codex 也算上
    var watchesCodex = false
    /// 有桌面端可以跟（见 MenuBarVisibility.shouldShow）；没有时「打开时出现」按一直显示算，说明里要讲
    var canFollowApp = true
    var onBack: () -> Void
    /// 打开时在哪一页（渲染预览图时也用它指定）
    @State var page: Page = .general

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button(action: onBack) {
                    Label(tr("返回", "Back"), systemImage: "chevron.left").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Spacer()
                Text(tr("设置", "Settings")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 44, height: 1)  // 让标题居中
            }

            Picker(tr("设置分页", "Settings page"), selection: $page) {
                Text(tr("通用", "General")).tag(Page.general)
                Text("Claude").tag(Page.claude)
                if hasCodex { Text("Codex").tag(Page.codex) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch page == .codex && !hasCodex ? .general : page {
            case .general: general
            case .claude: claude
            case .codex: codex
            }
        }
        .padding(14)
    }


    @ViewBuilder private var general: some View {
        SettingsGroup(tr("菜单栏", "Menu Bar")) {
            VStack(alignment: .leading, spacing: 5) {
                Text(tr("什么时候出现", "When to show")).font(.system(size: 12))
                Picker(tr("什么时候出现", "When to show"), selection: $settings.visibility) {
                    ForEach(MenuBarVisibility.allCases) { Text($0.label(codex: watchesCodex)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(settings.visibility.note(codex: watchesCodex, canFollow: canFollowApp))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(tr("宠物旁边显示", "Next to the pet")).font(.system(size: 12))
                Picker(tr("宠物旁边显示", "Next to the pet"), selection: $settings.menuBarText) {
                    ForEach(MenuBarTextMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            SwitchRow(tr("宠物动画", "Animate pet"), isOn: $settings.animatePet)
        }

        SettingsGroup(tr("提醒", "Notifications")) {
            SwitchRow(tr("用量提醒", "Usage alerts"), isOn: $settings.notificationsEnabled)
            HStack(spacing: 6) {
                Text(tr("提醒阈值", "Alert at")).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                ForEach([50, 75, 90, 100], id: \.self) { threshold in
                    Toggle("\(threshold)%", isOn: thresholdBinding(threshold))
                        .toggleStyle(.button)
                        .controlSize(.small)
                }
            }
            .disabled(!settings.notificationsEnabled)
            SwitchRow(tr("快用完时提前提醒", "Warn before running out"),
                      subtitle: tr("照最近的速度快用完时提醒一次：5 小时额度提前约半小时，每周额度提前约一天",
                                   "Alerts once when the recent pace will use it up: about 30 min ahead for the 5-hour window, a day ahead for the weekly quota"),
                      isOn: $settings.notifyRunningOut)
                .disabled(!settings.notificationsEnabled)
            SwitchRow(tr("额度恢复时提醒", "Notify when quota resets"), isOn: $settings.notifyOnReset)
            if settings.notificationsDenied, settings.notificationsEnabled || settings.notifyOnReset {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("系统设置里没允许 QuotaPet 发通知，上面的提醒都弹不出来。",
                            "QuotaPet isn't allowed to send notifications in System Settings, so these alerts won't appear."))
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(tr("打开通知设置", "Open Notification Settings"), action: openNotificationSettings)
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                }
            }
        }

        SettingsGroup(tr("其他", "Other")) {
            VStack(alignment: .leading, spacing: 5) {
                Text(tr("语言", "Language")).font(.system(size: 12))
                Picker(tr("语言", "Language"), selection: $settings.language) {
                    Text(tr("跟随系统", "System")).tag(Language?.none)
                    ForEach(Language.allCases) { Text($0.nativeName).tag(Language?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            SwitchRow(tr("随桌面 App 自动启动", "Launch with desktop apps"),
                      subtitle: tr("轻量后台助手监听 Claude / Codex；手动退出后暂停，重新打开恢复。终端需安装 shell 集成。", "A lightweight helper watches Claude / Codex. Quitting pauses it until you reopen. Terminal use needs shell integration."),
                      isOn: Binding(get: { settings.desktopAutoLaunch }, set: { settings.desktopAutoLaunch = $0 }))
                .disabled(!settings.allowsSystemActions)
            if let error = settings.desktopAutoLaunchError {
                Text(error).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            SwitchRow(tr("登录时启动主程序", "Launch main app at login"),
                      subtitle: tr("可选；保留你以前的选择，与随 App 启动独立", "Optional; preserves your previous choice, independently of app-triggered launch"),
                      isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
                .disabled(!settings.allowsSystemActions)
            if settings.launchAtLoginNeedsApproval {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(tr("还要在「系统设置 → 通用 → 登录项」里允许 QuotaPet 才会生效",
                            "Allow QuotaPet in System Settings → General → Login Items to finish turning this on"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(tr("打开", "Open")) { SMAppService.openSystemSettingsLoginItems() }
                        .controlSize(.small)
                }
            } else if let error = settings.launchAtLoginError {
                // 只有不在「应用程序」文件夹里运行时，才建议挪过去（在那里也失败了，这句建议帮不上忙）
                Text(FirstLaunch.isInApplicationsFolder(Bundle.main.bundlePath)
                        ? tr("设置失败：\(error)", "Couldn't change this: \(error)")
                        : tr("设置失败：\(error)（把 App 放进「应用程序」文件夹后再试）",
                             "Couldn't change this: \(error) (move the app into the Applications folder and try again)"))
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var claude: some View {
        SettingsGroup(tr("宠物形象", "Pet")) {
            StylePicker(choices: PetStyle.claudeChoices, selection: $settings.petStyle)
        }
    }

    @ViewBuilder private var codex: some View {
        SettingsGroup("Codex") {
            SwitchRow(tr("显示 Codex 的额度", "Show Codex usage"),
                      subtitle: tr("关掉后，面板、菜单栏和提醒都只管 Claude", "When off, the popover, menu bar and alerts only cover Claude"),
                      isOn: $settings.showCodex)
        }

        SettingsGroup(tr("宠物形象", "Pet")) {
            StylePicker(choices: PetStyle.codexChoices, selection: $settings.codexPetStyle)
        }
        .disabled(!settings.showCodex)

        SettingsGroup(tr("数据从哪来", "Where the data comes from")) {
            Text(tr("Codex 每轮对话结束时，会把服务器给的已用百分比和重置时间记在 ~/.codex/sessions 的日志里。QuotaPet 只读这几个数字，不读登录凭据、不联网。网页和云端任务的用量，要等下次在这台 Mac 上用 Codex 时才会更新。",
                    "After every turn, Codex writes the usage percentage and reset time it got from the server to its logs in ~/.codex/sessions. QuotaPet reads only those numbers: no login credentials, no network. Usage from the web or cloud tasks shows up the next time you use Codex on this Mac."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let at = codexReadingAt {
                Text(tr("最近一次读数：\(Fmt.ago(at, now: Date()))", "Last reading: \(Fmt.ago(at, now: Date()))"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 系统设置 → 通知 → QuotaPet
    private func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? "dev.quotapet.app"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func thresholdBinding(_ threshold: Int) -> Binding<Bool> {
        Binding(get: { settings.thresholds.contains(threshold) },
                set: { on in
                    var set = Set(settings.thresholds)
                    if on { set.insert(threshold) } else { set.remove(threshold) }
                    settings.thresholds = set.sorted()
                })
    }
}

/// 一组形象选项，一行放不下就换行
struct StylePicker: View {
    let choices: [PetStyle]
    @Binding var selection: PetStyle

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(choices) { style in
                StyleOption(style: style, isSelected: selection == style) { selection = style }
            }
        }
    }
}

/// 形象选项：半身像缩略图 + 名字，选中的描一圈强调色
struct StyleOption: View {
    let style: PetStyle
    let isSelected: Bool
    let action: () -> Void

    /// 半身像平滑缩到 48pt
    private static let thumbnails = Dictionary(uniqueKeysWithValues: PetStyle.allCases.map {
        ($0, PetRenderer.image(PetSprites.frames(for: .normal, style: $0)[0].portrait))
    })

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(nsImage: Self.thumbnails[style] ?? NSImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                Text(style.label).font(.system(size: 11))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

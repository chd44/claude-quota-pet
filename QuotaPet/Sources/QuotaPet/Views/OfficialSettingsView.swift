import ServiceManagement
import SwiftUI
import QuotaPetCore

/// 正常模式的设置页（面板里点齿轮翻过来）：上面一张形象卡片，下面每项设置一行。
/// 说明文字都收在标题旁的 ⓘ 里（鼠标停上去才显示），只有出错、等系统批准这类要用户处理的才直接写出来。
struct OfficialSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var customPets: CustomPetStore
    /// 某款形象某个样子的图；这款没有这张图时是 nil
    var stateArt: (OfficialPetChoice, PetState) -> NSImage?
    var onShellSetup: () -> Void
    /// 加一个自定义形象（给正在看的这家）、编辑某个自定义形象
    var onAddPet: (OfficialQuotaEntry) -> Void
    var onEditPet: (OfficialPetChoice) -> Void
    /// 正在运行的版本号（Info.plist）；直接 swift run 没有 Info.plist 时为 nil，显示「开发版本」
    var appVersion: String?
    var onBack: () -> Void
    /// 形象卡片正在看哪家的形象；只是翻看，点了某个形象才真的跟过去
    @State private var family: OfficialQuotaEntry
    /// 鼠标停在哪个头像上，和正在显示预览卡片的那款（停一小会儿才出来，头像之间移动时直接换）
    @State private var hovered: OfficialPetChoice?
    @State private var previewed: OfficialPetChoice?

    init(settings: AppSettings, customPets: CustomPetStore, stateArt: @escaping (OfficialPetChoice, PetState) -> NSImage?,
         onShellSetup: @escaping () -> Void = {}, onAddPet: @escaping (OfficialQuotaEntry) -> Void = { _ in },
         onEditPet: @escaping (OfficialPetChoice) -> Void = { _ in }, appVersion: String? = AppUpdater.currentVersion,
         family: OfficialQuotaEntry? = nil, previewing: OfficialPetChoice? = nil, onBack: @escaping () -> Void) {
        self.settings = settings
        self.customPets = customPets
        self.stateArt = stateArt
        self.onShellSetup = onShellSetup
        self.onAddPet = onAddPet
        self.onEditPet = onEditPet
        self.appVersion = appVersion
        self.onBack = onBack
        _family = State(initialValue: family ?? settings.officialPetChoice.entry)
        _hovered = State(initialValue: previewing)
        _previewed = State(initialValue: previewing)  // 渲染预览图时没有鼠标，直接给出停在哪款上
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: onBack) {
                    Label(tr("返回", "Back"), systemImage: "chevron.left").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text(tr("设置", "Settings")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 44, height: 1)  // 让标题居中
            }
            .padding(.bottom, 2)

            SettingsCard { pets }
                // 盖在下面的设置上，不挤动布局；不接收鼠标，所以不会抢走头像的悬停状态来回闪
                .overlay {
                    GeometryReader { card in
                        if let previewed {
                            PetStatesCard(name: label(previewed), states: states(of: previewed), closeUp: previewed.style != nil,
                                          isCustom: previewed.customID != nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .offset(y: card.size.height + 6)
                                .transition(.opacity)
                        }
                    }
                    .allowsHitTesting(false)
                }
                .zIndex(1)
                .task(id: hovered?.rawValue) {
                    let delay = hovered == nil ? 0.12 : previewed == nil ? 0.25 : 0
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    if Task.isCancelled { return }
                    withAnimation(.easeOut(duration: 0.14)) { previewed = hovered }
                }

            SettingsCard {
                toggle(tr("自动跟随正在用的那家", "Follow the service in use"),
                       info: tr("Claude Code、Codex 或 agy 一有动静，菜单栏和面板就切到那家；几家同时在用时跟你最近主动发起操作的那家，后台回复抢不走。手动选了之后 10 分钟内不自动切换。",
                                "When Claude Code, Codex or agy is active, the menu bar and panel switch to it; with several in use, it follows the one you most recently started something in; background replies don’t take it back. A manual choice holds for 10 minutes."),
                       isOn: $settings.autoFollowActive)
                SettingRow(tr("宠物旁边显示", "Next to the pet"),
                           info: tr("只显示官方读数；没有可靠读数时只显示宠物。agy 只有「最紧张」一种数字。",
                                    "Official readings only; without a reliable reading only the pet shows. agy always shows its tightest window.")) {
                    Picker(tr("宠物旁边显示", "Next to the pet"), selection: $settings.menuBarText) {
                        ForEach(MenuBarTextMode.allCases) { Text($0.label).tag($0) }
                    }
                    .compactMenu()
                }
            }

            SettingsCard { startup }

            SettingsCard {
                SettingRow(tr("语言", "Language")) {
                    Picker(tr("语言", "Language"), selection: $settings.language) {
                        Text(tr("跟随系统", "System")).tag(Language?.none)
                        ForEach(Language.allCases) { Text($0.nativeName).tag(Language?.some($0)) }
                    }
                    .compactMenu()
                }
                toggle(tr("每天检查新版本", "Check for updates daily"),
                       info: tr("每天向 GitHub 查一次 QuotaPet 的最新版本号，不发送任何本机信息。有新版时面板里出现更新按钮，点了才下载，校验后替换并重新打开。",
                                "Once a day, asks GitHub for QuotaPet’s latest version number and sends nothing about this Mac. When there’s a new version an update button appears in the panel; it only downloads when you click it, then verifies, replaces and reopens the app."),
                       isOn: $settings.checkForUpdates)
            }

            HStack(spacing: 4) {
                Text("QuotaPet \(appVersion ?? tr("开发版本", "development build"))").monospacedDigit().textSelection(.enabled)
                Spacer(minLength: 8)
                Text(tr("只用官方读数，不读凭据和对话", "Official readings only"))
                InfoMark(tr("数据只来自官方读数：Claude Code CLI 和 agy CLI 的 /usage（由官方 CLI 自己联网），以及 Codex 日志里服务器给的读数。QuotaPet 只在检查和下载新版本时访问 GitHub，不读登录凭据和对话内容。",
                            "Data comes only from official readings: the Claude Code and agy CLIs’ /usage (the official CLIs do the network calls) and the readings Codex logs from its server. QuotaPet itself only contacts GitHub to check for and download new versions, and reads no credentials or conversation content."))
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 2)
        }
        .padding(14)
    }

    private func toggle(_ title: String, info: String? = nil, isOn: Binding<Bool>) -> some View {
        SettingRow(title, info: info) {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }

    // MARK: - 启动方式

    @ViewBuilder private var startup: some View {
        toggle(tr("随 Claude / Codex 桌面端启动", "Start with Claude / Codex desktop"),
               info: tr("轻量后台助手只等 macOS 的应用启动事件；手动退出后暂停，重新打开恢复。",
                        "A lightweight helper waits for macOS app-launch events. Quitting pauses it until you reopen QuotaPet."),
               isOn: Binding(get: { settings.desktopAutoLaunch || settings.desktopAutoLaunchNeedsApproval },
                             set: { settings.desktopAutoLaunch = $0 }))
            .disabled(!settings.allowsSystemActions)
        if let error = settings.desktopAutoLaunchError { warning(error) }
        toggle(tr("登录时启动", "Open at login"),
               isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
            .disabled(!settings.allowsSystemActions)
        if let error = settings.launchAtLoginError { warning(error) }
        if settings.desktopAutoLaunchNeedsApproval || settings.launchAtLoginNeedsApproval {
            Button(tr("前往系统设置允许登录项…", "Allow login items in System Settings…")) {
                SMAppService.openSystemSettingsLoginItems()
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
        }
        SettingRow(tr("随终端命令启动", "Start with terminal commands"),
                   info: tr("运行 claude 或 codex 时带起宠物", "Bring up the pet when you run claude or codex")) {
            Button(tr("设置…", "Set Up…"), action: onShellSetup).controlSize(.small)
        }
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 宠物形象

    /// 切换看哪家的形象 + 一排头像。点一个形象，宠物和菜单栏就跟着那一家；每家记得自己选过的形象
    @ViewBuilder private var pets: some View {
        Picker(tr("宠物形象", "Pet"), selection: $family) {
            ForEach(OfficialQuotaEntry.allCases, id: \.self) { Text($0.tabName).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        let remembered = settings.officialSelection.choice(for: family)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
            ForEach(OfficialPetChoice.builtIn(for: family) + customPets.pets.compactMap { .custom($0.id, for: family) }, id: \.rawValue) { choice in
                OfficialPetOption(label: label(choice), image: stateArt(choice, .normal), isSelected: choice == remembered,
                                  isFollowed: choice == settings.officialPetChoice) {
                    settings.selectOfficialPet(choice)
                }
                .overlay(alignment: .topTrailing) {
                    if choice.customID != nil, choice == remembered || choice == hovered { editBadge(choice) }
                }
                .onHover { inside in
                    if inside { hovered = choice } else if hovered == choice { hovered = nil }
                }
            }
            Button { onAddPet(family) } label: {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("用自己的图片当宠物", "Use your own picture as a pet"))
            .accessibilityLabel(tr("添加自定义形象", "Add a custom pet"))
        }
    }

    private func label(_ choice: OfficialPetChoice) -> String {
        choice.customID.flatMap { customPets.pet($0)?.label } ?? choice.label
    }

    /// 自定义形象右上角的小铅笔：调取景、给各状态配图、改名、删除
    private func editBadge(_ choice: OfficialPetChoice) -> some View {
        Button { onEditPet(choice) } label: {
            Image(systemName: "pencil")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(Color.accentColor))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .offset(x: 4, y: -4)
        .accessibilityLabel(tr("编辑 \(label(choice))", "Edit \(label(choice))"))
    }

    private func states(of choice: OfficialPetChoice) -> [(PetState, NSImage)] {
        PetState.allCases.compactMap { state in stateArt(choice, state).map { (state, $0) } }
    }
}

/// 悬停预览：这款形象的全部样子
struct PetStatesCard: View {
    let name: String
    let states: [(PetState, NSImage)]
    /// Claude / Codex 的半身像只有脸在变：放大到脸，缩小了也看得出表情。agy 每张姿势都不同，看整张
    var closeUp = false
    /// 自定义形象只列配了图的状态，并说明其余用哪张
    var isCustom = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.system(size: 12, weight: .semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                ForEach(states, id: \.0) { state, image in
                    VStack(spacing: 2) {
                        PetThumbnail(image: image).frame(width: 60, height: 60)
                            .scaleEffect(closeUp ? 1.6 : 1, anchor: UnitPoint(x: 0.5, y: 0.22))
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill((state.mood.map(Level.mood) ?? .pink).opacity(0.13)))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text(isCustom ? CustomPetEditor.title(state) : state.title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            if isCustom, states.count <= 8 {  // 格子排到三行时不再加说明，免得超出面板底边
                Text(tr("没配图的状态都用默认图，点铅笔可以给它们配图。", "States without a picture use the default. Click the pencil to add some."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
    }
}

/// 一张宠物图，铺满给它的正方形；没有图时是爪印
struct PetThumbnail: View {
    let image: NSImage?

    var body: some View {
        Image(nsImage: image ?? NSImage(systemSymbolName: "pawprint", accessibilityDescription: nil) ?? NSImage())
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// 形象选项：只有头像。这家记住的那款描一圈；宠物正跟着的那款填上强调色
struct OfficialPetOption: View {
    let label: String
    let image: NSImage?
    let isSelected: Bool
    let isFollowed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PetThumbnail(image: image)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isFollowed ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)  // 名字写在悬停预览里，不再另弹系统提示
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 没有小标题的设置卡片
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) { content }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

/// 一行设置：标题（可带 ⓘ 说明）在左，控件在右
struct SettingRow<Control: View>: View {
    let title: String
    var info: String?
    let control: Control

    init(_ title: String, info: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.info = info
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12)).lineLimit(1)
            if let info { InfoMark(info).foregroundStyle(.tertiary) }
            Spacer(minLength: 8)
            control
        }
        .frame(minHeight: 20)
    }
}

/// ⓘ：鼠标停上去显示说明
struct InfoMark: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 10.5))
            .contentShape(Rectangle())
            .help(text)
            .accessibilityLabel(text)
    }
}

private extension View {
    /// 右侧的小下拉菜单，宽度随内容
    func compactMenu() -> some View { labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize() }
}

import ServiceManagement
import SwiftUI
import QuotaPetCore

/// 正常模式的设置页（面板里点齿轮翻过来）：上面一张形象卡片，下面每项设置一行。
/// 说明文字都收在标题旁的 ⓘ 里（鼠标停上去或点一下才显示），只有出错、等系统批准这类要用户处理的才直接写出来。
struct OfficialSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var customPets: CustomPetStore
    /// 某款形象某个样子的图；这款没有这张图时是 nil
    var stateArt: (OfficialPetChoice, PetState) -> NSImage?
    var onShellSetup: () -> Void
    /// 弹文件选择窗口。只能在点按钮时直接调用，见 CustomPetEditor.onChooseImage
    var onChooseImage: () -> URL?
    /// 用选好的图加一个自定义形象（给正在看的这家）、编辑某个自定义形象
    var onAddPet: (OfficialQuotaEntry, URL) async -> Void
    var onEditPet: (OfficialPetChoice) -> Void
    /// 正在运行的版本号（Info.plist）；直接 swift run 没有 Info.plist 时为 nil，显示「开发版本」
    var appVersion: String?
    var onBack: () -> Void
    /// 形象卡片正在看哪家的形象；只是翻看，点了某个形象才真的跟过去
    @State private var family: OfficialQuotaEntry
    @State private var chosen: ChosenPicture<OfficialQuotaEntry>?
    /// 鼠标停在哪个头像上，和正在显示预览卡片的那款（停一小会儿才出来，头像之间移动时直接换）
    @State private var hovered: OfficialPetChoice?
    @State private var previewed: OfficialPetChoice?
    @State private var previewAvatar = SwipeCatcher.Target()
    /// 鼠标在预览卡片里
    @State private var overCard = false
    /// 鼠标还在形象那张卡片里（可能只是从一个头像移到另一个）
    @State private var overPets = false
    private static let closeFade = Animation.easeOut(duration: 0.1)
    /// 预览先放第几张（渲染预览图用）
    private let previewStart: Int

    init(settings: AppSettings, customPets: CustomPetStore, stateArt: @escaping (OfficialPetChoice, PetState) -> NSImage?,
         onShellSetup: @escaping () -> Void = {}, onChooseImage: @escaping () -> URL? = { nil },
         onAddPet: @escaping (OfficialQuotaEntry, URL) async -> Void = { _, _ in },
         onEditPet: @escaping (OfficialPetChoice) -> Void = { _ in }, appVersion: String? = AppUpdater.currentVersion,
         family: OfficialQuotaEntry? = nil, previewing: OfficialPetChoice? = nil, previewStart: Int = 0, onBack: @escaping () -> Void) {
        self.settings = settings
        self.customPets = customPets
        self.stateArt = stateArt
        self.onShellSetup = onShellSetup
        self.onChooseImage = onChooseImage
        self.onAddPet = onAddPet
        self.onEditPet = onEditPet
        self.appVersion = appVersion
        self.previewStart = previewStart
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
                .disabled(customPets.isImporting)
                .onHover { overPets = $0 }
                // 盖在下面的设置上，不挤动布局。从头像下沿到卡片之间也算在卡片里，鼠标移过去的路上不会收起
                .overlay {
                    GeometryReader { card in
                        if let previewed, isAvailable(previewed) {
                            Button(action: closePreview) {  // 想点被盖住的设置：点一下卡片就收起
                                PetPreviewCard(style: settings.petPreview, name: label(previewed), states: states(of: previewed),
                                               crossfade: previewed.style == nil, isCustom: previewed.customID != nil, start: previewStart, avatar: previewAvatar)
                                    .id(previewed.rawValue)  // 换一款就从头放
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, SettingsCardMetrics.verticalPadding + 6)
                                    .contentShape(Rectangle())
                            }
                                .buttonStyle(QuietButtonStyle())
                                .focusable(false)
                                .onHover { overCard = $0 }
                                .offset(y: card.size.height - SettingsCardMetrics.verticalPadding)
                                .transition(.opacity)
                        }
                    }
                }
                .zIndex(1)
                .task(id: chosen) {
                    guard let picture = chosen else { return }
                    await onAddPet(picture.target, picture.url)
                    chosen = nil
                }
                .task(id: hovered?.rawValue ?? (overCard ? "card" : overPets ? "pets" : "")) {
                    if hovered == nil, overCard { return }  // 鼠标在卡片里：一直留着
                    // 第一次停一下才出来；出来后在头像间移动很快就换，留一点时间让鼠标路过别的头像去卡片。
                    // 没停在头像上但还在这张卡片里，多等一会儿，免得经过头像之间的空隙时闪；真离开了就马上收
                    let delay = hovered == nil ? (overPets ? 0.3 : 0.05) : previewed == nil ? 0.25 : 0.1
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    if Task.isCancelled || hovered.map({ !isAvailable($0) }) == true { return }
                    withAnimation(hovered == nil ? Self.closeFade : .easeOut(duration: 0.14)) { previewed = hovered }
                }

            if customPets.issue != .unavailable, customPets.pets.contains(where: { customPets.isMissing($0.id) }) {
                libraryNotice(tr("带问号的形象找不到图片了。点它重新选图或删除；放回原文件后点重试。",
                                 "Pets marked “?” have lost their picture. Click one to replace or delete it, or put the file back and retry."))
            }
            if let issue = customPets.issue {
                libraryNotice(issue == .unavailable
                              ? tr("图库无法完整读取，已暂停写入。请检查文件或恢复备份后重试。",
                                   "The pet library couldn’t be read in full. Check the files or restore a backup, then retry.")
                              : tr("部分旧图片已被锁定或替换，未自动删除。请核对文件后重试。",
                                   "Some files were locked or replaced and weren’t deleted. Check them and retry."))
            }

            GeneralSettings(settings: settings, onShellSetup: onShellSetup, appVersion: appVersion)
        }
        .padding(14)
        .overlayPreferenceValue(InfoTip.Key.self) { tip in
            GeometryReader { page in
                if let tip {
                    BesideIcon(icon: page[tip.icon], visible: page.bounds(of: .scrollView)) { InfoBubble(text: tip.text) }
                        .accessibilityHidden(true)  // 读屏直接念 ⓘ 上的同一段
                }
            }
            .allowsHitTesting(false)  // 只是说明，不挡下面的开关
        }
    }

    /// 图库出了问题：说明原因，处理好文件后可以重读
    private func libraryNotice(_ text: String) -> some View {
        HStack {
            SettingsWarning(text: text)
            Spacer(minLength: 8)
            Button(tr("重试", "Retry")) {
                closePreview()
                customPets.reload()
                customPets.reconcileSelection(in: settings)
            }.controlSize(.small)
        }
    }

    // MARK: - 宠物形象

    /// 切换看哪家的形象 + 一排头像。点一个形象，宠物和菜单栏就跟着那一家；每家记得自己选过的形象
    @ViewBuilder private var pets: some View {
        // 和主面板同一种滑动胶囊：系统的分段控件直接跳过去，显得顿
        OfficialTabs(selected: family, showsReadings: false) { entry in
            hovered = nil
            overCard = false
            previewed = nil
            family = entry
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("宠物形象", "Pet"))
        // 三家的头像都先摆好，切换时只换显示哪一排：当场新建一排会让滑动一开始就顿一下
        ShownOnly(shown: OfficialQuotaEntry.allCases.firstIndex(of: family) ?? 0) {
            ForEach(OfficialQuotaEntry.allCases, id: \.self) { entry in
                petGrid(entry)
                    .opacity(entry == family ? 1 : 0)
                    .disabled(entry != family)
                    .allowsHitTesting(entry == family)
                    .accessibilityHidden(entry != family)
            }
        }
    }

    private func petGrid(_ entry: OfficialQuotaEntry) -> some View {
        let remembered = settings.officialSelection.choice(for: entry)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
            ForEach(OfficialPetChoice.builtIn(for: entry) + customPets.pets.compactMap { .custom($0.id, for: entry) }, id: \.rawValue) { choice in
                let missing = isMissing(choice)
                OfficialPetOption(label: missing ? tr("\(label(choice))，图片丢失", "\(label(choice)), picture missing") : label(choice),
                                  image: stateArt(choice, .normal), isSelected: choice == remembered,
                                  isFollowed: choice == settings.officialPetChoice, isMissing: missing) {
                    if missing { onEditPet(choice) } else { settings.selectOfficialPet(choice) }
                }
                .disabled(missing && customPets.issue == .unavailable)
                .background {
                    if choice == previewed { SwipeCatcher.Avatar(target: previewAvatar) }
                }
                .overlay(alignment: .topTrailing) {
                    if choice.customID != nil, choice == remembered || choice == hovered { editBadge(choice) }
                }
                .onHover { inside in
                    if inside, entry == family { hovered = choice } else if hovered == choice { hovered = nil }
                }
            }
            Button {
                if let url = onChooseImage() { chosen = ChosenPicture(target: entry, url: url) }
            } label: {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(customPets.issue == .unavailable)
            .help(tr("用自己的图片当宠物", "Use your own picture as a pet"))
            .accessibilityLabel(tr("添加自定义形象", "Add a custom pet"))
        }
    }

    private func isAvailable(_ choice: OfficialPetChoice) -> Bool {
        choice.entry == family && (choice.customID.map { customPets.pet($0) != nil && !customPets.isMissing($0) } ?? true)
    }

    private func isMissing(_ choice: OfficialPetChoice) -> Bool { choice.customID.map { customPets.isMissing($0) } ?? false }

    private func closePreview() {
        hovered = nil
        overCard = false
        withAnimation(Self.closeFade) { previewed = nil }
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
        .disabled(customPets.issue == .unavailable)
        .offset(x: 4, y: -4)
        .accessibilityLabel(tr("编辑 \(label(choice))", "Edit \(label(choice))"))
    }

    private func states(of choice: OfficialPetChoice) -> [(state: PetState, image: NSImage)] {
        PetState.allCases.compactMap { state in stateArt(choice, state).map { (state, $0) } }
    }
}

/// 形象卡片下面的各项设置和页脚。单独一个 View：切换看哪家的形象时，这些下拉菜单和开关不跟着重算
private struct GeneralSettings: View {
    @ObservedObject var settings: AppSettings
    var onShellSetup: () -> Void
    var appVersion: String?

    @ViewBuilder var body: some View {
        SettingsCard {
            SettingRow(tr("悬停预览", "Hover preview"),
                       info: tr("鼠标停在头像上时，自动播放她的各种状态；在头像或预览上两指左右、上下滑动（或滚动滚轮）可以手动翻，点一下预览就收起。「大图」看得最清楚；「清单」另外列出全部状态和对应的用量。",
                                "Hover over a pet to play through its states; swipe with two fingers over the pet or the preview (or use the scroll wheel) to flip through them yourself. Click the preview to close it. “Large” shows the picture biggest; “List” also lists every state with its usage range.")) {
                Picker(tr("悬停预览", "Hover preview"), selection: $settings.petPreview) {
                    ForEach(PetPreviewStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .compactMenu()
            }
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
            toggle(tr("显示 Codex 重置卡", "Show Codex resets"),
                   info: tr("每小时通过官方 Codex CLI 查一次还有几张、何时到期。只查看，不会使用。",
                            "Checks hourly through the official Codex CLI how many resets you have and when they expire. View only; it never uses one."),
                   isOn: $settings.showCodexResets)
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
        if let error = settings.desktopAutoLaunchError { SettingsWarning(text: error) }
        toggle(tr("登录时启动", "Open at login"),
               isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
            .disabled(!settings.allowsSystemActions)
        if let error = settings.launchAtLoginError { SettingsWarning(text: error) }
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
}

private struct SettingsWarning: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

/// 几份内容叠在一起，只按正在显示的那份算大小（别家自定义形象多、排得高时不留空白）
private struct ShownOnly: Layout {
    var shown: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.indices.contains(shown) ? subviews[shown].sizeThatFits(proposal) : .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil)) }
    }
}

/// 形象选项：只有头像。这家记住的那款描一圈；宠物正跟着的那款填上强调色
struct OfficialPetOption: View {
    let label: String
    let image: NSImage?
    let isSelected: Bool
    let isFollowed: Bool
    /// 自定义形象的图丢了：显示问号
    var isMissing = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PetThumbnail(image: image)
                .opacity(isMissing ? 0 : 1)
                .overlay { if isMissing { MissingPicture(size: 16) } }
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

/// 按下去没有任何变化的按钮：整张预览卡片都能点，不该跟着变暗
private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

enum SettingsCardMetrics { static let verticalPadding = 9.0 }

/// 没有小标题的设置卡片
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) { content }
            .padding(.horizontal, 10)
            .padding(.vertical, SettingsCardMetrics.verticalPadding)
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

/// ⓘ：鼠标停上去或点一下，旁边马上出来说明。不用系统的 .help 提示：它要停住不动等一会儿才出来，点了也没反应，看着像坏的
struct InfoMark: View {
    let text: String
    @State private var shown = false
    @State private var hovering = false
    init(_ text: String) { self.text = text }

    var body: some View {
        Image(systemName: "info.circle")
            .font(.system(size: 10.5))
            .padding(5)  // 图标很小，四周也算停在上面
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { shown = true }
            .anchorPreference(key: InfoTip.Key.self, value: .bounds) { shown ? InfoTip(text: text, icon: $0) : nil }
            .padding(-5)
            .task(id: hovering) {
                if hovering { try? await Task.sleep(nanoseconds: 150_000_000) }  // 只是路过时不闪出来
                if !Task.isCancelled { shown = hovering }
            }
            .accessibilityElement()
            .accessibilityLabel(text)
            .environment(\.isEnabled, true)  // 这一行的开关用不了时，说明照样能看
    }
}

/// 正在显示的 ⓘ 说明：由 InfoMark 报上来，设置页统一画在最上层，不被下面的卡片盖住
private struct InfoTip {
    let text: String
    let icon: Anchor<CGRect>

    struct Key: PreferenceKey {
        static var defaultValue: InfoTip? { nil }
        static func reduce(value: inout InfoTip?, nextValue: () -> InfoTip?) { value = value ?? nextValue() }
    }
}

private struct InfoBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .lineSpacing(2)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.22), radius: 8, y: 3))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

/// 把说明放在图标下面，放不下就放上面；左右不超出面板
private struct BesideIcon: Layout {
    var icon: CGRect
    /// 设置页比面板高、要滚动时，眼下看得见的那一段；没有滚动容器时是 nil，按整页算
    var visible: CGRect?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let page = CGRect(origin: .zero, size: bounds.size), shown = visible.map(page.intersection) ?? page
        let margin = 12.0, width = ProposedViewSize(width: min(280, bounds.width - margin * 2), height: nil)
        for view in subviews {
            let size = view.sizeThatFits(width)
            let x = max(margin, min(icon.midX - size.width / 2, bounds.width - margin - size.width))
            let y = icon.maxY + size.height + margin <= shown.maxY ? icon.maxY + 2 : max(shown.minY + margin, icon.minY - 2 - size.height)
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: width)
        }
    }
}

private extension View {
    /// 右侧的小下拉菜单，宽度随内容
    func compactMenu() -> some View { labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize() }
}

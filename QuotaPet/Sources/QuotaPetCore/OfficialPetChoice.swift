import Foundation

/// Static artwork selection, separate from the synthetic animated pet families.
/// Existing style values remain valid in the original UserDefaults key.
public struct OfficialPetChoice: RawRepresentable, Equatable, Sendable {
    public let rawValue: String

    public init?(rawValue: String) {
        guard Self.antigravityRawValues.contains(rawValue) || PetStyle(rawValue: rawValue) != nil
                || Self.customParts(rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    public static let antigravity = OfficialPetChoice(rawValue: "agy")!
    private static let antigravityRawValues = ["agy", "agy-aurora", "agy-stargazer"]
    public static let antigravityChoices = antigravityRawValues.map { OfficialPetChoice(rawValue: $0)! }
    /// agy 自带的三款（用 agy 的状态图）。用户给 agy 选的自定义形象不算，看是哪家用 entry
    public var isAntigravity: Bool { Self.antigravityRawValues.contains(rawValue) }

    // 用户自己加的形象：custom-<哪家>-<编号>。同一个形象三家都能用，选的时候记下是给哪家选的
    private static let customPrefixes: [(OfficialQuotaEntry, String)] =
        [(.claude, "custom-claude-"), (.codex, "custom-codex-"), (.antigravity, "custom-agy-")]
    public static func custom(_ id: String, for entry: OfficialQuotaEntry) -> OfficialPetChoice? {
        OfficialPetChoice(rawValue: customPrefixes.first { $0.0 == entry }!.1 + id)
    }
    /// 编号只许是小写字母和数字：它也是图片的文件名
    public static func isCustomID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 32 && id.allSatisfy { $0.isASCII && ($0.isNumber || $0.isLowercase) }
    }
    private static func customParts(_ raw: String) -> (entry: OfficialQuotaEntry, id: String)? {
        for (entry, prefix) in customPrefixes where raw.hasPrefix(prefix) {
            let id = String(raw.dropFirst(prefix.count))
            return isCustomID(id) ? (entry, id) : nil
        }
        return nil
    }
    /// 自定义形象的编号；自带的形象是 nil
    public var customID: String? { Self.customParts(rawValue)?.id }
    /// The service whose panel page and menu-bar pet this choice belongs to.
    public var entry: OfficialQuotaEntry {
        if let custom = Self.customParts(rawValue) { return custom.entry }
        guard let style else { return .antigravity }
        return PetStyle.claudeChoices.contains(style) ? .claude : .codex
    }
    public var style: PetStyle? { PetStyle(rawValue: rawValue) }
    /// 这家自带的几款，设置页按这个顺序排
    public static func builtIn(for entry: OfficialQuotaEntry) -> [OfficialPetChoice] {
        switch entry {
        case .claude: return PetStyle.claudeChoices.map { OfficialPetChoice(rawValue: $0.rawValue)! }
        case .codex: return PetStyle.codexChoices.map { OfficialPetChoice(rawValue: $0.rawValue)! }
        case .antigravity: return antigravityChoices
        }
    }
    public var label: String {
        if let style { return style.label }
        if customID != nil { return tr("自定义", "Custom") }
        switch rawValue {
        case "agy-aurora": return tr("反重力飞行员", "Zero-G Pilot")
        case "agy-stargazer": return tr("绣球花匠", "Hydrangea Gardener")
        default: return tr("棱镜礼装", "Prism Regalia")
        }
    }
    private var antigravityFilePrefix: String {
        // Keep 0.4.1 preference IDs stable so both the current selection and
        // the separately remembered agy slot adopt their redesigned artwork.
        switch rawValue {
        case "agy-aurora": return "agy/pilot-"
        case "agy-stargazer": return "agy/gardener-"
        default: return "agy/"
        }
    }
    /// 自定义形象的图不在 Resources/Pets 里；这里给的是图丢了时顶上的：这家的第一款
    public var menuFile: String {
        if customID != nil { return Self.builtIn(for: entry)[0].menuFile }
        return builtInMenuFile
    }
    private var builtInMenuFile: String {
        style.map { PetSprites.frames(for: .normal, style: $0)[0].icon.file } ?? "\(antigravityFilePrefix)menu.png"
    }
    /// Unknown and neutral readings deliberately keep the original artwork.
    public func menuFile(mood: PetMood) -> String { moodFile(base: menuFile, mood: mood) }
    public func panelFile(mood: PetMood) -> String { moodFile(base: panelFile, mood: mood) }
    private func moodFile(base: String, mood: PetMood) -> String {
        guard isAntigravity, mood != .normal else { return base }
        return String(base.dropLast(4)) + "-\(mood.rawValue).png"
    }

    /// agy 每款都有的五张基础图之外，可以补充的状态图（GPT 补图后放进 Resources/Pets/agy 即生效，缺图时退回基础图）
    public static let optionalAntigravityStates: [String] = ["revived", "resting", "nervous", "confused", "loading", "poke", "pout"]

    /// agy 被戳时的反应图：-poke（被戳一下）/ -pout（连戳闹别扭）。Claude / Codex 用动画表里的反应帧，不走这里
    public func pokeFile(annoyed: Bool, panel: Bool) -> String? {
        reactionFile(state: annoyed ? "pout" : "poke", panel: panel)
    }

    /// agy 反应里某一帧的图：这款的「-状态」图（poke、pout，或 loading、tired 这类心情图）
    public func reactionFile(state: String, panel: Bool) -> String? {
        guard isAntigravity else { return nil }
        let base = panel ? panelFile : menuFile
        return String(base.dropLast(4)) + "-\(state).png"
    }

    /// agy 被戳时的一帧：显示哪张状态图、停多久
    public struct Reaction: Equatable, Sendable {
        public let state: String
        public let duration: TimeInterval
        init(_ state: String, _ duration: TimeInterval) { self.state = state; self.duration = duration }
    }

    /// agy 被戳的反应，节奏和 Claude / Codex 的动画表一样（PetSprites.reaction）：看心情换一下表情，一秒多就回到原来的图，
    /// 台词照样留到 pokeLineDuration。只用这款已有的状态图拼，不另画
    public static func agyReaction(for mood: PetMood, annoyed: Bool) -> [Reaction] {
        if annoyed, mood.pouts { return [Reaction("pout", 1.6)] }
        switch mood {
        case .energetic, .normal, .revived: return [Reaction("poke", 1.4)]  // 被戳到脸颊，「呀！」
        case .resting: return [Reaction("loading", 0.9)]                    // 迷迷糊糊揉一下眼睛
        case .nervous: return [Reaction("confused", 0.9)]                   // 吓一跳：「诶？」
        case .tired: return [Reaction("sleeping", 0.9)]                     // 闭眼缓一缓
        case .exhausted: return [Reaction("tired", 0.9)]                    // 抬眼看你一下
        case .sleeping: return [Reaction("loading", 1.4)]                   // 被叫醒揉揉眼，接着睡
        case .confused, .loading: return []
        }
    }

    /// 登记过的坏图，按文件内容指纹认：这些图当作缺图（退回基础图；被戳的反应图缺了就只弹一下、说台词）。
    /// 用 scripts/import-agy-art.sh 重画后指纹变了就自动启用。
    /// - 0.4.3 带来的：「元气满满」是切错的 2×2 拼图碎片，「快撑不住」是整张拼图或标错的表情（已重画）
    /// - 2026-11-24 第一版被戳图：画面边缘伸进来一只别人的手指，用户不要（已重画成她自己捂脸）
    public static let brokenArtDigests: Set<String> = [
        "2891f250156205e20d85bfb9abaee9406d1dcf0cabfe2ef8c6ebd415e2a043e0",  // panel-energetic
        "1fad7934666ed784fc5404828b0cf3b071e07c20843d38a1d1c8de2596063884",  // menu-energetic
        "89025cae722ff0409a0247ef5a4e4441b3bbfab044790a247c09dcaf509cea16",  // panel-exhausted
        "c9b1095547ddfc99c4c3384d3ee3d5d55ac3eb1fc987d4daa73a607b6aeec450",  // menu-exhausted
        "29aeedb4ad4bce3dedd644f8cf3d40da27c4813dfa9a6a92237c679509e9153e",  // pilot-panel-energetic
        "74de5018fc9fdcf38a3bd3be86d2c9e7a0876a169763fd4f70e1dfaa3967a6ff",  // pilot-menu-energetic
        "7bbc7e8da9217600a0f2a60a3741a8dc4001bb3373e676fa2e1ffc734ffd928f",  // pilot-panel-exhausted
        "14e8193e8e81b5e2507d80ca91f66744867d803f76c069de3801a0294062430a",  // pilot-menu-exhausted
        "91e35aa6465a3895721f7589bfdd260bc336e4f2978ccafb1f77f6dd6a8b56ab",  // gardener-panel-energetic
        "b48a3ca98de0c35a2553cd94669cff0598ca9c19305035bd1fcd8b1029e0d666",  // gardener-menu-energetic
        "f5b3ad4c2c11685496f92422117c9a1ff2f03a114fec2a1bddaa0c2d75105f2b",  // gardener-panel-exhausted
        "003e2bd2878193dd094f2dc16b1bf2fc7e84976a28736ba9bed47c40648f9a80",  // gardener-menu-exhausted
        "2daf1ab58e7ddbefb927fa064e7415224e5fed23ef16f8096115e08e7dfb2b7b",  // panel-poke（带手指）
        "728ef421ff796893938a95c8d9024bdddb89f4b4f7cb6b3a2cb922a7f9df1250",  // menu-poke
        "448b310052a68f388c5594a9bf2e09da869603e966f7376fac03e4c361e8da9d",  // pilot-panel-poke
        "6456a96c4457d351f828b4ce58867b6e03bb7adf03fef12684b0585843d98e18",  // pilot-menu-poke
        "f980a720c0f11b6e0cc6b20cbfd5237c4c452c62a5d06073536326964685bd21",  // gardener-panel-poke
        "67d6fb9d8a0b84e951294419a1cce6eceb969a65ee260422d6ecb5fd4212b902",  // gardener-menu-poke
    ]

    /// 文件不存在时退回这款的基础图（没补的状态图不会变成空白）
    public static func resolved(_ file: String, exists: (String) -> Bool) -> String {
        if exists(file) { return file }
        guard file.hasPrefix("agy/"), let dash = file.range(of: "-[a-z]+\\.png$", options: .regularExpression) else { return file }
        let base = String(file[..<dash.lowerBound]) + ".png"
        return exists(base) ? base : file
    }
    /// 按这家自己的读数算出的心情取图：Claude / Codex 用动画表里这个心情的第一帧，agy 用它的额度状态图
    public func file(mood: PetMood, panel: Bool) -> String {
        if customID != nil { return Self.builtIn(for: entry)[0].file(mood: mood, panel: panel) }
        if let style {
            let frame = PetSprites.frames(for: mood, style: style)[0]
            return (panel ? frame.portrait : frame.icon).file
        }
        return panel ? panelFile(mood: mood) : menuFile(mood: mood)
    }
    public var panelFile: String {
        if customID != nil { return Self.builtIn(for: entry)[0].panelFile }
        return style.map { PetSprites.frames(for: .normal, style: $0)[0].portrait.file } ?? "\(antigravityFilePrefix)panel.png"
    }
}

/// Remembers each provider's pet across visits to the others and application relaunches.
public struct OfficialPetSelection: Sendable {
    public private(set) var choice: OfficialPetChoice
    private var remembered: [OfficialQuotaEntry: OfficialPetChoice] = [:]

    /// 给的形象不属于那一家（比如设置被改坏了）就用那家的第一款
    public init(choice: OfficialPetChoice, claude: OfficialPetChoice? = nil, codex: OfficialPetChoice? = nil,
                antigravity: OfficialPetChoice? = nil) {
        self.choice = choice
        for (entry, pet) in [(OfficialQuotaEntry.claude, claude), (.codex, codex), (.antigravity, antigravity)] {
            if let pet, pet.entry == entry { remembered[entry] = pet }
        }
        select(choice)
    }

    /// 这家记住的形象
    public func choice(for entry: OfficialQuotaEntry) -> OfficialPetChoice {
        remembered[entry] ?? OfficialPetChoice.builtIn(for: entry)[0]
    }

    public mutating func select(_ choice: OfficialPetChoice) {
        remembered[choice.entry] = choice
        self.choice = choice
    }

    public mutating func select(entry: OfficialQuotaEntry) { select(choice(for: entry)) }

    /// 删掉了一个自定义形象：用着它的几家都换回自己的第一款，现在跟着哪家不变
    public mutating func forget(customID: String) {
        remembered = remembered.filter { $0.value.customID != customID }
        if choice.customID == customID { select(entry: choice.entry) }
    }
}

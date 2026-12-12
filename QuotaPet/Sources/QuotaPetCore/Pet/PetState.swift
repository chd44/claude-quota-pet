import Foundation

/// 形象的一种样子：十种心情，加上被戳到、闹别扭。设置页的悬停预览按这个顺序排
public enum PetState: String, CaseIterable, Sendable {
    case energetic, normal, tired, exhausted, sleeping, revived, resting, nervous, confused, loading, poke, pout

    /// 对应的心情；被戳到、闹别扭不是心情，是 nil
    public var mood: PetMood? { PetMood(rawValue: rawValue) }

    public var title: String {
        switch self {
        case .poke: return tr("被戳到", "Poked")
        case .pout: return tr("闹别扭", "Pouting")
        default: return mood?.title ?? rawValue
        }
    }
}

extension OfficialPetChoice {
    /// 这个样子自己的图（Resources/Pets 下的相对路径）。这里不管缺图：要不要退回基础图由调用的地方决定
    public func file(state: PetState, panel: Bool) -> String {
        if let mood = state.mood { return file(mood: mood, panel: panel) }
        if let style, let frame = PetSprites.reaction(for: .normal, style: style, annoyed: state == .pout).first {
            return (panel ? frame.portrait : frame.icon).file
        }
        return reactionFile(state: state.rawValue, panel: panel) ?? file(mood: .normal, panel: panel)
    }
}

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

    /// 这个样子时她说的话
    public var line: String {
        if let mood { return mood.line }
        return PetTalk.poked(mood: .normal, count: 1, streak: self == .pout ? PetTalk.annoyedAfter : 1)?.line ?? ""
    }

    /// 五个档位对应用了多少（PetMood.from）；其余的从趋势或操作来，是 nil
    public var range: String? {
        switch self {
        case .energetic: return "<50%"
        case .normal: return "50–75%"
        case .tired: return "75–90%"
        case .exhausted: return "90–100%"
        case .sleeping: return tr("用完", "Used up")
        default: return nil
        }
    }
}

/// 设置页里悬停预览的排法，用户自己选
public enum PetPreviewStyle: String, CaseIterable, Sendable {
    /// 一张大图加她说的话
    case stage
    /// 大图加全部状态的清单
    case list

    public var label: String {
        switch self {
        case .stage: return tr("大图", "Large")
        case .list: return tr("清单", "List")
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

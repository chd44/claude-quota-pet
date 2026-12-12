import Foundation

/// 把触控板两指滑动、鼠标滚轮换算成「翻几张」：往左 / 往上滑是下一张（+1），往右 / 往下滑是上一张（-1）
public struct SwipeStepper: Sendable {
    /// 触控板滑多远翻一张（pt）
    public static let distance = 32.0

    private var travelled = 0.0
    /// 这次滑动认定的方向，手指离开前不变：斜着滑时不会横竖来回跳
    private var horizontal: Bool?

    public init() {}

    /// began：手指刚放上开始滑。momentum：手指离开后的惯性，不算，免得一下翻过好几张。
    /// precise：触控板这类连续滚动；普通滚轮滚一格就翻一张
    public mutating func feed(dx: Double, dy: Double, precise: Bool, began: Bool = false, momentum: Bool = false) -> Int {
        guard !momentum else { return 0 }
        guard precise else {
            let delta = abs(dx) > abs(dy) ? dx : dy
            return delta == 0 ? 0 : delta < 0 ? 1 : -1
        }
        if began { travelled = 0; horizontal = nil }
        guard dx != 0 || dy != 0 else { return 0 }
        let sideways = horizontal ?? (abs(dx) > abs(dy))
        horizontal = sideways
        travelled += sideways ? dx : dy
        let steps = (travelled / Self.distance).rounded(.towardZero)
        travelled -= steps * Self.distance
        return -Int(steps)
    }
}

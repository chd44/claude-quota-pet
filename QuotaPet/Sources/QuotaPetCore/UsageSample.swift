import Foundation

/// 某个窗口（5 小时 / 每周）的一条官方读数。
/// 原来定义在估算代码 Claude/WindowInference.swift 里；正式的 Claude、Codex 读数也用它，所以放在这里。
public struct UsageSample: Equatable, Sendable {
    public var time: Date
    public var value: Double

    public init(time: Date, value: Double) {
        self.time = time
        self.value = value
    }
}

import Foundation

/// Claude 官方读数的几个时间常量和提示文字。
/// 原来定义在估算代码（ClaudeProvider、WindowInference）里；面板顶部的过期判断（PanelHeadline）和演示界面也在用，
/// 搬到这里后它们不再引用估算代码。数值和文字保持原样。
public enum ClaudeTiming {
    /// 桌面端大约每 15 分钟记一次
    public static let sampleSpacing: TimeInterval = 15 * 60
    /// 官方读数多久没来算停了：桌面端每 15 分钟记一次，连着错过两次
    public static let staleAfter: TimeInterval = 3 * sampleSpacing

    public static var missingHistoryNote: String {
        tr("没找到 Claude 桌面端的额度记录。装好并登录 Claude 桌面端后，它每 15 分钟会记一次官方额度。",
           "No usage history from the Claude desktop app yet. Once it's installed and signed in, it records your official usage every 15 minutes.")
    }
}

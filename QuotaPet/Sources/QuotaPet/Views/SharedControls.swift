import SwiftUI
import QuotaPetCore

// 正式面板（OfficialOverviewView / OfficialSettingsView）和演示界面共用的小部件。
// 原来散在旧界面文件 OverviewView / PopoverRoot / SettingsView 里，搬出来后正式界面不再引用旧界面文件。

/// 使用率对应的颜色
enum Level {
    /// 「还很充裕」的绿：浅色背景上系统亮绿太刺眼、看不清，换成沉稳一点、对比度更高的绿；深色下仍用系统绿
    static let calmGreen = Color(nsColor: NSColor(name: "QuotaPetCalmGreen") { appearance in
        appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight]).map { [.darkAqua, .vibrantDark].contains($0) } == true
            ? .systemGreen
            : NSColor(srgbRed: 0.20, green: 0.64, blue: 0.36, alpha: 1)
    })

    /// 标签文字用的同色系颜色：浅色下压暗一档、深色下提亮一档，配淡色底也看得清
    static func readable(_ color: Color) -> Color {
        let base = NSColor(color)
        return Color(nsColor: NSColor(name: nil) { appearance in
            var resolved = base
            appearance.performAsCurrentDrawingAppearance { resolved = base.usingColorSpace(.sRGB) ?? base }
            let dark = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight]).map { [.darkAqua, .vibrantDark].contains($0) } == true
            return dark ? (resolved.blended(withFraction: 0.25, of: .white) ?? resolved)
                        : (resolved.blended(withFraction: 0.38, of: .black) ?? resolved)
        })
    }

    static func bar(_ percent: Double) -> Color {
        switch percent {
        case ..<50: return calmGreen
        case ..<75: return Color(nsColor: .systemYellow)
        case ..<90: return Color(nsColor: .systemOrange)
        default: return Color(nsColor: .systemRed)
        }
    }

    static func text(_ percent: Double) -> Color {
        switch percent {
        case ..<75: return .primary
        case ..<90: return Color(nsColor: .systemOrange)
        default: return Color(nsColor: .systemRed)
        }
    }

    static func mood(_ mood: PetMood) -> Color {
        switch mood {
        case .energetic, .revived: return calmGreen
        case .normal: return Color(nsColor: .systemTeal)
        case .tired, .nervous: return Color(nsColor: .systemOrange)
        case .exhausted: return Color(nsColor: .systemRed)
        case .sleeping: return Color(nsColor: .systemIndigo)
        case .resting: return Color(nsColor: .systemBlue)
        case .confused, .loading: return Color(nsColor: .systemGray)
        }
    }
}

/// 进度条：实色是官方读数，浅色是之后的本机估算；pace 是平均节奏的刻度（长窗口才有）
struct UsageBar: View {
    var percent: Double
    var official: Double?
    var tint: Color
    var pace: Double?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let estimated = percent / 100
            let confirmed = min(official ?? 0, percent) / 100  // 没有官方读数时整条都是估算
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                if estimated > 0 {
                    Capsule().fill(tint.opacity(0.4)).frame(width: max(estimated * width, 7))
                }
                if confirmed > 0 {
                    Capsule().fill(tint).frame(width: max(confirmed * width, 7))
                }
            }
            // 用 overlay 画刻度：比进度条高一点，但不撑高进度条
            .overlay(alignment: .leading) {
                if let pace {
                    PaceTick().offset(x: min(max(pace / 100 * width - 1, 0), width - 2))
                }
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}

/// 平均节奏的刻度：按平均节奏现在应该用到哪
struct PaceTick: View {
    var body: some View {
        Capsule().fill(Color.primary.opacity(0.55)).frame(width: 2, height: 10)
    }
}

/// 每周额度等长窗口：比平均节奏多用了还是少用了，之后每天能用多少。
/// 前面的小竖线和进度条上的刻度一样，一看就知道刻度是什么意思；多用 10 个点以上标橙
struct PaceLine: View {
    var pace: UsageWindow.Pace

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            PaceTick()
        }
        .font(.system(size: 11))
        .foregroundStyle(pace.ahead >= 10 ? Color(nsColor: .systemOrange) : .secondary)
    }

    private var text: String {
        let points = Int(abs(pace.ahead).rounded())
        let relation = pace.ahead >= 3
            ? tr("比平均节奏多用 \(points) 个点", "\(plural(points, "point")) over an even pace")
            : pace.ahead <= -3
            ? tr("比平均节奏少用 \(points) 个点", "\(plural(points, "point")) under an even pace")
            : tr("和平均节奏差不多", "On an even pace")
        guard let perDay = pace.perDay else { return relation }
        return relation + (perDay < 1
            ? tr(" · 之后每天可用不到 1%", " · under 1%/day until reset")
            : tr(" · 之后每天可用约 \(Int(perDay.rounded()))%", " · ~\(Int(perDay.rounded()))%/day until reset"))
    }
}

struct NotesView: View {
    var notes: [String]

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(notes, id: \.self) { note in
                    Label {
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct IconButton: View {
    var systemName: String
    var help: String
    /// 旋转角度（刷新按钮点一下转一圈）
    var rotation: Double = 0
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .rotationEffect(.degrees(rotation))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hovering ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering = $0 }
    }
}

/// 戳宠物时按下去缩一下、松开弹回来
struct PokeStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.5), value: configuration.isPressed)
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
        }
    }
}

struct SwitchRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    init(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        _isOn = isOn
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}

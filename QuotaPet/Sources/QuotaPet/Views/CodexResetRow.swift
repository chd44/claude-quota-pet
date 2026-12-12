import SwiftUI
import QuotaPetCore

/// Codex 额度卡下面的一行：还有几张重置卡、最早哪天到期，点开逐张列出。
/// 只查看：要用去官方页。没有卡、不适用或还没查完时什么都不画，也不占间距
struct CodexResetRow: View {
    var state: CodexResetState
    var now: Date
    @Binding var expanded: Bool
    var onOpenOfficial: () -> Void

    var body: some View {
        switch state.display(now: now) {
        case .hidden:
            EmptyView()
        case .unknown:
            card {
                line(title: tr("重置卡", "Resets"), detail: tr("暂时没读到", "Couldn’t read right now"),
                     titleColor: .secondary, detailColor: .secondary)
                    .accessibilityElement(children: .combine)
            }
            .help(source)
        case .cards(let credits):
            let summary = CodexResetSummary(credits, now: now)
            let open = expanded && !summary.rows.isEmpty
            card {
                Button { summary.rows.isEmpty ? onOpenOfficial() : expanded.toggle() } label: {
                    line(title: summary.title, detail: summary.detail, titleColor: .primary,
                         detailColor: summary.urgent ? Color(nsColor: .systemOrange) : .secondary,
                         chevron: summary.rows.isEmpty ? nil : open ? "chevron.up" : "chevron.down")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("\(source) · 读于\(Fmt.ago(credits.checkedAt, now: now))", "\(source) · read \(Fmt.ago(credits.checkedAt, now: now))"))
                .accessibilityLabel(summary.title)
                .accessibilityValue(summary.rows.isEmpty ? summary.detail
                                    : "\(summary.detail)\(tr("，", ", "))\(open ? tr("已展开", "expanded") : tr("已收起", "collapsed"))")
                if open { details(summary) }
            }
        }
    }

    private var source: String {
        tr("来源：官方 Codex CLI，每小时查一次，只查看不使用", "Source: the official Codex CLI, checked hourly, view only")
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func line(title: String, detail: String, titleColor: Color, detailColor: Color, chevron: String? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "ticket")
                .font(.system(size: 11))
                .foregroundStyle(detailColor)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(titleColor)
            Spacer(minLength: 6)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(detailColor)
            if let chevron {
                Image(systemName: chevron)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .lineLimit(1)
    }

    private func details(_ summary: CodexResetSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            ForEach(Array(summary.rows.enumerated()), id: \.offset) { Text($0.element) }
            if let more = summary.more { Text(more) }
            Button(tr("去官方页使用", "Use on the official page"), action: onOpenOfficial)
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
    }
}

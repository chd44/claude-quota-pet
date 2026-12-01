import AppKit
import SwiftUI
import QuotaPetCore

/// Local, synthetic previews of the two approved effect surfaces. No account or controller is created.
@MainActor
enum ActivityEffectPreviews {
    static func render(to directory: URL) {
        _ = NSApplication.shared
        L10n.language = .zhHans
        OfficialTabs.rendersOffscreen = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var motion = ActivityEffectMotion()
        for index in 0..<108 {
            let t = Double(index) / 15
            if index == 9 { motion.setActive(true, at: t) }
            if index == 96 { motion.setActive(false, at: t) }
            let sample = motion.frame(at: t)
            for dark in [false, true] {
                let view = canvas(sample, active: index >= 9 && index < 96, dark: dark)
                let data = PreviewRenderer.renderInWindow(view, dark: dark)
                PreviewRenderer.write(data, to: directory.appendingPathComponent(String(format: "%@-%03d.png", dark ? "dark" : "light", index)))
            }
        }
        motion.setActive(true, at: 0)
        for dark in [false, true] {
            PreviewRenderer.write(PreviewRenderer.renderInWindow(canvas(motion.frame(at: 1, reducedMotion: true), active: true, dark: dark), dark: dark),
                                  to: directory.appendingPathComponent(dark ? "reduced-dark.png" : "reduced-light.png"))
        }
    }

    private static func canvas(_ frame: ActivityEffectFrame, active: Bool, dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("活跃光效 · 合成读数预览").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            OfficialTabs(selected: .antigravity, percents: [.claude: 5, .codex: 11, .antigravity: 2],
                         active: active ? Set(OfficialQuotaEntry.allCases) : [], fixedEffectFrame: frame, onSelect: { _ in })
            Text("菜单栏 · 原尺寸与固定数字").font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 24) {
                ForEach(OfficialQuotaEntry.allCases, id: \.self) { entry in
                    Image(nsImage: menu(entry))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
            Text("沿用最近 10 分钟活跃判断；熄灭不代表任务成功。")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(nsColor: dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.94, alpha: 1)))
    }

    private static func menu(_ entry: OfficialQuotaEntry) -> NSImage {
        let name = entry == .antigravity ? "agy" : entry == .codex ? "dragon" : "classic"
        let choice = OfficialPetChoice(rawValue: name) ?? OfficialPetChoice(rawValue: "agy")!
        let file = choice.file(mood: .energetic, panel: false)
        let resource = PaintedArt.root?.appendingPathComponent(file)
        let pet = resource.flatMap { NSImage(contentsOf: $0) } ?? NSImage(size: NSSize(width: 22, height: 22))
        return MenuBarLayout.image(pet: pet, text: entry == .antigravity ? "2%" : entry == .codex ? "11%" : "5%",
                                   color: nil, width: MenuBarLayout.width(mode: .session))
    }
}

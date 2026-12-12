import SwiftUI
import QuotaPetCore

/// 设置页里鼠标停在头像上时的预览：一次一张大图，自动换样子，也可以两指滑动或滚轮手动翻。两种排法由用户在设置里选（PetPreviewStyle）。
/// 鼠标可以移进来，在里面停着就一直留着（见 OfficialSettingsView）
struct PetPreviewCard: View {
    let style: PetPreviewStyle
    let name: String
    let states: [(state: PetState, image: NSImage)]
    /// Claude / Codex 的图只换脸，直接切；agy 和自定义的姿势差得多，淡入淡出
    var crossfade = false
    /// 自定义形象：图可能是不透明的照片，切圆角、四周留边；没配图的状态说明用哪张
    var isCustom = false
    /// 先放第几张（渲染预览图用）
    var start = 0
    var avatar: SwipeCatcher.Target?

    @State private var step = 0
    /// 手动翻了几次：翻过后先停一会儿再接着自动播
    @State private var swipes = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 每张停多久
    static let interval: TimeInterval = 1.3
    /// 手动翻过后停多久再接着自动播
    static let pauseAfterSwipe: TimeInterval = 4

    private var index: Int {
        guard !states.isEmpty else { return 0 }
        let item = (start + step) % states.count
        return item < 0 ? item + states.count : item  // 往回翻过第一张就到最后一张
    }
    private var state: PetState { states.isEmpty ? .normal : states[index].state }
    private var tint: Color { (state.mood.map(Level.mood) ?? .pink).opacity(0.2) }

    var body: some View {
        Group {
            switch style {
            case .stage: stage
            case .list: list
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: index)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4))
        .background {
            if states.count > 1 {
                SwipeCatcher(avatar: avatar) { steps in
                    step += steps
                    swipes += 1
                }
            }
        }
        .task(id: swipes) {  // 卡片收起就停
            if swipes > 0 { try? await Task.sleep(nanoseconds: UInt64((Self.pauseAfterSwipe - Self.interval) * 1_000_000_000)) }
            if Task.isCancelled { return }
            while states.count > 1 {
                try? await Task.sleep(nanoseconds: UInt64(Self.interval * 1_000_000_000))
                if Task.isCancelled { return }
                step += 1
            }
        }
    }

    // MARK: - 大图

    private var stage: some View {
        HStack(alignment: .bottom, spacing: 8) {
            picture(size: 186, customSize: 160)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Text(title(state)).font(.system(size: 16, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text(hint ?? state.line).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if states.count > 1 { dots }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .padding(.trailing, 12)
        }
        .frame(height: 208)
        .background(tint)
    }

    private var dots: some View {
        HStack(spacing: 3) {
            ForEach(states.indices, id: \.self) { item in
                Capsule().fill(Color.primary.opacity(item == index ? 0.5 : 0.14)).frame(width: item == index ? 10 : 4, height: 4)
            }
        }
    }

    // MARK: - 大图 + 清单

    private var list: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 12, weight: .semibold)).lineLimit(1).padding([.top, .leading], 12)
                Spacer(minLength: 0)
                picture(size: 156, customSize: 126)
            }
            .frame(width: 150)
            .clipped()
            .background(tint)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(states.indices, id: \.self) { item in row(item) }
                if let hint {
                    Text(hint).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding([.top, .horizontal], 8)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 7)
        }
        // 自定义形象刚好少一张图时，英文提示可能占三行。
        .frame(minHeight: 234)
    }

    private func row(_ item: Int) -> some View {
        let shown = item == index
        return HStack(spacing: 4) {
            Text(title(states[item].state)).fontWeight(shown ? .semibold : .regular)
                .foregroundStyle(shown ? .primary : .secondary)
            Spacer(minLength: 4)
            // 自定义形象的默认图不只用在一个档位，不写用量范围
            if let range = states[item].state.range, !(isCustom && states[item].state == .normal) {
                Text(range).font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(shown ? tint : .clear))
    }

    // MARK: - 共用

    @ViewBuilder private func picture(size: Double, customSize: Double) -> some View {
        let side = isCustom ? customSize : size
        ZStack {
            PetThumbnail(image: states.isEmpty ? nil : states[index].image)
                .id(crossfade ? index : 0)
                .transition(.opacity)
                // 只换脸的直接切：跟着外层动画走的话，系统会逐帧混合两张图，连着翻时明显掉帧
                .transaction { if !crossfade { $0.animation = nil } }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: isCustom ? 16 : 0, style: .continuous))
        .padding(isCustom ? 12 : 0)
    }

    private func title(_ state: PetState) -> String { isCustom ? CustomPetEditor.title(state) : state.title }

    /// 自定义形象还有状态没配图时，正放到默认图就说一声
    private var hint: String? {
        guard isCustom, states.count < PetState.allCases.count, style == .list || state == .normal else { return nil }
        return tr("没配图的状态都用默认图，点铅笔可以配。", "States without a picture use the default. Click the pencil to add some.")
    }
}

/// 自定义形象的图丢了时的占位：一个问号
struct MissingPicture: View {
    let size: Double

    var body: some View {
        Image(systemName: "questionmark").font(.system(size: size, weight: .semibold)).foregroundStyle(.orange).accessibilityHidden(true)
    }
}

/// 一张宠物图，铺满给它的正方形；没有图时是爪印
struct PetThumbnail: View {
    let image: NSImage?

    var body: some View {
        Image(nsImage: image ?? NSImage(systemSymbolName: "pawprint", accessibilityDescription: nil) ?? NSImage())
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .accessibilityHidden(true)
    }
}

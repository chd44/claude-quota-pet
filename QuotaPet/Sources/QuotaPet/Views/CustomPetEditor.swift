import SwiftUI
import QuotaPetCore

/// 已经选好、等着在后台处理的一张图，和它要配给谁
struct ChosenPicture<Target: Equatable>: Equatable {
    let target: Target
    let url: URL
}

/// 自定义形象的编辑页：拖动、缩放取景，改名，给不同状态配图，删除
struct CustomPetEditor: View {
    @ObservedObject var store: CustomPetStore
    let id: String
    /// 弹文件选择窗口。只能在点按钮时直接调用：放进 .task 里，系统会拒绝在界面更新途中弹模态窗口
    var onChooseImage: () -> URL? = { nil }
    /// 把选好的图配给这个状态，存上了返回 true
    var onPick: (PetState, URL) async -> Bool = { _, _ in false }
    var onDelete: () -> Void = {}
    /// 改动没存上时提示
    var onError: (Error) -> Void = { _ in }
    var onBack: () -> Void

    @State private var state: PetState = .normal
    @State private var name = ""
    /// 正在调的原图和取景；松手时才存
    @State private var source: CGImage?
    @State private var crop = PetCrop(x: 0.5, y: 0.5, zoom: 1)
    @State private var dragStart: PetCrop?
    @State private var confirmingDelete = false
    @State private var chosen: ChosenPicture<PetState>?

    private static let stage = 132.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: onBack) {
                    Label(tr("返回", "Back"), systemImage: "chevron.left").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text(tr("自定义形象", "Custom Pet")).font(.system(size: 14, weight: .semibold))
                Spacer()
                // 点两下才删：第一下变成「确定删除」
                Button {
                    if confirmingDelete { onDelete() } else { confirmingDelete = true }
                } label: {
                    Text(confirmingDelete ? tr("确定删除", "Confirm") : tr("删除", "Delete")).font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(confirmingDelete ? Color.red : .secondary)
                .disabled(store.isImporting || store.issue == .unavailable)
            }
            .padding(.bottom, 2)

            if store.issue == .unavailable {
                Text(tr("图库暂时无法写入，请返回设置页重试。", "The library is unavailable. Go back to Settings to retry."))
                    .font(.system(size: 11)).foregroundStyle(.orange)
            } else if isMissing {
                Text(tr("默认图找不到了，暂时用内置形象代替。重新选一张就能恢复，名字和其他状态的图不变。",
                        "The default picture is missing, so a built-in pet is shown for now. Choose a new one to restore this pet. Its name and other pictures stay."))
                    .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard {
                HStack(alignment: .top, spacing: 12) {
                    stage
                    controls
                }
            }
            .disabled(store.isImporting || store.issue == .unavailable)

            SettingsCard {
                Text(tr("不同状态的图（没配的都用「默认」）", "Pictures per state (others use “Default”)"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                    ForEach([.normal] + PetState.allCases.filter { $0 != .normal }, id: \.self) { cell($0) }
                }
            }
            .disabled(store.isImporting || store.issue == .unavailable)

            Text(tr("图片只存在这台 Mac 上，不上传。", "Pictures stay on this Mac and are never uploaded."))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 2)
        }
        .padding(14)
        .onAppear {
            name = store.pet(id)?.name ?? ""
            load(.normal)
        }
        .task(id: chosen) {
            guard let picture = chosen else { return }
            if await onPick(picture.target, picture.url) { load(picture.target) }
            chosen = nil
        }
        .onDisappear(perform: saveName)  // 返回、面板收起时存；不在每敲一个字时写盘
    }

    private var isMissing: Bool { store.isMissing(id) }

    static func title(_ state: PetState) -> String { state == .normal ? tr("默认", "Default") : state.title }

    // MARK: - 取景

    private var stage: some View {
        PetThumbnail(image: source.flatMap { CustomPetStore.render($0, crop, points: Self.stage) })
            .opacity(source == nil && isMissing ? 0 : 1)
            .overlay { if source == nil, isMissing { MissingPicture(size: 40) } }
            .frame(width: Self.stage, height: Self.stage)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { value in
                    guard let source else { return }
                    let start = dragStart ?? crop
                    dragStart = start
                    crop = start.dragged(by: value.translation, viewSide: Self.stage, in: source.size)
                }
                .onEnded { _ in
                    dragStart = nil
                    saveCrop()
                })
            .help(tr("拖动图片调整位置", "Drag the picture to position it"))
            .accessibilityLabel(tr("取景：\(Self.title(state))", "Framing: \(Self.title(state))"))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            TextField(tr("名字", "Name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .onChange(of: name) { _, new in
                    if new.count > CustomPetStore.nameLimit { name = String(new.prefix(CustomPetStore.nameLimit)) }
                }
                .onSubmit(saveName)
            HStack(spacing: 5) {
                Image(systemName: "plus.magnifyingglass").font(.system(size: 10.5)).foregroundStyle(.secondary)
                Slider(value: Binding(get: { crop.zoom }, set: { zoom in
                    guard let source else { return }
                    crop = PetCrop(x: crop.x, y: crop.y, zoom: zoom).clamped(in: source.size)
                }), in: PetCrop.zoomRange) { editing in if !editing { saveCrop() } }
                    .controlSize(.mini)
                    .disabled(source == nil)
                    .accessibilityLabel(tr("缩放", "Zoom"))
            }
            HStack(spacing: 6) {
                Button(state == .normal && isMissing ? tr("重新选图…", "Choose picture…") : tr("换图…", "Replace…")) { pick(state) }
                if state != .normal {
                    Button(tr("移除", "Remove")) {
                        attempt {
                            try store.removeImage(state: state, of: id)
                            load(.normal)
                        }
                    }
                }
            }
            .controlSize(.small)
            Text(source == nil ? Self.title(state)
                 : tr("\(Self.title(state)) · 拖动图片调整位置", "\(Self.title(state)) · Drag to position"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 各状态

    private func cell(_ item: PetState) -> some View {
        let own = store.image(id, item)
        return Button {
            if own == nil { pick(item) } else { load(item) }
        } label: {
            VStack(spacing: 2) {
                PetThumbnail(image: own ?? store.image(id, .normal))
                    .opacity(own == nil ? 0.28 : 1)
                    .overlay {
                        if own == nil { Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary) }
                    }
                    .frame(width: 52, height: 52)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(item == state ? Color.accentColor : .clear, lineWidth: 1.5))
                Text(Self.title(item)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(own == nil ? tr("给「\(Self.title(item))」配图", "Add a picture for \(Self.title(item))") : Self.title(item))
        .accessibilityAddTraits(item == state ? .isSelected : [])
    }

    private func pick(_ item: PetState) {
        if let url = onChooseImage() { chosen = ChosenPicture(target: item, url: url) }
    }

    private func load(_ item: PetState) {
        confirmingDelete = false
        state = item
        source = store.source(id, item)
        crop = store.pet(id)?.crops[item.rawValue] ?? crop
    }

    private func saveCrop() {
        attempt { try Self.save(&crop, state: state, of: id, in: store) }
    }

    static func save(_ draft: inout PetCrop, state: PetState, of id: String, in store: CustomPetStore) throws {
        do {
            try store.setCrop(draft, state: state, of: id)
        } catch {
            if let saved = store.pet(id)?.crops[state.rawValue] { draft = saved }
            throw error
        }
    }

    private func saveName() {
        guard let saved = store.pet(id)?.name, saved != name, store.issue != .unavailable else { return }
        do { try store.rename(id, to: name) }
        catch {
            name = saved
            onError(error)
        }
    }

    private func attempt(_ change: () throws -> Void) { do { try change() } catch { onError(error) } }
}

import AppKit
import ImageIO
import UniformTypeIdentifiers
import QuotaPetCore

/// 用户自己加的宠物形象。只把重新编码的图和取景保存在本机，不记原路径，不联网。
@MainActor
final class CustomPetStore: ObservableObject {
    struct Pet: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        var crops: [String: PetCrop]
        /// 早期图库和首次配图沿用 id-state.png，替换时用独立版本，索引里不存路径。
        var revisions: [String: UUID]?

        var label: String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? tr("自定义", "Custom") : trimmed
        }
    }

    enum Failure: Error { case unreadable, notSaved, libraryUnavailable }
    enum Issue { case unavailable, cleanupPending }

    nonisolated static let sourcePixels = 1024
    static let nameLimit = 20

    @Published private(set) var pets: [Pet] = []
    @Published private(set) var issue: Issue?
    @Published private var importID: UUID?
    var isImporting: Bool { importID != nil }
    private let files: CustomPetFiles?
    private let rendered = NSCache<NSString, NSImage>()

    /// 只有确定索引完整时，才把已经删除的形象从各家记忆里移除。
    func reconcileSelection(in settings: AppSettings) {
        guard let files, issue != .unavailable else { return }
        let remembered = Set(OfficialQuotaEntry.allCases.compactMap { settings.officialSelection.choice(for: $0).customID })
        guard files.hasIndex else {
            // 重启后整个目录都没了，仍有自定义选择就不能把它当成首次使用。
            if !remembered.isEmpty { issue = .unavailable }
            return
        }
        for id in remembered where pet(id) == nil { settings.forgetCustomPet(id) }
    }

    static var defaultDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("QuotaPet/CustomPets", isDirectory: true)
    }

    init(directory: URL?) {
        // nil 仅用于演示和预览，不碰真实图库。
        files = directory.map(CustomPetFiles.init)
        rendered.countLimit = 192
        reload()
    }

    func reload() {
        guard let files else { return }
        rendered.removeAllObjects()
        do {
            pets = try files.load()
            issue = !files.writable ? .unavailable : files.pending.isEmpty ? nil : .cleanupPending
        } catch {
            issue = .unavailable
        }
    }

    func pet(_ id: String) -> Pet? { pets.first { $0.id == id } }

    // MARK: - 增删改

    @discardableResult
    func add(from url: URL) throws -> Pet {
        try add(Self.prepare(url), named: url.deletingPathExtension().lastPathComponent)
    }

    @discardableResult
    func add(_ image: PreparedImage, named name: String) throws -> Pet {
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
        guard pet(id) == nil else { throw Failure.notSaved }
        var pet = Pet(id: id, name: String(name.prefix(Self.nameLimit)), crops: [:])
        assign(image, state: .normal, to: &pet)
        try commit(pets + [pet], png: image.png)
        return pet
    }

    func setImage(_ url: URL, state: PetState, of id: String) throws {
        try setImage(Self.prepare(url), state: state, of: id)
    }

    func setImage(_ image: PreparedImage, state: PetState, of id: String) throws {
        try update(id, png: image.png) { assign(image, state: state, to: &$0) }
    }

    private func assign(_ image: PreparedImage, state: PetState, to pet: inout Pet) {
        let key = state.rawValue
        if pet.crops[key] != nil || files?.exists(.init(pet, state)) == true {
            if pet.revisions == nil { pet.revisions = [:] }
            pet.revisions?[key] = UUID()
        }
        pet.crops[key] = .initial(for: image.size)
    }

    func removeImage(state: PetState, of id: String) throws {
        guard state != .normal else { return }
        try update(id) {
            $0.crops[state.rawValue] = nil
            $0.revisions?[state.rawValue] = nil
        }
    }

    func setCrop(_ crop: PetCrop, state: PetState, of id: String) throws {
        try update(id) { if $0.crops[state.rawValue] != nil { $0.crops[state.rawValue] = crop } }
    }

    func rename(_ id: String, to name: String) throws { try update(id) { $0.name = String(name.prefix(Self.nameLimit)) } }

    func delete(_ id: String) throws {
        guard pet(id) != nil else { throw Failure.notSaved }
        try commit(pets.filter { $0.id != id })
    }

    private func update(_ id: String, png: Data? = nil, _ change: (inout Pet) -> Void) throws {
        guard let at = pets.firstIndex(where: { $0.id == id }) else { throw Failure.notSaved }
        var next = pets
        change(&next[at])
        try commit(next, png: png)
    }

    private func commit(_ next: [Pet], png: Data? = nil) throws {
        guard let files else { throw Failure.notSaved }
        guard issue != .unavailable else { throw Failure.libraryUnavailable }
        do {
            try files.save(next, replacing: pets, png: png)
        } catch {
            if !files.writable {
                rendered.removeAllObjects()
                issue = .unavailable
                throw Failure.libraryUnavailable
            }
            if !files.pending.isEmpty { issue = .cleanupPending }
            throw Failure.notSaved
        }
        // 改名不影响图片。取景或配图改变时只清掉该状态的两种尺寸。
        let byID = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0) })
        for old in pets where old != byID[old.id] {
            let new = byID[old.id]
            for key in old.crops.keys where old.crops[key] != new?.crops[key] || old.revisions?[key] != new?.revisions?[key] {
                for menu in [false, true] { rendered.removeObject(forKey: cacheKey(old.id, key, menu)) }
            }
        }
        issue = files.pending.isEmpty ? nil : .cleanupPending
        pets = next
    }

    // MARK: - 导入

    struct PreparedImage: Sendable {
        let png: Data
        let size: CGSize
    }

    /// 串行解码，避免多次开关面板时积压多份大图。排队期间已取消的请求不再打开文件。
    private actor ImageLoader {
        func load(_ url: URL, decode: @Sendable (URL) throws -> PreparedImage) throws -> PreparedImage {
            try Task.checkCancellation()
            return try decode(url)
        }
    }
    private let loader = ImageLoader()

    func prepareForImport(_ url: URL, decode: @escaping @Sendable (URL) throws -> PreparedImage = { try CustomPetStore.prepare($0) }) async throws -> PreparedImage {
        try Task.checkCancellation()
        guard !isImporting else { throw Failure.notSaved }
        let id = UUID()
        importID = id
        defer { finishImport(id) }
        return try await withTaskCancellationHandler {
            let image = try await loader.load(url, decode: decode)
            try Task.checkCancellation()
            return image
        } onCancel: {
            // 系统解码不一定能中断，先释放界面。迟到的结果不能清掉下一次请求。
            Task { @MainActor [weak self] in self?.finishImport(id) }
        }
    }

    private func finishImport(_ id: UUID) {
        if importID == id { importID = nil }
    }

    /// 只取第一帧，按方向转正。JPEG 即使截断，ImageIO 也可能补灰并报告解码成功。
    nonisolated static func prepare(_ url: URL) throws -> PreparedImage {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.unreadable }
        if CGImageSourceGetType(source) as String? == UTType.jpeg.identifier {
            guard isCompleteJPEG(data) else { throw Failure.unreadable }
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: sourcePixels,
        ] as CFDictionary), CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Failure.unreadable }
        let output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw Failure.notSaved }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw Failure.notSaved }
        return PreparedImage(png: output as Data, size: image.size)
    }

    /// 从文件头逐段走到主图自己的结束标记。内嵌缩略图在带长度的段里，会整段跳过；
    /// 结束标记之后的内容不看，手机的动态照片会在那里接一段视频。
    nonisolated static func isCompleteJPEG(_ data: Data) -> Bool {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard bytes.count > 4, let base = bytes.baseAddress, bytes[0] == 0xff, bytes[1] == 0xd8 else { return false }
            var at = 2
            // 压缩数据里的 FF 00 和重启标记没有长度，跳过后接着找下一个 FF 即可
            while at < bytes.count, let found = memchr(base + at, 0xff, bytes.count - at) {
                at = base.distance(to: UnsafeRawPointer(found)) + 1
                while at < bytes.count, bytes[at] == 0xff { at += 1 }  // 标记前允许填充多个 FF
                guard at < bytes.count else { return false }
                let marker = bytes[at]
                at += 1
                switch marker {
                case 0xd9: return true
                case 0x00, 0x01, 0xd0...0xd8: continue
                default:
                    guard at + 1 < bytes.count else { return false }
                    let length = Int(bytes[at]) << 8 | Int(bytes[at + 1])
                    guard length >= 2 else { return false }
                    at += length
                }
            }
            return false
        }
    }

    // MARK: - 取图

    private func cacheKey(_ id: String, _ state: String, _ menu: Bool) -> NSString { "\(id)-\(state)-\(menu)" as NSString }

    private func file(_ id: String, _ state: PetState) -> URL? {
        guard let pet = pet(id), pet.crops[state.rawValue] != nil else { return nil }
        return files?.url(.init(pet, state))
    }

    func source(_ id: String, _ state: PetState) -> CGImage? {
        guard let file = file(id, state), let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    func image(_ id: String, _ state: PetState, menuBar: Bool = false) -> NSImage? {
        guard let pet = pet(id), let crop = pet.crops[state.rawValue] else { return nil }
        let key = cacheKey(id, state.rawValue, menuBar)
        if let cached = rendered.object(forKey: key) {
            if files?.exists(.init(pet, state)) == true { return cached }
            rendered.removeObject(forKey: key)
            return nil
        }
        guard let source = source(id, state) else { return nil }
        let points = menuBar ? PetSprites.iconPoints : PetSprites.portraitPoints
        guard let image = Self.render(source, crop, points: points, cornerRadius: menuBar ? 5 : 0) else { return nil }
        rendered.setObject(image, forKey: key)
        return image
    }

    /// 默认图丢了或打不开。记录照样留着：重新选图、删除，或者把原文件放回来都行
    func isMissing(_ id: String) -> Bool { pet(id) != nil && image(id, .normal) == nil }

    func shown(_ id: String, _ state: PetState, menuBar: Bool = false) -> NSImage? {
        // 默认图没了就整个换成内置形象，免得两个角色混着出现
        guard !isMissing(id) else { return nil }
        return image(id, state, menuBar: menuBar) ?? (state == .normal ? nil : image(id, .normal, menuBar: menuBar))
    }

    /// 裁出取景框，画成 points 大小的 2 倍图
    static func render(_ source: CGImage, _ crop: PetCrop, points: Double, cornerRadius: Double = 0) -> NSImage? {
        let pixels = Int(points * 2)
        guard let part = source.cropping(to: crop.rect(in: source.size)),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        context.interpolationQuality = .high
        if cornerRadius > 0 {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius * 2, cornerHeight: cornerRadius * 2, transform: nil))
            context.clip()
        }
        context.draw(part, in: rect)
        // 无额度文字时，全透明菜单图会让状态栏按钮无法辨认。保留面板原图。
        if cornerRadius > 0, let bytes = context.data?.assumingMemoryBound(to: UInt8.self) {
            let visible = (0..<pixels).contains { y in
                (0..<pixels).contains { x in bytes[y * context.bytesPerRow + 4 * x + 3] != 0 }
            }
            guard visible else { return nil }
        }
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: points, height: points)) }
    }
}

extension CGImage {
    var size: CGSize { CGSize(width: width, height: height) }
}

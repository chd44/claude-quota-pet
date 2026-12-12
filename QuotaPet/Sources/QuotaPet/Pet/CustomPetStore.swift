import AppKit
import ImageIO
import UniformTypeIdentifiers
import QuotaPetCore

/// 用户自己加的宠物形象。图片重新编码后存在本机 Application Support/QuotaPet/CustomPets（不带原图的拍摄地点等信息，
/// 不记原文件的路径），不联网、不上传。每个形象至少有一张默认图（normal），别的状态没配图就都用它
@MainActor
final class CustomPetStore: ObservableObject {
    struct Pet: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        /// 有图的状态（PetState.rawValue）和它的取景
        var crops: [String: PetCrop]

        var label: String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? tr("自定义", "Custom") : trimmed
        }
    }

    enum Failure: Error { case unreadable, notSaved }

    /// 原图最长边存到这么大：放大 4 倍取景后仍够面板的 2 倍图用
    static let sourcePixels = 1024

    static let nameLimit = 20

    @Published private(set) var pets: [Pet] = []
    /// nil：不读也不写本机（演示、预览图）
    private let directory: URL?
    private var rendered: [String: NSImage] = [:]

    static var defaultDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("QuotaPet/CustomPets", isDirectory: true)
    }

    init(directory: URL?) {
        self.directory = directory
        guard let index, let data = try? Data(contentsOf: index),
              let saved = try? JSONDecoder().decode([Pet].self, from: data) else { return }
        // 图被手动删了的形象不列出来
        pets = saved.filter { pet in
            OfficialPetChoice.isCustomID(pet.id) && pet.crops[PetState.normal.rawValue] != nil
                && file(pet.id, .normal).map { FileManager.default.fileExists(atPath: $0.path) } == true
        }
    }

    private var index: URL? { directory?.appendingPathComponent("pets.json") }
    private func file(_ id: String, _ state: PetState) -> URL? { directory?.appendingPathComponent("\(id)-\(state.rawValue).png") }

    func pet(_ id: String) -> Pet? { pets.first { $0.id == id } }

    // MARK: - 增删改

    /// 用一张图新建一个形象，名字先用文件名
    @discardableResult
    func add(from url: URL) throws -> Pet {
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
        let image = try Self.load(url)
        let pet = Pet(id: String(id), name: String(url.deletingPathExtension().lastPathComponent.prefix(Self.nameLimit)),
                      crops: [PetState.normal.rawValue: .initial(for: image.size)])
        try write(image, pet.id, .normal)
        try commit(pets + [pet])
        return pet
    }

    /// 给某个状态配图，或者换掉它原来的图
    func setImage(_ url: URL, state: PetState, of id: String) throws {
        let image = try Self.load(url)
        try write(image, id, state)
        try update(id) { $0.crops[state.rawValue] = .initial(for: image.size) }
    }

    /// 去掉某个状态自己的图，改回用默认图。默认图只能换，不能去掉
    func removeImage(state: PetState, of id: String) throws {
        guard state != .normal else { return }
        try update(id) { $0.crops[state.rawValue] = nil }
        if let file = file(id, state) { try? FileManager.default.removeItem(at: file) }
    }

    func setCrop(_ crop: PetCrop, state: PetState, of id: String) throws {
        try update(id) { if $0.crops[state.rawValue] != nil { $0.crops[state.rawValue] = crop } }
    }

    func rename(_ id: String, to name: String) throws { try update(id) { $0.name = String(name.prefix(Self.nameLimit)) } }

    func delete(_ id: String) throws {
        try commit(pets.filter { $0.id != id })
        for state in PetState.allCases {
            if let file = file(id, state) { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func update(_ id: String, _ change: (inout Pet) -> Void) throws {
        guard let at = pets.firstIndex(where: { $0.id == id }) else { return }
        var next = pets
        change(&next[at])
        try commit(next)
    }

    /// 先写盘再换内存里的：没存上就保持原样
    private func commit(_ next: [Pet]) throws {
        guard let index else { throw Failure.notSaved }
        do { try JSONEncoder().encode(next).write(to: index, options: .atomic) } catch { throw Failure.notSaved }
        rendered = [:]
        pets = next
    }

    private func write(_ image: CGImage, _ id: String, _ state: PetState) throws {
        guard let directory, let file = file(id, state) else { throw Failure.notSaved }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw Failure.notSaved }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw Failure.notSaved }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch { throw Failure.notSaved }
    }

    /// 读图：按拍摄方向转正、缩到 sourcePixels 以内；动图只取第一帧
    private static func load(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: sourcePixels,
              ] as CFDictionary) else { throw Failure.unreadable }
        return image
    }

    // MARK: - 取图

    /// 某个状态自己的原图；没给这个状态配图时是 nil
    func source(_ id: String, _ state: PetState) -> CGImage? {
        guard pet(id)?.crops[state.rawValue] != nil, let file = file(id, state),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 某个状态自己的图，按取景裁好；没配图时是 nil。menuBar：菜单栏的小头像，切圆角（方形照片直接放上去很突兀）
    func image(_ id: String, _ state: PetState, menuBar: Bool = false) -> NSImage? {
        let key = "\(id)-\(state.rawValue)-\(menuBar)"
        if let cached = rendered[key] { return cached }
        guard let crop = pet(id)?.crops[state.rawValue], let source = source(id, state) else { return nil }
        let points = menuBar ? PetSprites.iconPoints : PetSprites.portraitPoints
        guard let image = Self.render(source, crop, points: points, cornerRadius: menuBar ? 5 : 0) else { return nil }
        rendered[key] = image
        return image
    }

    /// 这个状态该显示的图：没配图就用默认图
    func shown(_ id: String, _ state: PetState, menuBar: Bool = false) -> NSImage? {
        image(id, state, menuBar: menuBar) ?? image(id, .normal, menuBar: menuBar)
    }

    /// 裁出取景框，画成 points 大小的 2 倍图
    static func render(_ source: CGImage, _ crop: PetCrop, points: Double, cornerRadius: Double = 0) -> NSImage? {
        let pixels = Int(points * 2)
        guard let part = source.cropping(to: crop.rect(in: source.size)),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        context.interpolationQuality = .high
        if cornerRadius > 0 {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius * 2, cornerHeight: cornerRadius * 2, transform: nil))
            context.clip()
        }
        context.draw(part, in: rect)
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: points, height: points)) }
    }
}

extension CGImage {
    var size: CGSize { CGSize(width: width, height: height) }
}

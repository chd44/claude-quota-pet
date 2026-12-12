import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

/// 选图窗口是模态的，必须在点按钮的事件里弹。放进 SwiftUI 的 .task 里，系统会在界面更新途中拒绝模态窗口，
/// runModal 立刻返回，用户点了没反应。这里用合成点击走真实按钮，确认「选图」时模态窗口留得住
@MainActor
final class PetImagePickerTests: XCTestCase {
    private var folder: URL!
    private var window: NSWindow!

    override func setUpWithError() throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PetImagePickerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        window?.close()
        try? FileManager.default.removeItem(at: folder)
    }

    /// 跑真正的应用事件循环：界面更新的时机和正式运行时一样，只转 RunLoop 测不出 .task 里弹窗的问题
    private func spin(_ seconds: TimeInterval, until done: @escaping () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        let timer = Timer(timeInterval: 0.02, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard NSApp.modalWindow == nil, done() || Date() >= end else { return }
                NSApp.stop(nil)
                // stop 要等下一个事件处理完才生效
                if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                 context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(wake, atStart: true) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        NSApp.run()
        timer.invalidate()
    }

    /// 弹一个屏幕外的模态窗口，0.3 秒后关掉。留到那时才算真的弹出来了，期间主队列也要照常执行
    private func modalWorks() -> Bool {
        let modal = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 40, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        modal.isReleasedWhenClosed = false
        defer { modal.close() }
        var queueRan = false
        DispatchQueue.main.async { queueRan = true }
        let timer = Timer(timeInterval: 0.3, repeats: false) { _ in
            MainActor.assumeIsolated { NSApp.abortModal() }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        return NSApp.runModal(for: modal) == .abort && queueRan
    }

    private func show<Content: View>(_ view: Content) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(view.frame(width: 340)))
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: host.fittingSize),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        spin(0.3)
        return host
    }

    /// x、y 从面板左上角算
    private func click(_ host: NSView, _ x: Double, _ y: Double) throws {
        let point = host.convert(NSPoint(x: x, y: y), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { NSApp.postEvent(try event(type), atStart: false) }
    }

    private func addPet(to store: CustomPetStore) throws -> CustomPetStore.Pet {
        let context = try XCTUnwrap(CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let data = NSMutableData()
        let target = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return try store.add(.init(png: data as Data, size: CGSize(width: 60, height: 60)), named: "test")
    }

    func testAddingPetOpensChooserFromTheClick() throws {
        XCTAssertTrue(modalWorks(), "测试环境本身要能弹模态窗口")
        let suite = "PetImagePickerTests-\(UUID().uuidString)"
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), allowsSystemActions: false)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let picture = folder.appendingPathComponent("chosen.png")
        var opened: Bool?, received: URL?
        let host = show(OfficialSettingsView(settings: settings, customPets: CustomPetStore(directory: nil), stateArt: { _, _ in nil },
                                             onChooseImage: { opened = self.modalWorks(); return picture },
                                             onAddPet: { entry, url in if entry == .claude { received = url } }, family: .claude, onBack: {}))
        for x in stride(from: 45.0, through: 300, by: 50) where opened == nil {
            try click(host, x, 105)
            spin(1) { opened != nil }
        }
        XCTAssertEqual(opened, true)
        spin(1) { received != nil }
        XCTAssertEqual(received, picture, "选好的图要交给后台处理")
    }

    func testReplacingPictureOpensChooserFromTheClick() throws {
        let store = CustomPetStore(directory: folder.appendingPathComponent("pets"))
        let pet = try addPet(to: store)
        let picture = folder.appendingPathComponent("chosen.png")
        var opened: Bool?, received: URL?
        let host = show(CustomPetEditor(store: store, id: pet.id, onChooseImage: { opened = self.modalWorks(); return picture },
                                        onPick: { _, url in received = url; return false }, onBack: {}))
        // 第二列都是还没配图的状态，点了就选图；从下往上找到第一个能点的
        for y in stride(from: host.bounds.height - 40, through: 200, by: -30) where opened == nil {
            try click(host, 134, y)
            spin(0.5) { opened != nil }
        }
        XCTAssertEqual(opened, true)
        spin(1) { received != nil }
        XCTAssertEqual(received, picture, "选好的图要交给后台处理")
    }

    /// 缺图的形象点了进编辑页，去重新选图或删除；完好的照常选中
    func testClickingPetWithMissingPictureOpensEditor() throws {
        let store = CustomPetStore(directory: folder.appendingPathComponent("pets"))
        let lost = try addPet(to: store), kept = try addPet(to: store)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("pets/\(lost.id)-normal.png"))
        let settings = AppSettings(defaults: TransientDefaults(), allowsSystemActions: false)
        let before = settings.officialPetChoice
        var edited: OfficialPetChoice?
        let host = show(OfficialSettingsView(settings: settings, customPets: store, stateArt: { choice, state in
            choice.customID.flatMap { store.image($0, state) }
        }, onEditPet: { edited = $0 }, family: .codex, onBack: {}))
        // Codex 自带三款，后面依次是缺图的和完好的
        try click(host, 195, 105)
        spin(1) { edited != nil }
        XCTAssertEqual(edited?.customID, lost.id)
        XCTAssertEqual(settings.officialPetChoice, before, "缺图的不会被选中")
        edited = nil
        try click(host, 244, 105)
        spin(1) { settings.officialPetChoice != before }
        XCTAssertEqual(settings.officialPetChoice.customID, kept.id)
        XCTAssertNil(edited)
    }
}

import AppKit
import SwiftUI
import XCTest
@testable import QuotaPet
@testable import QuotaPetCore

/// 设置页的 ⓘ：鼠标停上去说明马上出来，移开就收起
@MainActor
final class InfoMarkTests: XCTestCase {
    private var window: NSWindow!
    private var host: NSHostingView<AnyView>!

    private var previousLanguage = Language.zhHans

    override func setUp() async throws {
        _ = NSApplication.shared
        previousLanguage = L10n.language
    }

    /// 设置页用这门语言摆出来：中英文说明长短不同，气泡大小和位置也不同
    private func open(in language: Language) async throws {
        let suite = "InfoMarkTests-\(UUID().uuidString)"
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), allowsSystemActions: false)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        L10n.language = language
        let view = OfficialSettingsView(settings: settings, customPets: CustomPetStore(directory: nil),
                                        stateArt: { _, _ in nil }, appVersion: "1", family: .claude, onBack: {})
        host = NSHostingView(rootView: AnyView(view.frame(width: 340).background(Color(nsColor: .windowBackgroundColor))))
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: host.fittingSize),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        exposeAccessibility(true)
        await wait(0.3)
    }

    override func tearDown() async throws {
        exposeAccessibility(false)
        window?.close()
        L10n.language = previousLanguage
    }

    private func exposeAccessibility(_ on: Bool) {
        NSApp.accessibilitySetValue(on, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    }

    private func wait(_ seconds: TimeInterval) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// 各个 ⓘ 的中心（窗口坐标）：读屏念的就是整段说明，按长度认。开关的英文名也不短，在旧系统上又窄，按类型排除
    private func marks() -> [NSPoint] {
        var found: [NSPoint] = []
        func visit(_ element: AnyObject) {
            if let label = element.accessibilityLabel?(), label.count > 16,
               element.accessibilityRole?() != .checkBox, let frame = element.accessibilityFrame?(), frame.width < 30 {
                found.append(window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY)))
            }
            for child in (element.accessibilityChildren?() ?? nil) ?? [] { visit(child as AnyObject) }
        }
        visit(host)
        return found
    }

    private func move(to point: NSPoint, entering: Bool = false) throws {
        let now = ProcessInfo.processInfo.systemUptime
        if entering, let area = host.trackingAreas.first(where: { $0.owner === host }) {
            host.mouseEntered(with: try XCTUnwrap(NSEvent.enterExitEvent(
                with: .mouseEntered, location: point, modifierFlags: [], timestamp: now, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil)))
        }
        host.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: now, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0)))
    }

    private func picture() throws -> NSBitmapImageRep {
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    /// 和没停在图标上时相比，画面变了的范围（从左上角算，单位是点）
    /// ignoringShadow：气泡四周很淡的阴影不算，只看气泡本身有没有被切掉
    private func changed(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, ignoringShadow: Bool = false) -> CGRect {
        func differs(_ x: Int, _ y: Int) -> Bool {
            let p = a.colorAt(x: x, y: y), q = b.colorAt(x: x, y: y)
            guard ignoringShadow, let p, let q else { return p != q }
            return abs(p.redComponent - q.redComponent) > 0.03 || abs(p.alphaComponent - q.alphaComponent) > 0.03
        }
        let scale = Double(a.pixelsWide) / host.bounds.width
        var area = CGRect.null
        for y in stride(from: 0, to: a.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: a.pixelsWide, by: 2) where differs(x, y) {
                area = area.union(CGRect(x: Double(x) / scale, y: Double(y) / scale, width: 1, height: 1))
            }
        }
        return area
    }

    func testEveryMarkExplainsItselfOnHover() async throws { try await checkEveryMark(in: .zhHans) }
    func testEveryMarkExplainsItselfOnHoverInEnglish() async throws { try await checkEveryMark(in: .en) }

    private func checkEveryMark(in language: Language) async throws {
        try await open(in: language)
        let marks = marks()
        XCTAssertEqual(marks.count, 8, "每个 ⓘ 都要测到")
        let away = host.convert(NSPoint(x: 170, y: 20), to: nil)
        try move(to: away, entering: true)
        await wait(0.2)
        let plain = try picture()
        for (index, mark) in marks.enumerated() {
            try move(to: mark)
            await wait(0.4)
            let shown = try picture()
            if let folder = ProcessInfo.processInfo.environment["INFO_MARK_SHOTS"] {
                try shown.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("info-\(index).png"))
            }
            let bubble = changed(plain, shown, ignoringShadow: true)
            XCTAssertGreaterThan(bubble.width, 100, "第 \(index) 个 ⓘ 停上去没有出来说明")
            XCTAssertGreaterThan(bubble.height, 20)
            XCTAssertGreaterThanOrEqual(bubble.minX, 0)
            XCTAssertLessThan(bubble.maxY, host.bounds.height - 1, "第 \(index) 个说明被面板底边切掉")
            try move(to: away)
            await wait(0.3)
            XCTAssertTrue(changed(plain, try picture()).isNull, "第 \(index) 个 ⓘ 移开后没有收起")
        }
    }

    /// 设置页比面板高、要滚动时：靠近可见部分底边的 ⓘ，说明也要整段看得见，不能画到底边以下
    func testExplanationStaysInsideVisiblePartWhenPageScrolls() async throws { try await checkScrolledPage(in: .zhHans) }
    func testExplanationStaysInsideVisiblePartWhenPageScrollsInEnglish() async throws { try await checkScrolledPage(in: .en) }

    private func checkScrolledPage(in language: Language) async throws {
        try await open(in: language)
        let page = host.rootView
        let tall = host.bounds.height
        let spots = marks().map { host.convert($0, from: nil) }  // 从左上角算
        /// 面板压到这么高时，停在第 index 个 ⓘ 上冒出来的说明
        func bubble(_ index: Int, height: Double) async throws -> CGRect {
            window.setContentSize(NSSize(width: 340, height: height))
            host = NSHostingView(rootView: AnyView(ScrollView { page }.frame(width: 340, height: height)))
            window.contentView = host
            await wait(0.3)
            let away = host.convert(NSPoint(x: 170, y: 20), to: nil)
            try move(to: away, entering: true)
            await wait(0.2)
            let plain = try picture()
            let mark = host.convert(NSPoint(x: spots[index].x, y: spots[index].y), to: nil)
            try move(to: mark)
            await wait(0.4)
            return changed(plain, try picture(), ignoringShadow: true)
        }
        for index in [2, 4] {
            let height = spots[index].y + 16  // ⓘ 刚好露在最下面，下面还有没滚出来的内容
            XCTAssertLessThan(height, tall - 40)
            let area = try await bubble(index, height: height)
            XCTAssertGreaterThan(area.width, 100, "第 \(index) 个 ⓘ 停上去没有出来说明")
            XCTAssertGreaterThan(area.height, 25, "第 \(index) 个说明只露出一点")
            XCTAssertLessThan(area.minY, spots[index].y - 25, "下面放不下，应该放到 ⓘ 上面")
            XCTAssertLessThan(area.maxY, height - 1, "第 \(index) 个说明被面板底边切掉")
        }
    }
}

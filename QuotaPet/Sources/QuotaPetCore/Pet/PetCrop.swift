import CoreGraphics
import Foundation

/// 自定义图片的取景：从原图里裁出哪个正方形。中心用相对原图的比例（左上角是 0,0），zoom 是放大几倍
public struct PetCrop: Codable, Equatable, Sendable {
    public static let zoomRange = 1.0...4.0

    public var x: Double
    public var y: Double
    public var zoom: Double

    public init(x: Double, y: Double, zoom: Double) { self.x = x; self.y = y; self.zoom = zoom }

    /// 刚加进来的图：取最大的正方形。竖图靠上（人物的脸多半在上面），横图居中
    public static func initial(for size: CGSize) -> PetCrop {
        PetCrop(x: 0.5, y: size.height > size.width ? 0 : 0.5, zoom: 1).clamped(in: size)
    }

    private func side(in size: CGSize) -> Double { Double(min(size.width, size.height)) / zoom }

    /// 框不超出原图
    public func clamped(in size: CGSize) -> PetCrop {
        guard size.width > 0, size.height > 0 else { return self }
        var result = PetCrop(x: x.isFinite ? x : 0.5, y: y.isFinite ? y : 0.5,
                             zoom: zoom.isFinite ? min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound) : 1)
        let half: Double = result.side(in: size) / 2
        let halfX: Double = half / Double(size.width), halfY: Double = half / Double(size.height)
        result.x = min(max(result.x, halfX), 1 - halfX)
        result.y = min(max(result.y, halfY), 1 - halfY)
        return result
    }

    /// 裁哪一块（原图像素，左上角是原点）
    public func rect(in size: CGSize) -> CGRect {
        let crop = clamped(in: size), side = crop.side(in: size)
        let left: Double = crop.x * Double(size.width) - side / 2, top: Double = crop.y * Double(size.height) - side / 2
        return CGRect(x: left, y: top, width: side, height: side)
    }

    /// 在边长 viewSide 的预览框里把图拖动了 translation：图跟着手走，框就往反方向移
    public func dragged(by translation: CGSize, viewSide: Double, in size: CGSize) -> PetCrop {
        guard viewSide > 0, size.width > 0, size.height > 0 else { return self }
        let start = clamped(in: size)
        let scale: Double = start.side(in: size) / viewSide
        let dx: Double = Double(translation.width) * scale / Double(size.width)
        let dy: Double = Double(translation.height) * scale / Double(size.height)
        return PetCrop(x: start.x - dx, y: start.y - dy, zoom: start.zoom).clamped(in: size)
    }
}

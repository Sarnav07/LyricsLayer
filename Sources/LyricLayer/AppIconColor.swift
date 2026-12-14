import AppKit
import LyricLayerCore

@MainActor
enum AppIconColor {
    static func accent(from icon: NSImage?) -> TextColor? {
        guard let icon, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let side = 32
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        var proposedRect = bounds
        guard let image = icon.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)

        let rendered = pixels.withUnsafeMutableBytes { bytes in
            let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let context = CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: colorSpace, bitmapInfo: format
            ) else { return false }

            context.interpolationQuality = .medium
            context.draw(image, in: bounds)
            return true
        }
        return rendered ? OverlayPalette.iconAccent(premultipliedRGBA: pixels) : nil
    }
}

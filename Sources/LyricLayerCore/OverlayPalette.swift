import Foundation

public struct OverlayPalette: Equatable, Sendable {
    public let foreground: TextColor
    public let secondary: TextColor

    public init(accent: TextColor) {
        let light = TextColor()
        foreground = accent.mixed(with: light, amount: 0.25)
        secondary = accent.mixed(with: light, amount: 0.48)
    }

    public static func fallbackAccent(for appIdentifier: String) -> TextColor {
        let accents = [
            TextColor(red: 0.41, green: 0.63, blue: 0.96),
            TextColor(red: 0.70, green: 0.48, blue: 0.94),
            TextColor(red: 0.19, green: 0.71, blue: 0.60),
            TextColor(red: 0.95, green: 0.54, blue: 0.34),
            TextColor(red: 0.90, green: 0.44, blue: 0.61),
            TextColor(red: 0.34, green: 0.69, blue: 0.90)
        ]
        let hash = appIdentifier.utf8.reduce(UInt64(0)) { $0 &* 31 &+ UInt64($1) }
        return accents[Int(hash % UInt64(accents.count))]
    }

    public static func iconAccent(premultipliedRGBA pixels: [UInt8]) -> TextColor? {
        guard pixels.count.isMultiple(of: 4) else { return nil }
        var buckets = Array(repeating: HueBucket(), count: 12)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3])
            guard alpha >= 128 else { continue }

            let red = min(1, Double(pixels[index]) / alpha)
            let green = min(1, Double(pixels[index + 1]) / alpha)
            let blue = min(1, Double(pixels[index + 2]) / alpha)
            let peak = max(red, green, blue)
            let chroma = peak - min(red, green, blue)
            guard chroma >= 0.16 else { continue }

            let hue: Double
            switch peak {
            case red: hue = (green - blue) / chroma
            case green: hue = 2 + (blue - red) / chroma
            default: hue = 4 + (red - green) / chroma
            }
            let bucket = Int(((hue + 6).truncatingRemainder(dividingBy: 6) * 2).rounded()) % buckets.count
            let weight = chroma * alpha / 255
            buckets[bucket].weight += weight
            buckets[bucket].red += red * weight
            buckets[bucket].green += green * weight
            buckets[bucket].blue += blue * weight
        }

        guard let best = buckets.max(by: { $0.weight < $1.weight }),
              best.weight >= max(0.15, Double(pixels.count / 4) * 0.015) else { return nil }
        return TextColor(red: best.red / best.weight, green: best.green / best.weight, blue: best.blue / best.weight)
    }

    private struct HueBucket {
        var weight = 0.0
        var red = 0.0
        var green = 0.0
        var blue = 0.0
    }
}

private extension TextColor {
    func mixed(with other: TextColor, amount: Double) -> TextColor {
        TextColor(
            red: red * (1 - amount) + other.red * amount,
            green: green * (1 - amount) + other.green * amount,
            blue: blue * (1 - amount) + other.blue * amount
        )
    }
}

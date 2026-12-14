import CoreGraphics
import Foundation

public enum LayoutStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case strip = "Strip"
    case card = "Card"
    case hidden = "Hidden"

    public var id: Self { self }
}

public enum LyricFont: String, CaseIterable, Codable, Identifiable, Sendable {
    case system = "System"
    case rounded = "Rounded"
    case serif = "Serif"
    case monospaced = "Monospaced"

    public var id: Self { self }
}

public struct TextColor: Codable, Equatable, Sendable {
    public var red = 0.97
    public var green = 0.98
    public var blue = 1.0

    public init(red: Double = 0.97, green: Double = 0.98, blue: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct OverlayPlacement: Codable, Equatable, Sendable {
    public var displayID: UInt32?
    public var x: Double = 0.5
    public var y: Double = 0.045

    public init(displayID: UInt32? = nil, x: Double = 0.5, y: Double = 0.045) {
        self.displayID = displayID
        self.x = x
        self.y = y
    }

    public func origin(in bounds: CGRect, for size: CGSize) -> CGPoint {
        CGPoint(
            x: bounds.minX + max(0, bounds.width - size.width) * min(max(x, 0), 1),
            y: bounds.minY + max(0, bounds.height - size.height) * min(max(y, 0), 1)
        )
    }
}

public struct Preset: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var style: LayoutStyle
    public var width: Double
    public var font: LyricFont = .system
    public var fontSize: Double
    public var textColor = TextColor()
    public var automaticColors: Bool?
    public var backgroundOpacity: Double = 0.88
    public var placement: OverlayPlacement

    public var usesAutomaticColors: Bool {
        automaticColors ?? true
    }

    public var overlayBackgroundOpacity: Double {
        usesAutomaticColors ? 0 : backgroundOpacity
    }

    public init(
        id: UUID = UUID(), name: String, style: LayoutStyle, width: Double = 490,
        fontSize: Double = 19, placement: OverlayPlacement = OverlayPlacement()
    ) {
        self.id = id
        self.name = name
        self.style = style
        self.width = width
        self.fontSize = fontSize
        self.placement = placement
    }
}

public struct Preferences: Codable, Equatable, Sendable {
    public var presets: [Preset] = [
        Preset(name: "Strip", style: .strip),
        Preset(name: "Card", style: .card, width: 340, fontSize: 21, placement: OverlayPlacement(x: 0.97, y: 0.08)),
        Preset(name: "Hidden", style: .hidden)
    ]
    public var appRules: [String: AppRule] = [:]
    public var manualPresetID: UUID?
    public var overlayHidden = false
    public var spotifyRequested = false
    public var importedLyrics: [String: String] = [:]
    public var lyricAdjustments: [String: TimeInterval] = [:]

    public init() {}

    public func resolvedPreset(for foregroundID: String?) -> Preset {
        let assignedID = foregroundID.flatMap { appRules[$0]?.presetID }
        for candidate in [manualPresetID, assignedID].compactMap({ $0 }) {
            if let preset = presets.first(where: { $0.id == candidate }) { return preset }
        }
        return presets.first ?? Preset(name: "Strip", style: .strip)
    }

    public mutating func removePreset(_ id: UUID) {
        guard id != presets.first?.id else { return }
        presets.removeAll { $0.id == id }
        appRules = appRules.filter { $0.value.presetID != id }
        if manualPresetID == id { manualPresetID = nil }
    }
}

public struct AppRule: Codable, Equatable, Sendable {
    public let name: String
    public let presetID: UUID

    public init(name: String, presetID: UUID) {
        self.name = name
        self.presetID = presetID
    }
}

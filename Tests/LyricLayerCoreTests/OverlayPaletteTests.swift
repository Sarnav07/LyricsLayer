import AppKit
import Foundation
@testable import LyricLayer
import LyricLayerCore
import Testing

@Test func iconColorsIgnoreGraysAndTransparentPixels() throws {
    let gray: [UInt8] = [220, 220, 220, 255]
    let transparentRed: [UInt8] = [60, 0, 0, 60]
    let blue: [UInt8] = [28, 90, 240, 255]
    let pixels = Array(repeating: gray, count: 30).flatMap { $0 }
        + Array(repeating: transparentRed, count: 30).flatMap { $0 }
        + Array(repeating: blue, count: 10).flatMap { $0 }

    let accent = try #require(OverlayPalette.iconAccent(premultipliedRGBA: pixels))
    #expect(accent.blue > accent.green)
    #expect(accent.green > accent.red)
    #expect(OverlayPalette.iconAccent(premultipliedRGBA: gray + transparentRed) == nil)
}

@Test @MainActor func appKitRasterizationPreservesIconColorChannels() throws {
    let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        NSColor(srgbRed: 0.94, green: 0.12, blue: 0.22, alpha: 1).setFill()
        rect.fill()
        return true
    }
    let accent = try #require(AppIconColor.accent(from: icon))
    #expect(accent.red > 0.85)
    #expect(accent.green < 0.20)
    #expect(accent.blue < 0.30)
}

@Test func appAccentsChangeBothLyricColors() {
    let greenApp = OverlayPalette(accent: TextColor(red: 0, green: 1, blue: 0))
    let blueApp = OverlayPalette(accent: TextColor(red: 0, green: 0, blue: 1))
    #expect(greenApp.foreground.green > greenApp.foreground.blue)
    #expect(blueApp.foreground.blue > blueApp.foreground.green)
    #expect(greenApp.secondary.green > greenApp.secondary.blue)
    #expect(blueApp.secondary.blue > blueApp.secondary.green)
}

@Test func matchingAppColorsKeepsOverlayTransparentAndPreservesManualOpacity() {
    var preset = Preset(name: "Card", style: .card)
    preset.backgroundOpacity = 0.65

    #expect(preset.overlayBackgroundOpacity == 0)
    preset.automaticColors = false
    #expect(preset.overlayBackgroundOpacity == 0.65)
    preset.automaticColors = true
    #expect(preset.overlayBackgroundOpacity == 0)
}

@Test func existingPresetsAdoptAutomaticColorsAndKeepTheirManualColor() throws {
    var preset = Preset(name: "Existing", style: .strip)
    let original = try JSONEncoder().encode(preset)
    #expect(try JSONDecoder().decode(Preset.self, from: original).usesAutomaticColors)

    preset.textColor = TextColor(red: 0.2, green: 0.3, blue: 0.4)
    let existingCustom = try JSONEncoder().encode(preset)
    let migrated = try JSONDecoder().decode(Preset.self, from: existingCustom)
    #expect(migrated.usesAutomaticColors)
    #expect(migrated.textColor == preset.textColor)

    preset.automaticColors = true
    #expect(preset.usesAutomaticColors)
    preset.automaticColors = false
    let fixed = try JSONDecoder().decode(Preset.self, from: JSONEncoder().encode(preset))
    #expect(!fixed.usesAutomaticColors)
    #expect(preset.textColor == TextColor(red: 0.2, green: 0.3, blue: 0.4))
}

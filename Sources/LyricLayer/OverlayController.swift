import AppKit
import Combine
import LyricLayerCore
import SwiftUI

@MainActor
final class OverlayController {
    private let model: AppModel
    private let panel = OverlayPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    private let host = NSHostingView(rootView: OverlayView(preset: Preset(name: "Strip", style: .strip), content: nil, editing: false))
    private var observation: AnyCancellable?
    private var editingPresetID: UUID?

    var isPositioning: Bool { editingPresetID != nil }

    init(model: AppModel) {
        self.model = model
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.contentView = host
        host.sizingOptions = []
        observation = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
    }

    func beginPositioning(_ presetID: UUID? = nil) {
        if isPositioning { finishPositioning() }
        let preset = model.preferences.presets.first(where: { $0.id == presetID }) ?? model.activePreset
        guard preset.style != .hidden else { return }
        editingPresetID = preset.id
        refresh()
    }

    func finishPositioning() {
        guard let id = editingPresetID else { return }
        editingPresetID = nil
        if let index = model.preferences.presets.firstIndex(where: { $0.id == id }),
           let screen = panel.screen ?? NSScreen.main {
            let frame = panel.frame
            let visible = screen.visibleFrame.insetBy(dx: 10, dy: 10)
            let travelX = max(1, visible.width - frame.width)
            let travelY = max(1, visible.height - frame.height)
            model.preferences.presets[index].placement = OverlayPlacement(
                displayID: screen.displayID,
                x: min(1, max(0, (frame.minX - visible.minX) / travelX)),
                y: min(1, max(0, (frame.minY - visible.minY) / travelY))
            )
        }
        refresh()
    }

    func screensChanged() {
        if isPositioning { finishPositioning() }
        refresh()
    }

    private func refresh() {
        let edited = model.preferences.presets.first(where: { $0.id == editingPresetID })
        if edited == nil || edited?.style == .hidden { editingPresetID = nil }
        let positioning = isPositioning
        let preset = positioning ? (edited ?? model.activePreset) : model.activePreset
        guard preset.style != .hidden, positioning || (!model.preferences.overlayHidden && model.overlay != nil) else {
            panel.ignoresMouseEvents = true
            panel.positioning = false
            if panel.isVisible { panel.orderOut(nil) }
            return
        }

        guard let screen = preset.placement.displayID.flatMap({ id in NSScreen.screens.first { $0.displayID == id } })
            ?? NSScreen.main ?? NSScreen.screens.first else { return }
        host.rootView = OverlayView(
            preset: preset, content: model.overlay, editing: positioning,
            palette: preset.usesAutomaticColors ? model.foregroundPalette : nil,
            pageColor: model.activePageColor?.color
        )
        panel.ignoresMouseEvents = !positioning
        panel.positioning = positioning
        if !positioning || !panel.isVisible || panel.positionedPresetID != preset.id || !panel.wasPositioning {
            let visible = screen.visibleFrame.insetBy(dx: 10, dy: 10)
            let height = (preset.style == .card ? preset.fontSize * 3.35 + 44 : preset.fontSize * 2.25 + 15)
                + (positioning ? 26 : 0)
            let size = CGSize(width: min(visible.width, preset.width), height: min(visible.height, height))
            let origin = preset.placement.origin(in: visible, for: size)
            let frame = CGRect(origin: origin, size: size).integral
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            panel.positionedPresetID = preset.id
        }
        panel.wasPositioning = positioning
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private final class OverlayPanel: NSPanel {
    var positioning = false
    var wasPositioning = false
    var positionedPresetID: UUID?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if positioning && event.type == .leftMouseDown {
            performDrag(with: event)
        } else {
            super.sendEvent(event)
        }
    }
}

extension NSScreen {
    var displayID: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

private struct OverlayView: View {
    let preset: Preset
    let content: AppModel.OverlayContent?
    let editing: Bool
    var palette: OverlayPalette?
    var pageColor: TextColor?

    var body: some View {
        let isCard = preset.style == .card
        let textColor = preset.textColor.swiftUIColor
        let lyricColor = pageColor?.swiftUIColor ?? palette?.foreground.swiftUIColor ?? textColor
        let nextColor = pageColor?.swiftUIColor.opacity(0.82) ?? palette?.secondary.swiftUIColor ?? textColor.opacity(0.66)
        let lyricShadow = palette == nil && pageColor == nil ? Color.clear : Color.black.opacity(0.82)
        let hasLyric = content?.line != nil
        let current = content?.line ?? content?.title ?? "Lyrics appear here"
        VStack(alignment: isCard ? .leading : .center, spacing: isCard ? 5 : 0) {
            if editing {
                Text("Drag to move · Finish from the menu bar")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.66))
                    .lineLimit(1)
                    .padding(.bottom, 4)
            }

            if isCard, hasLyric, let title = content?.title {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(textColor.opacity(0.58))
                    .lineLimit(1)
            }

            Text(current)
                .font(.system(size: preset.fontSize, weight: hasLyric ? .semibold : .medium, design: preset.font.design))
                .foregroundStyle(hasLyric ? lyricColor : textColor)
                .shadow(color: hasLyric ? lyricShadow : .clear, radius: 1.5, y: 1)
                .lineLimit(isCard ? 2 : 1)
                .truncationMode(.tail)
                .accessibilityLabel(Text(current))

            if isCard, let next = content?.next {
                Text(next)
                    .font(.system(size: max(11, preset.fontSize * 0.71), design: preset.font.design))
                    .foregroundStyle(nextColor)
                    .shadow(color: lyricShadow, radius: 1.5, y: 1)
                    .lineLimit(1)
            }

            if let status = content?.status {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(textColor.opacity(0.72))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, isCard ? 17 : 18)
        .padding(.vertical, isCard ? 12 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isCard ? .leading : .center)
        .background {
            if !preset.usesAutomaticColors {
                RoundedRectangle(cornerRadius: isCard ? 17 : 14)
                    .fill(Color(red: 0.055, green: 0.072, blue: 0.105)
                        .opacity(editing ? max(0.5, preset.overlayBackgroundOpacity) : preset.overlayBackgroundOpacity))
            }
        }
        .overlay {
            if editing || preset.overlayBackgroundOpacity > 0 {
                RoundedRectangle(cornerRadius: isCard ? 17 : 14)
                    .strokeBorder(editing ? Color.accentColor : .white.opacity(preset.overlayBackgroundOpacity * 0.14),
                                  style: StrokeStyle(lineWidth: 1, dash: editing ? [4, 4] : []))
            }
        }
        .padding(3)
    }
}

extension TextColor {
    var swiftUIColor: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

extension LyricFont {
    var design: Font.Design {
        switch self {
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

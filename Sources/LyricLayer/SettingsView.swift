import AppKit
import LyricLayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LayerSettingsView: View {
    private enum Tab { case layouts, rules, pageColors, spotify }

    @ObservedObject var model: AppModel
    let reposition: (UUID) -> Void
    let openReader: () -> Void
    @State private var tab: Tab
    @State private var selectedPresetID: UUID?
    @State private var rulePresetID: UUID?
    @State private var importError: String?

    init(model: AppModel, reposition: @escaping (UUID) -> Void, openReader: @escaping () -> Void) {
        self.model = model
        self.reposition = reposition
        self.openReader = openReader
        _tab = State(initialValue: model.connection == .ready ? .layouts : .spotify)
    }

    var body: some View {
        TabView(selection: $tab) {
            layouts.tabItem { Label("Layouts", systemImage: "rectangle.on.rectangle") }.tag(Tab.layouts)
            rules.tabItem { Label("App Rules", systemImage: "square.grid.2x2") }.tag(Tab.rules)
            PageColorsView(model: model)
                .tabItem { Label("Page Colors", systemImage: "paintpalette") }.tag(Tab.pageColors)
            playback.tabItem { Label("Spotify", systemImage: "music.note") }.tag(Tab.spotify)
        }
        .padding(.top, 5)
        .frame(minWidth: 490, minHeight: 420)
        .alert("Couldn’t import lyrics", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }

    private var layouts: some View {
        Form {
            Section {
                Picker("Preset", selection: $selectedPresetID) {
                    Text("Default").tag(UUID?.none)
                    ForEach(model.preferences.presets) { preset in
                        Text(preset.name).tag(Optional(preset.id))
                    }
                }
                HStack {
                    Button("New Preset", action: addPreset)
                    if let id = selectedPresetID, id != model.preferences.presets.first?.id {
                        Button("Delete Preset", role: .destructive) {
                            model.preferences.removePreset(id)
                            selectedPresetID = nil
                        }
                    }
                }
            }
            if let preset = selectedPreset {
                Section("Appearance") {
                    TextField("Name", text: presetBinding(preset, \.name))
                    Picker("Layout", selection: presetBinding(preset, \.style)) {
                        ForEach(LayoutStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if preset.style != .hidden {
                        Picker("Font", selection: presetBinding(preset, \.font)) {
                            ForEach(LyricFont.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Slider(value: presetBinding(preset, \.fontSize), in: 12...34, step: 1) {
                            Text("Text Size")
                        } minimumValueLabel: {
                            Text("12")
                        } maximumValueLabel: {
                            Text("34")
                        }
                        Slider(value: presetBinding(preset, \.width), in: 220...900, step: 10) {
                            Text("Width")
                        } minimumValueLabel: {
                            Text("220")
                        } maximumValueLabel: {
                            Text("900")
                        }
                        Toggle("Match Foreground App Colors", isOn: Binding(
                            get: { selectedPreset?.usesAutomaticColors ?? preset.usesAutomaticColors },
                            set: { presetBinding(preset, \.automaticColors).wrappedValue = $0 }
                        ))
                        if preset.usesAutomaticColors {
                            LabeledContent(model.foregroundName ?? "App Palette") {
                                HStack(spacing: 5) {
                                    paletteSwatch(model.foregroundPalette.foreground)
                                    paletteSwatch(model.foregroundPalette.secondary)
                                }
                                .accessibilityHidden(true)
                            }
                            LabeledContent("Background", value: "Transparent")
                        } else {
                            ColorPicker("Text Color", selection: textColorBinding(for: preset), supportsOpacity: false)
                            Slider(value: presetBinding(preset, \.backgroundOpacity), in: 0...1, step: 0.01) {
                                Text("Background Opacity")
                            }
                        }
                        Button("Reposition Overlay…") { reposition(preset.id) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var rules: some View {
        Form {
            Section {
                Picker("Apply preset", selection: $rulePresetID) {
                    Text("Default").tag(UUID?.none)
                    ForEach(model.preferences.presets) { Text($0.name).tag(Optional($0.id)) }
                }
                if let bundleID = model.foregroundID, let name = model.foregroundName {
                    Button("Assign to \(name)") { setRule(app: name, bundleID: bundleID) }
                }
                Button("Choose Application…", action: chooseApplication)
            } footer: {
                Text("Auto uses the active app’s preset. A manual menu-bar selection stays in effect until you choose Auto again.")
            }
            Section("Assigned Apps") {
                if model.preferences.appRules.isEmpty {
                    Text("No app rules yet.").foregroundStyle(.secondary)
                }
                ForEach(sortedRuleIDs, id: \.self) { id in
                    if let rule = model.preferences.appRules[id] {
                        HStack {
                            Picker(rule.name, selection: ruleBinding(id: id, rule: rule)) {
                                ForEach(model.preferences.presets) { Text($0.name).tag($0.id) }
                            }
                            Button(role: .destructive) { model.preferences.appRules.removeValue(forKey: id) } label: {
                                Image(systemName: "minus.circle").accessibilityLabel("Remove \(rule.name)")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var playback: some View {
        Form {
            Section("Connection") {
                Text(model.connection.title)
                if model.connection == .denied {
                    Text("Enable access under Privacy & Security → Automation, then try connecting again.")
                        .foregroundStyle(.secondary)
                    Button("Open Automation Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                if model.connection != .ready {
                    Button(model.connection == .denied ? "Retry Connection" : "Connect Spotify") {
                        model.connectSpotify()
                    }
                    .disabled(model.connection == .connecting)
                }
            }

            Section {
                if let track = model.track {
                    LabeledContent("Track", value: track.title)
                    Text(model.lyricState.title).foregroundStyle(.secondary)
                    let adjustment = model.preferences.lyricAdjustments[track.id, default: 0]
                    Stepper(value: Binding(
                        get: { model.preferences.lyricAdjustments[track.id, default: 0] },
                        set: { model.setAdjustment($0, for: track.id) }
                    ), in: -10...10, step: 0.1) {
                        Text(adjustment == 0 ? "Timing: original" : "Timing: \(abs(adjustment).formatted(.number.precision(.fractionLength(1)))) s \(adjustment > 0 ? "earlier" : "later")")
                    }
                    if adjustment != 0 {
                        Button("Reset Timing") { model.setAdjustment(0, for: track.id) }
                    }
                    Button("Import LRC…") { importLRC(trackID: track.id) }
                    if model.preferences.importedLyrics[track.id] != nil {
                        Button("Use Online Lyrics", action: model.removeImport)
                    }
                    if model.lyricState.plainText != nil {
                        Button("Open Lyrics Reader", action: openReader)
                    }
                    if model.lyricState.canRetry {
                        Button("Retry Lyrics Lookup", action: model.retryLyrics)
                    }
                } else {
                    Text("Play a track in Spotify.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Lyrics")
            } footer: {
                Text("Automatic lookup sends the track title, artist, album, and duration to LRCLIB. Imported LRC files are stored on this Mac.")
            }
        }
        .formStyle(.grouped)
    }

    private var selectedPreset: Preset? {
        model.preferences.presets.first { $0.id == selectedPresetID } ?? model.preferences.presets.first
    }

    private var sortedRuleIDs: [String] {
        model.preferences.appRules.keys.sorted {
            let first = model.preferences.appRules[$0]?.name ?? $0
            let second = model.preferences.appRules[$1]?.name ?? $1
            return first.localizedStandardCompare(second) == .orderedAscending
        }
    }

    private func presetBinding<Value>(_ preset: Preset, _ keyPath: WritableKeyPath<Preset, Value>) -> Binding<Value> {
        Binding {
            model.preferences.presets.first { $0.id == preset.id }?[keyPath: keyPath] ?? preset[keyPath: keyPath]
        } set: { value in
            guard let index = model.preferences.presets.firstIndex(where: { $0.id == preset.id }) else { return }
            model.preferences.presets[index][keyPath: keyPath] = value
        }
    }

    private func textColorBinding(for preset: Preset) -> Binding<Color> {
        let color = presetBinding(preset, \.textColor)
        return Binding {
            let current = color.wrappedValue
            return Color(red: current.red, green: current.green, blue: current.blue)
        } set: { selection in
            guard let converted = NSColor(selection).usingColorSpace(.sRGB) else { return }
            color.wrappedValue = TextColor(red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent)
        }
    }

    private func paletteSwatch(_ color: TextColor) -> some View {
        Circle()
            .fill(color.swiftUIColor)
            .overlay { Circle().strokeBorder(.primary.opacity(0.25)) }
            .frame(width: 14, height: 14)
    }

    private func ruleBinding(id: String, rule: AppRule) -> Binding<UUID> {
        Binding {
            model.preferences.appRules[id]?.presetID ?? rule.presetID
        } set: { presetID in
            model.preferences.appRules[id] = AppRule(name: rule.name, presetID: presetID)
        }
    }

    private func addPreset() {
        let preset = Preset(name: "New Preset", style: .card)
        model.preferences.presets.append(preset)
        selectedPresetID = preset.id
    }

    private func setRule(app: String, bundleID: String) {
        guard let presetID = model.preferences.presets.first(where: { $0.id == rulePresetID })?.id
            ?? model.preferences.presets.first?.id else { return }
        model.preferences.appRules[bundleID] = AppRule(name: app, presetID: presetID)
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Assign"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        setRule(app: name, bundleID: id)
    }

    private func importLRC(trackID: String) {
        let panel = NSOpenPanel()
        panel.message = "Choose a local LRC file for the current track."
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 256_000 else { throw AppModel.ImportError.invalidLyrics }
            let data = try Data(contentsOf: url)
            guard data.count <= 256_000,
                  let lyrics = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                throw AppModel.ImportError.invalidLyrics
            }
            try model.importLyrics(lyrics, for: trackID)
        } catch {
            importError = error.localizedDescription
        }
    }
}

struct LyricsReaderView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let track = model.track {
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.title2.weight(.semibold))
                    Text(track.artist).foregroundStyle(.secondary)
                }
            }
            if let lyrics = model.lyricState.plainText {
                ScrollView {
                    Text(lyrics)
                        .font(.system(.body, design: .serif))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(model.track?.id)
            } else {
                Text(model.lyricState.title).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(22)
        .frame(minWidth: 340, minHeight: 280, alignment: .topLeading)
    }
}

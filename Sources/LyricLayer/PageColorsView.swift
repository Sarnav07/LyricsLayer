import AppKit
import LyricLayerCore
import SwiftUI

struct PageColorsView: View {
    @ObservedObject var model: AppModel
    @State private var target: ColorTarget?
    @State private var selectedID: UUID?
    @State private var address = ""
    @State private var name = ""
    @State private var color = TextColor()

    private var selectedRule: PageColorRule? {
        target.flatMap { model.pageColors.rules[$0.id] }
    }

    private var targets: [ColorTarget] {
        var values = model.pageColors.rules.mapValues(\.target)
        if let target { values[target.id] = target }
        return values.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Form {
            Section("Page or App") {
                Picker("Edit colors for", selection: Binding(
                    get: { target?.id },
                    set: { id in selectTarget(targets.first { $0.id == id }) }
                )) {
                    Text("Select a page or app").tag(String?.none)
                    ForEach(targets) { item in
                        Text(item.name).tag(Optional(item.id))
                    }
                }

                HStack {
                    Button("Use Current Page") { selectTarget(model.foregroundPage) }
                        .disabled(model.foregroundPage == nil)
                    Button("Use Current App") { selectTarget(model.foregroundAppTarget) }
                        .disabled(model.foregroundAppTarget == nil)
                }

                HStack {
                    TextField("Page URL", text: $address, prompt: Text("https://example.com/page"))
                        .onSubmit(addPage)
                    Button("Add Page", action: addPage)
                        .disabled(ColorTarget.page(address) == nil)
                }
            }

            if let target {
                Section {
                    Picker("Default Lyric Color", selection: Binding(
                        get: { selectedRule?.defaultID },
                        set: { id in updateRule(for: target) { $0.defaultID = id } }
                    )) {
                        Text("Use App or Layout Color").tag(UUID?.none)
                        ForEach(selectedRule?.choices ?? []) { choice in
                            Text(choice.name).tag(Optional(choice.id))
                        }
                    }

                    Picker("Edit Color", selection: Binding(
                        get: { selectedID },
                        set: { id in selectChoice(id) }
                    )) {
                        Text("New Color").tag(UUID?.none)
                        ForEach(selectedRule?.choices ?? []) { choice in
                            Text(choice.name).tag(Optional(choice.id))
                        }
                    }

                    TextField("Name", text: $name, prompt: Text("Warm Amber"))
                    ColorPicker("Lyric Color", selection: Binding(
                        get: { color.swiftUIColor },
                        set: { selection in
                            guard let rgb = NSColor(selection).usingColorSpace(.sRGB) else { return }
                            color = TextColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
                        }
                    ), supportsOpacity: false)

                    HStack {
                        Button("Save As") { saveAs(for: target) }
                            .disabled(trimmedName.isEmpty)
                        if selectedID != nil {
                            Button("Save Changes") { saveChanges(for: target) }
                                .disabled(trimmedName.isEmpty)
                            Button("Delete Color", role: .destructive) { deleteChoice(for: target) }
                        }
                    }
                } header: {
                    Text("Saved Colors")
                } footer: {
                    Text("Save As adds another color. Choose the one to apply automatically under Default Lyric Color.")
                }
            }

            Section {
                ForEach(SupportedBrowser.allCases) { browser in
                    Toggle("Read Current Page in \(browser.name)", isOn: Binding(
                        get: { model.pageColors.enabledBrowsers.contains(browser.id) },
                        set: { model.setBrowserAccess(browser, allowed: $0) }
                    ))
                    if model.browserAccessDenied.contains(browser.id) {
                        Button("Retry \(browser.name) Access") { model.setBrowserAccess(browser, allowed: true) }
                        Text("Allow \(browser.name) under System Settings → Privacy & Security → Automation.")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Browser Page Detection")
            } footer: {
                Text("Switch to the browser to grant Automation access. Rules use the page’s address and path. Query strings and fragments are ignored.")
            }
        }
        .formStyle(.grouped)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func addPage() {
        guard let page = ColorTarget.page(address) else { return }
        selectTarget(page)
        address = ""
    }

    private func selectTarget(_ value: ColorTarget?) {
        target = value
        selectChoice(selectedRule?.defaultID)
    }

    private func selectChoice(_ id: UUID?) {
        selectedID = id
        let choice = selectedRule?.choices.first(where: { $0.id == id })
        name = choice?.name ?? ""
        color = choice?.color ?? model.activePageColor?.color ?? model.foregroundPalette.foreground
    }

    private func updateRule(for target: ColorTarget, _ edit: (inout PageColorRule) -> Void) {
        var rule = model.pageColors.rules[target.id] ?? PageColorRule(target: target)
        edit(&rule)
        if rule.choices.isEmpty {
            model.pageColors.rules.removeValue(forKey: target.id)
        } else {
            model.pageColors.rules[target.id] = rule
        }
    }

    private func saveAs(for target: ColorTarget) {
        guard !trimmedName.isEmpty else { return }
        updateRule(for: target) { rule in
            selectedID = rule.saveAs(name: trimmedName, color: color)
        }
    }

    private func saveChanges(for target: ColorTarget) {
        guard let id = selectedID, !trimmedName.isEmpty else { return }
        updateRule(for: target) { rule in
            guard let index = rule.choices.firstIndex(where: { $0.id == id }) else { return }
            rule.choices[index].name = trimmedName
            rule.choices[index].color = color
        }
        name = trimmedName
    }

    private func deleteChoice(for target: ColorTarget) {
        guard let id = selectedID else { return }
        updateRule(for: target) { $0.delete(id) }
        selectChoice(selectedRule?.defaultID)
    }
}

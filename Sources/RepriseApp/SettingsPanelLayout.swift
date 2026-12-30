import AppKit
import RepriseCore
import SwiftUI

/// Layouts, drag zones and learning for the active workspace.
@MainActor
struct SettingsLayoutTab: View {
    let model: SettingsModel
    /// Nil follows the display the user came from.
    @State private var chosen: String?

    /// The picker's value for a display that follows the workspace.
    private static let follows = -1

    var body: some View {
        let token = model.token
        let project = model.desktop.active
        let name = ConfigurationReview.quotedName(project.name)
        Form {
            layouts(project, token, name: name)
            if !project.options.saved.isEmpty { saved(project, token) }
            drag(project, token, name: name)
            learning(project, token, name: name)
        }
        .formStyle(.grouped)
        .onAppear { model.refresh() }
    }

    private var screens: [NSScreen] { NSScreen.screens.filter { $0.repriseKey != nil } }

    private var screen: NSScreen? {
        screens.first { $0.repriseKey == chosen } ?? screens.first { $0.repriseKey == model.screen?.repriseKey }
            ?? screens.first
    }

    // MARK: Layouts

    private func layouts(_ project: ProjectBook.Project, _ token: SettingsModel.Token, name: String) -> some View {
        let id = project.id
        let options = project.options
        let key = screen?.repriseKey
        let own = key.flatMap { options.byDisplay[$0] }
        let standard = options.custom ?? ZoneTemplate.preset(project.layout)
        let defaults = AppDelegate.layoutChoices(options, selected: standard)
        let local = AppDelegate.layoutChoices(options, selected: own)
        return Section {
            Picker("Standard för arbetsytan", selection: Binding(
                get: { defaults.firstIndex(of: standard) ?? 0 },
                set: { index in
                    guard defaults[index] != standard else { return }
                    model.run(token) {
                        try $0.setDefaultLayout(defaults[index], for: id)
                        $0.inform(own == nil ? "Standard · " + defaults[index].name
                            : "Standard ändrad. Skärmen har en egen layout.", .done)
                    }
                })) { rows(defaults) }
            if screens.count > 1 {
                Picker("Skärm", selection: Binding(get: { key }, set: { chosen = $0 })) {
                    ForEach(screens, id: \.repriseKey) { Text($0.localizedName).tag($0.repriseKey) }
                }
            }
            if let screen, let key {
                Picker("Endast på \(screen.localizedName)", selection: Binding(
                    get: { own.flatMap(local.firstIndex) ?? Self.follows },
                    set: { index in
                        let template = index == Self.follows ? nil : local[index]
                        guard template != own else { return }
                        model.run(token) { try $0.setDisplayLayout(template, display: key, for: id) }
                    })) {
                    Text("Följ arbetsytans standard").tag(Self.follows)
                    Divider()
                    rows(local)
                }
            } else {
                Text("Skärmen kunde inte identifieras.").foregroundStyle(.secondary)
            }
            HStack {
                Button("Anpassa zoner…") {
                    model.run(token) {
                        try $0.editLayout(project.template(for: key), for: id, key: key,
                                          displayName: key == nil ? nil : screen?.localizedName, displayOnly: own != nil)
                    }
                }
                Button("Skriv en layout…") {
                    model.leave { $0.recall(initial: "Spara layout ") }
                }
                .help("Stänger inställningarna. Skriv till exempel Spara layout 26/37/37 som Fördelning, eller Spara layout här för en enda skärm.")
                Spacer()
                if !options.byDisplay.isEmpty {
                    Button("Rensa alla skärmars layouter…") {
                        model.run(token) { try $0.clearDisplayLayouts(for: id) }
                    }
                }
            }
        } header: {
            Text("Layout för \(name)")
        } footer: {
            Text("Allt på den här fliken gäller den aktiva arbetsytan. Inga fönster flyttas när du ändrar här.")
                .foregroundStyle(.secondary)
        }
    }

    private func rows(_ templates: [ZoneTemplate]) -> some View {
        ForEach(Array(templates.enumerated()), id: \.offset) { index, template in
            Text(template.name).tag(index)
        }
    }

    private func saved(_ project: ProjectBook.Project, _ token: SettingsModel.Token) -> some View {
        Section("Sparade layouter") {
            ForEach(Array(project.options.saved.enumerated()), id: \.offset) { _, template in
                LabeledContent {
                    Button("Ta bort…") { model.run(token) { try $0.forgetLayout(template, for: project.id) } }
                        .accessibilityLabel("Ta bort layouten \(template.name)")
                } label: {
                    Text(template.name)
                    Text(AppDelegate.summary(of: template))
                }
            }
        }
    }

    // MARK: Drag zones

    private func drag(_ project: ProjectBook.Project, _ token: SettingsModel.Token, name: String) -> some View {
        let selection = SettingsZoneSelection(model.desktop)
        return Section("Zoner vid dragning") {
            Picker(selection: Binding(get: { selection.modifier }, set: { value in
                guard value != selection.modifier else { return }
                model.run(token) {
                    $0.drag.cancel()
                    try selection.apply(value, to: $0.desktop)
                }
            })) {
                ForEach(ZoneModifier.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Tangent vid dragning")
                Text(selection.modifier.guidance)
            }
        }
    }

    // MARK: Learning

    private func learning(_ project: ProjectBook.Project, _ token: SettingsModel.Token, name: String) -> some View {
        let entries = project.options.history.entries
        let display = screen?.repriseKey.flatMap(UUID.init(uuidString:))
        return Section("Layoutförslag") {
            Toggle(isOn: Binding(get: { project.options.learning },
                                 set: { value in model.run(token) { try $0.setLearning(value) } })) {
                Text("Lär av mina justeringar")
                Text("Efter tre liknande besök visas ett förslag i menyn.")
            }
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                LabeledContent(LearningReview.title(entry, number: index + 1, display: display)) {
                    Button("Granska…") {
                        model.run(token) { try $0.reviewLearning(entry, number: index + 1, display: display) }
                    }
                }
            }
            if !entries.isEmpty {
                Button("Radera all historik…") { model.run(token) { try $0.clearLearning() } }
            }
        }
    }
}

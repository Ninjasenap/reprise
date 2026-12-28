import RepriseCore
import SwiftUI

/// The workspace state behind a visible choice. A stale choice must never be saved.
@MainActor
struct SettingsZoneSelection {
    let id: UUID
    let visit: UUID
    let revision: Int64
    let modifier: ZoneModifier
    let name: String

    init(_ desktop: Desktop) {
        id = desktop.active.id
        visit = desktop.visit
        revision = desktop.revision
        modifier = desktop.active.options.dragModifier
        name = desktop.active.name
    }

    func apply(_ value: ZoneModifier, to desktop: Desktop) throws {
        try requireCurrent(desktop)
        try desktop.confirmCatalogue()
        try requireCurrent(desktop)
        guard value != modifier else { return }
        try desktop.configure(id) { $0.dragModifier = value }
    }

    private func requireCurrent(_ desktop: Desktop) throws {
        guard desktop.active.id == id, desktop.visit == visit,
              desktop.revision == revision,
              desktop.active.options.dragModifier == modifier
        else { throw Desktop.Problem.changed }
    }
}

@MainActor
struct SettingsZoneTab: View {
    private let owner: AppDelegate
    @State private var selection: SettingsZoneSelection
    @State private var status: String?

    init(owner: AppDelegate) {
        self.owner = owner
        _selection = State(initialValue: SettingsZoneSelection(owner.desktop))
    }

    var body: some View {
        Form {
            Section {
                Picker("Tangent vid dragning", selection: choice) {
                    ForEach(ZoneModifier.allCases, id: \.self) { value in
                        Text(value.label).tag(value)
                    }
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("Zoner vid dragning")
            } footer: {
                Text(verbatim: scopeNote)
                    .foregroundStyle(.secondary)
            }
            Section("Så gör du") {
                Text(selection.modifier.guidance)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let status {
                Section("Status") {
                    Text(status)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // Another tab may have added, removed or switched workspaces.
            status = nil
            selection = SettingsZoneSelection(owner.desktop)
        }
    }

    private var scopeNote: String {
        let name = ConfigurationReview.quotedName(selection.name)
        return "Gäller bara den aktiva arbetsytan \(name). Ditt val sparas direkt."
    }

    private var choice: Binding<ZoneModifier> {
        Binding(get: { selection.modifier }, set: { choose($0) })
    }

    private func choose(_ value: ZoneModifier) {
        guard value != selection.modifier else { return }
        // Always show the actual state afterwards, even when saving fails.
        defer { selection = SettingsZoneSelection(owner.desktop) }
        // The settings panel itself sets owner.modal, so only opening blocks a change.
        guard !owner.opening else {
            status = "Ditt val sparades inte eftersom en arbetsyta öppnas. Försök igen strax."
            return
        }
        owner.drag.cancel()
        do {
            try selection.apply(value, to: owner.desktop)
            owner.updateLabel()
            status = "Ditt val har sparats för den aktiva arbetsytan."
        } catch {
            status = "Ditt val kunde inte sparas. Kontrollera arbetsytan och försök igen."
        }
    }
}

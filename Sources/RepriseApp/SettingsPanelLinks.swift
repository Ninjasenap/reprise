import AppKit
import SwiftUI

/// How windows are linked to workspaces, and which links are saved.
@MainActor
struct SettingsLinksTab: View {
    let model: SettingsModel
    @State private var links: [AppDelegate.SavedLink] = []
    @State private var unreadable = false

    var body: some View {
        let token = model.token
        let owner = model.owner
        let automatic = model.desktop.linksAutomatically
        Form {
            Section("Koppling") {
                toggle("Koppla fönster automatiskt",
                       "Ett fönster som du tar fram och använder en kort stund kopplas till arbetsytan. När du byter arbetsyta minimeras alla fönster som inte hör till nästa.",
                       isOn: automatic, token) { $0.setLinksAutomatically($1) }
                toggle("Koppla loss fönster som minimeras",
                       automatic ? "Gäller bara arbetsytan du är på. Ta fram fönstret där igen för att koppla det, med samma zon."
                           : "Kräver att fönster kopplas automatiskt.",
                       isOn: owner.minimizedLinks.enabled, token) { $0.setUnlinksMinimized($1) }
                    .disabled(!automatic)
                toggle("Öppna kopplade appar vid byte",
                       "Stängda appar med en sparad koppling öppnas när du byter till arbetsytan, men inte när Reprise startar.",
                       isOn: ResumeService.shared.enabled, token) { ResumeService.shared.setEnabled($1) }
                toggle("Föreslå arbetsyta när jag byter app",
                       automatic ? "Används inte medan fönster kopplas automatiskt."
                           : "Förslaget visas i menyn. Reprise byter aldrig själv.",
                       isOn: owner.contextSuggestions.enabled, token) { $0.contextSuggestions.setEnabled($1) }
                    .disabled(automatic)
                HStack {
                    Button("Så fungerar kopplingar…") {
                        explain("Sparade fönsterkopplingar", AppDelegate.restoreLimits, token)
                    }
                    Button("Så fungerar förslag…") {
                        explain("Förslag på arbetsyta", AppDelegate.contextSuggestionLimits, token)
                    }
                }
            }
            Section("Sparade fönsterkopplingar") {
                if unreadable {
                    Label("Kopplingarna kunde inte läsas säkert.", systemImage: "exclamationmark.triangle.fill")
                } else if links.isEmpty {
                    Text("Inga sparade kopplingar").foregroundStyle(.secondary)
                }
                ForEach(links) { row($0, token) }
            }
            Section("Felsökning") {
                HStack {
                    Button("Automatisk koppling, utfall…") { model.run(token) { $0.showLinkLog() } }
                    if let report = model.desktop.lastSwitch {
                        Button(report.menuTitle) { model.run(token) { $0.showLastSwitch() } }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            model.refresh()
            load()
        }
        .onChange(of: model.pass) { load() }
    }

    private func toggle(_ title: String, _ detail: String, isOn: Bool, _ token: SettingsModel.Token,
                        set: @escaping (AppDelegate, Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { value in model.run(token) { set($0, value) } })) {
            Text(title)
            Text(detail)
        }
    }

    private func row(_ link: AppDelegate.SavedLink, _ token: SettingsModel.Token) -> some View {
        let entry = AppIcons.shared.entry(for: link.bundleID)
        let app = entry?.name ?? link.bundleID
        return LabeledContent {
            if link.excluded {
                Button("Tillåt igen") { model.run(token) { try $0.allowSavedLink(link, app: app) } }
                    .help("Du har kopplat loss appen här, så den öppnas eller återkopplas inte av sig själv.")
                    .accessibilityLabel("Tillåt \(app) på \(link.name) igen")
            } else {
                Button("Glöm…") { model.run(token) { try $0.forgetSavedLink(link, app: app) } }
                    .accessibilityLabel("Glöm \(app) på \(link.name)")
            }
        } label: {
            Label {
                Text(app)
                Text(link.name + (link.excluded ? " · Losskopplad" : link.zone.map { " · Zon \($0)" } ?? ""))
            } icon: {
                if let icon = entry?.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22) }
                else { Image(systemName: "app.dashed") }
            }
        }
    }

    private func explain(_ title: String, _ text: String, _ token: SettingsModel.Token) {
        model.run(token) { _ = $0.prompt(title, message: text, button: "OK") }
    }

    private func load() {
        do {
            links = AppDelegate.savedLinks(try RestoreService.shared.store.load(), projects: model.desktop.book.projects)
            unreadable = false
        } catch {
            links = []
            unreadable = true
        }
    }
}

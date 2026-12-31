import AppKit
import RepriseMac
import SwiftUI

/// How windows are linked to workspaces, and which links are saved.
@MainActor
struct SettingsLinksTab: View {
    let model: SettingsModel
    /// Tests give a list in a folder of their own, and replace what would reach the screen.
    var store: DurableStore = RestoreService.shared.store
    var repair: SavedFileRepair?
    @State private var links: [AppDelegate.SavedLink] = []
    /// Why the saved links could not be read. Nothing when they were.
    @State private var trouble: ProjectStore.StartProblem?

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
                if let trouble {
                    unreadable(trouble)
                } else if links.isEmpty {
                    Text("Inga sparade kopplingar").foregroundStyle(.secondary)
                }
                let duplicateNames = duplicateDisplayNames()
                ForEach(links) { row($0, duplicateNames: duplicateNames, token) }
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

    private func duplicateDisplayNames() -> Set<String> {
        var keysByName: [String: Set<AppKey>] = [:]
        for link in links where !link.ambiguousLegacy {
            let name = AppIcons.shared.entry(for: link.key)?.name ?? link.bundleID
            keysByName[name, default: []].insert(link.key)
        }
        return Set(keysByName.filter { $0.value.count > 1 }.keys)
    }

    private func row(_ link: AppDelegate.SavedLink, duplicateNames: Set<String>,
                     _ token: SettingsModel.Token) -> some View {
        let entry = link.ambiguousLegacy ? nil : AppIcons.shared.entry(for: link.key)
        let app = entry?.name ?? link.bundleID
        let locationNote = duplicateNames.contains(app) && !link.key.isLegacy ? " · \(link.key.location)" : ""
        let targetName = locationNote.isEmpty ? app : "\(app) (\(link.key.location))"
        return LabeledContent {
            if link.excluded {
                Button("Tillåt igen") { model.run(token) { try $0.allowSavedLink(link, app: targetName) } }
                    .help("Du har kopplat loss appen här, så den öppnas eller återkopplas inte av sig själv.")
                    .accessibilityLabel("Tillåt \(targetName) på \(link.name) igen")
            } else {
                Button("Glöm…") { model.run(token) { try $0.forgetSavedLink(link, app: targetName) } }
                    .accessibilityLabel("Glöm \(targetName) på \(link.name)")
            }
        } label: {
            Label {
                Text(app)
                if link.ambiguousLegacy {
                    Text(link.name + " · Oklar äldre koppling · Glöm och koppla om appen")
                } else {
                    Text(link.name + locationNote
                        + (link.excluded ? " · Losskopplad" : link.zone.map { " · Zon \($0)" } ?? ""))
                }
            } icon: {
                if link.ambiguousLegacy { Image(systemName: "exclamationmark.triangle") }
                else if let icon = entry?.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22) }
                else { Image(systemName: "app.dashed") }
            }
        }
    }

    private func explain(_ title: String, _ text: String, _ token: SettingsModel.Token) {
        model.run(token) { _ = $0.prompt(title, message: text, button: "OK") }
    }

    /// Says why, and offers what can help: reading again, the folder, and starting over where the list is at fault.
    private func unreadable(_ problem: ProjectStore.StartProblem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(SavedFileTrouble.message(problem, for: .links), systemImage: "exclamationmark.triangle.fill")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(SavedFileTrouble.retryButton) { load() }
                Button(SavedFileTrouble.showButton) { (repair ?? .live(model.owner)).show(store.location) }
                if SavedFileTrouble.canStartOver(problem) {
                    Button(SavedFileTrouble.startOverButton(.links)) { startOver() }
                }
            }
        }
    }

    private func startOver() {
        let outcome = (repair ?? .live(model.owner)).startOver(.links) { try store.setAside() }
        if case .moved(let folder) = outcome { model.report(SavedFileTrouble.moved(to: folder, .links)) }
        load()
    }

    private func load() {
        do {
            links = AppDelegate.savedLinks(try store.load(), projects: model.desktop.book.projects)
            trouble = nil
        } catch {
            links = []
            trouble = store.problem()
        }
    }
}

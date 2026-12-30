#if DEBUG
import AppKit
import RepriseCore
@testable import RepriseApp
import Testing

/// Uses a synthetic catalogue in a temporary directory. No panel or dialog is shown.
@MainActor
struct SettingsModelTests {
    private func withModel(_ test: @MainActor (AppDelegate, SettingsModel, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let app = try AppDelegate(testing: Desktop(directory: root))
        try test(app, SettingsModel(owner: app, screen: nil), root)
        withExtendedLifetime(app) {}
    }

    /// Every title, with the path of submenus that leads to it.
    private func titles(_ menu: NSMenu, _ path: String = "") -> [String] {
        menu.items.filter { !$0.isSeparatorItem }.flatMap { item in
            [path + item.title] + (item.submenu.map { titles($0, path + item.title + " › ") } ?? [])
        }
    }

    @Test func theMenuHoldsCommandsAndNoLastingChoices() throws {
        try withModel { app, _, _ in
            let id = app.desktop.active.id
            try app.desktop.configure(id) { $0.saved = [try ZoneTemplate(name: "Skrivrum", widths: [40, 60], rows: 1)] }
            let menu = NSMenu()
            app.fillMenu(menu)
            let all = titles(menu)
            for kept in ["Visa Krans", "Sök arbetsyta…", "Koppla eller lossa fönster", "Fönster här", "Placera fönster",
                         "Mer", "Inställningar…", "Kortkommandon och hjälp…", "Avsluta Reprise"] {
                #expect(menu.items.contains { $0.title.hasPrefix(kept) }, "\(kept)")
            }
            for project in app.desktop.book.projects { #expect(menu.items.contains { $0.title == project.name }) }
            for moved in ["automatiskt", "minimeras", "Öppna kopplade appar", "Sparade fönsterkopplingar", "Låt AI styra",
                          "Föreslå arbetsyta", "Byt namn", "Ta bort", "Ny arbetsyta", "Standard för", "Endast på",
                          "Anpassa zoner", "Zoner vid dragning ·", "Hög kontrast", "Lär av", "Konfigurera med AI",
                          "Projektets resurser…", "Arbetsytans resurser…", "utfall"] {
                #expect(!all.contains { $0.contains(moved) }, "\(moved)")
            }
            // Beyond the workspaces, the top level stays short: nine rows and one that asks for window control.
            #expect(menu.items.filter { !$0.isSeparatorItem }.count <= app.desktop.book.projects.count + 10)
            #expect(menu.items.filter { $0.submenu != nil }.map(\.title) == ["Fönster här", "Placera fönster", "Mer"])
        }
    }

    /// The menu was regrouped. Every command it had is still in it, at most one submenu further in.
    @Test func noCommandLeftTheMenuWhenItWasRegrouped() throws {
        try withModel { app, _, _ in
            let menu = NSMenu()
            app.fillMenu(menu)
            let all = titles(menu)
            for row in ["Fönster här › Dela mellan arbetsytor", "Fönster här › Flytta kopplat fönster till…",
                        "Fönster här › Växla fönster på arbetsytan", "Placera fönster › Välj zon…",
                        "Placera fönster › Ordna kopplade fönster", "Placera fönster › Fönsterlägen",
                        "Placera fönster › Fönsterlägen › Spara…", "Placera fönster › Fönsterlägen › Återställ…",
                        "Placera fönster › Fönsterlägen › Glöm…", "Placera fönster › Ångra placering",
                        "Mer › Granska arbetsyta i Krans…", "Mer › Öppna arbetsytans eget Edge-fönster",
                        "Mer › Återkoppla Edge-fönstret…", "Mer › Nytt Word-dokument…",
                        "Mer › Återkoppla öppet Word-dokument…", "Mer › Planera fönster med AI",
                        "Mer › Planera fönster med AI › Välj främsta fönstret",
                        "Mer › Planera fönster med AI › Arbetsytor som delas",
                        "Mer › Planera fönster med AI › Kopiera underlag",
                        "Mer › Planera fönster med AI › Klistra in plan…",
                        "Mer › Planera fönster med AI › Dela med lokal MCP-klient…",
                        "Mer › Planera fönster med AI › Hämta förslag",
                        "Mer › Planera fönster med AI › Återkalla MCP-delning",
                        "Mer › Planera fönster med AI › Rensa valda fönster",
                        "Mer › Visa alla dolda fönster", "Mer › Om Reprise"] {
                #expect(all.contains { $0.hasPrefix(row) }, "\(row)")
            }
            // Neither of these is at the top level any more, and nothing is in the menu twice.
            for moved in ["Om Reprise", "Planera fönster med AI", "Visa alla dolda fönster"] {
                #expect(!menu.items.contains { $0.title.hasPrefix(moved) }, "\(moved)")
                #expect(all.filter { $0.hasSuffix(moved) }.count == 1, "\(moved)")
            }
        }
    }

    @Test func aCommandReleasesTheDialogLockOnlyWhileItRuns() throws {
        try withModel { app, model, root in
            let id = app.desktop.active.id
            app.modal = true
            var seen = true
            model.run(model.token) { owner in
                seen = owner.modal
                try owner.setDefaultLayout(.preset(.halves), for: id)
            }
            #expect(!seen && app.modal)
            let stored = try Desktop(directory: root).active
            #expect(stored.layout == .halves)
        }
    }

    @Test func aStaleChoiceChangesNothingAndSaysSo() throws {
        try withModel { app, model, _ in
            let stale = model.token
            let id = app.desktop.active.id
            try app.desktop.configure(id) { $0.highContrast = true }
            let (book, pass) = (app.desktop.book, model.pass)
            var ran = false
            model.run(stale) { _ in ran = true }
            #expect(!ran && app.desktop.book == book)
            #expect(model.message?.contains("har ändrats") == true)
            #expect(model.kind == .failure)
            #expect(model.pass > pass)
        }
    }

    /// A refusal is no dialog on top of the settings. It stands at the foot of the window with the failure symbol.
    @Test func aMessageCarriesItsKindUntilTheNextCommand() throws {
        try withModel { _, model, _ in
            #expect(model.message == nil && model.kind == .neutral)
            model.report("Koppla loss arbetsytans fönster innan du tar bort den.", .failure)
            #expect(model.message == "Koppla loss arbetsytans fönster innan du tar bort den." && model.kind == .failure)
            model.report("Standard · Halvor", .done)
            #expect(model.kind == .done)
            model.run(model.token) { _ in }
            #expect(model.message == nil && model.kind == .neutral)
        }
    }

    @Test func everyDragKeyPersistsForTheActiveWorkspace() throws {
        try withModel { app, model, root in
            for value in [ZoneModifier.option, .shiftOption, .controlOption, .disabled, .shift] {
                let selection = SettingsZoneSelection(app.desktop)
                model.run(model.token) { try selection.apply(value, to: $0.desktop) }
                let stored = try Desktop(directory: root).active
                #expect(stored.options.dragModifier == value)
            }
        }
    }

    @Test func aDisplayLayoutOverridesAndFollowsAgain() throws {
        try withModel { app, model, _ in
            let id = app.desktop.active.id
            let key = UUID().uuidString
            model.run(model.token) { try $0.setDisplayLayout(.preset(.halves), display: key, for: id) }
            #expect(app.desktop.active.options.byDisplay == [key: .preset(.halves)])
            model.run(model.token) { try $0.setDisplayLayout(nil, display: key, for: id) }
            #expect(app.desktop.active.options.byDisplay.isEmpty)
        }
    }

    @Test func aLayoutInUseStaysListedWhenItIsNoLongerSaved() throws {
        var options = ProjectOptions.empty
        let own = try ZoneTemplate(name: "Skrivrum", widths: [40, 60], rows: 1)
        #expect(!AppDelegate.layoutChoices(options).contains(own))
        #expect(AppDelegate.layoutChoices(options, selected: own).last == own)
        options.saved = [own, .preset(.halves)]
        let choices = AppDelegate.layoutChoices(options, selected: own)
        #expect(choices.filter { $0 == own }.count == 1)
        #expect(choices.filter { $0 == .preset(.halves) }.count == 1)
    }

    @Test func leavingClosesThePanelBeforeTheCommandRuns() throws {
        try withModel { _, model, _ in
            var closed = false
            var ran = false
            model.close = { closed = true }
            model.leave { _ in ran = true }
            #expect(closed && !ran && model.followup != nil)
        }
    }
}
#endif

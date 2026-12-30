import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    private enum LayoutLimit: String, LocalizedError {
        case saved = "Du kan spara högst 12 layouter per arbetsyta. Ta bort en sparad layout och försök igen."
        case displays = "Högst 8 skärmar kan ha en egen layout. Rensa skärmarnas layouter och försök igen."
        var errorDescription: String? { rawValue }
    }

    static func quickLayout(_ id: UInt32) -> ZoneTemplate? {
        switch id {
        case 4: return ZoneTemplate.preset(.halves)
        case 5: return ZoneTemplate.preset(.focus)
        case 10: return try? ZoneTemplate(name: "Fyra kolumner", widths: [25, 25, 25, 25], rows: 1)
        case 11: return try? ZoneTemplate(name: "Sex zoner", widths: [33, 34, 33], rows: 2)
        default: return nil
        }
    }

    /// Built-in layouts first, then the workspace's own. A layout in use stays listed when it is no longer saved.
    static func layoutChoices(_ options: ProjectOptions, selected: ZoneTemplate? = nil) -> [ZoneTemplate] {
        let builtIn = [ZoneTemplate.preset(.focus), .preset(.thirds), .preset(.halves)]
            + [UInt32(10), 11].compactMap { quickLayout($0) }
        let choices = builtIn + options.saved.filter { !builtIn.contains($0) }
        guard let selected, !choices.contains(selected) else { return choices }
        return choices + [selected]
    }

    // Menu actions capture values and receive their owner. They never capture a menu or a menu item.
    /// Everything that moves windows now. Which layout applies is chosen in the settings.
    func addPlacement(to menu: NSMenu, display: NSScreen?, target: Desktop.ZoneSelection?) {
        guard let desktop else { return }
        let project = desktop.active
        let id = project.id
        let key = display?.repriseKey
        let current = project.template(for: key)

        let place = submenu("Placera fönster", in: menu)
        let picker = add("Välj zon…" + guide.suffix(14), to: place) { owner in
            guard let target, target.template == current else { throw Desktop.Problem.changed }
            try owner.showZonePicker(for: target, input: .capture())
        }
        picker.isEnabled = target != nil && !opening
        picker.toolTip = "Välj med siffror eller piltangenter. Retur placerar fönstret. Esc avbryter."
        place.addItem(.separator())
        for (index, label) in Self.zoneLabels(for: current).enumerated() {
            add("\(index + 1). \(label)", to: place) { owner in
                guard let target, target.template == current else { throw Desktop.Problem.changed }
                let note = try owner.desktop.place(target, zone: index, generation: owner.displayGeneration)
                owner.inform("Placerat i zon \(index + 1) · \(label) · " + target.display.localizedName
                    + (note.map { ". " + $0 } ?? ""), note == nil ? .done : .neutral)
            }.isEnabled = target != nil
        }

        place.addItem(.separator())
        add("Ordna kopplade fönster", to: place) { owner in
            guard let display, NSScreen.screens.contains(display), owner.desktop.active.id == id,
                  owner.desktop.active.template(for: key) == current else { throw Desktop.Problem.changed }
            owner.inform(try owner.desktop.arrange(on: display, template: current))
        }.isEnabled = display != nil
        if let display, key != nil {
            let once = submenu("Ordna en gång", in: place)
            let preview = oneTimeLayout(on: display)
            add("Egen fördelning…", to: once) { owner in
                guard owner.desktop.active.id == id else { throw Desktop.Problem.changed }
                owner.recall(initial: "26/37/37", on: display)
            }.toolTip = "Skriv kolumnbredder och förhandsvisa utan att spara."
            once.addItem(.separator())
            for template in Self.layoutChoices(project.options) {
                add(template.name, to: once) { _ in preview(template) }.toolTip = Self.summary(of: template)
            }
        }
        addPositionMenu(to: place)
        place.addItem(.separator())
        add("Ångra placering" + guide.suffix(6), to: place) { try $0.desktop.undoPlacement() }.isEnabled = desktop.canUndo
    }

    // MARK: Commands for the settings panel

    func setDisplayLayout(_ template: ZoneTemplate?, display key: String, for id: UUID) throws {
        guard desktop.active.id == id else { throw Desktop.Problem.changed }
        if template != nil { try checkDisplayCapacity(for: key) }
        try desktop.configure(id) { $0.byDisplay[key] = template }
        inform(template.map { "Skärmens layout · " + $0.name } ?? "Skärmen följer arbetsytans standard.", .done)
    }

    func clearDisplayLayouts(for id: UUID) throws {
        guard desktop.active.id == id else { throw Desktop.Problem.changed }
        guard prompt("Rensa alla skärmars layouter?",
                     message: "Alla skärmar följer sedan arbetsytans standard, även skärmar som inte är anslutna nu. Sparade layouter finns kvar.",
                     button: "Rensa", cancel: true, destructive: true) != nil else { return }
        try desktop.configure(id) { $0.byDisplay = [:] }
        inform("Alla skärmar följer arbetsytans standard.", .done)
    }

    func forgetLayout(_ template: ZoneTemplate, for id: UUID) throws {
        let removed = try desktop.editSavedTemplate(
            .forget(template), project: id, revision: desktop.revision, visit: desktop.visit
        ) { plan in
            prompt("Ta bort layouten ur listan?",
                   message: "Fönstren ligger kvar. Arbetsytan och skärmarna behåller sina layouter.",
                   button: "Ta bort", cancel: true, document: ConfigurationReview.summary(plan),
                   destructive: true) != nil
        }
        if removed { inform("Layouten togs bort från listan.", .done) }
    }

    func setDefaultLayout(_ template: ZoneTemplate, for id: UUID) throws {
        guard desktop.active.id == id else { throw Desktop.Problem.changed }
        if let preset = template.presetLayout {
            try desktop.edit { try $0.setLayout(preset, for: id) }
        } else {
            try desktop.configure(id) { $0.custom = template }
        }
    }

    func editLayout(_ initial: ZoneTemplate, for id: UUID, key: String?,
                            displayName: String?, displayOnly: Bool) throws {
        guard desktop.active.id == id else { throw Desktop.Problem.changed }
        let revision = desktop.revision
        let visit = desktop.visit
        let generation = displayGeneration
        let saved = desktop.active.options.saved
        guard let result = withDialog({
            ZoneEditor.run(initial: initial, displayName: displayName, displayOnly: displayOnly, saved: saved)
        }) else { return }
        guard desktop.active.id == id, desktop.revision == revision, desktop.visit == visit else {
            throw Desktop.Problem.changed
        }

        let template = result.template
        if result.saveOnly {
            let replaced = saved.contains { $0.name.lowercased() == template.name.lowercased() }
            let changed = try desktop.editSavedTemplate(.save(template), project: id, revision: revision,
                                                        visit: visit) { plan in
                // The editor already confirms a new entry. Replacing an existing one needs its own review.
                guard replaced else { return true }
                return prompt("Ersätt den sparade layouten?",
                              message: "Bara listan ändras. Arbetsytan och skärmarna behåller sina layouter.",
                              button: "Ersätt layouten", cancel: true, document: ConfigurationReview.summary(plan),
                              destructive: true) != nil
            }
            if changed { inform("Sparad i listan · " + template.name, .done) }
            return
        }

        guard displayGeneration == generation else { throw Desktop.Problem.displayChanged }
        let target = result.displayOnly ? key : nil
        if result.displayOnly && target == nil { throw Desktop.Problem.changed }
        if let target { try checkDisplayCapacity(for: target) }
        if template.presetLayout == nil, saved.count >= 12,
           !saved.contains(where: { $0.name.lowercased() == template.name.lowercased() }) {
            throw LayoutLimit.saved
        }

        try desktop.configure(id) { options in
            try options.setTemplate(template, display: target)
            // Choosing the workspace default must also take effect on the display being edited.
            if target == nil, let key { options.byDisplay[key] = nil }
        }
        inform((target == nil ? "Standard · " : "Skärmens layout · ") + template.name, .done)
    }

    func checkDisplayCapacity(for key: String) throws {
        let overrides = desktop.active.options.byDisplay
        guard overrides[key] != nil || overrides.count < 8 else { throw LayoutLimit.displays }
    }

    static func summary(of template: ZoneTemplate) -> String {
        if template.hasIndependentSplits {
            let heights = template.heightText.replacingOccurrences(of: ";", with: " · ")
            return "\(template.widths.count) kolumner, höjder \(heights) %"
        }
        let rows = template.rows == 1 ? "1 rad" : "\(template.rows) rader"
        return "\(template.widths.count) kolumner, \(rows)"
    }

    /// Labels follow the frame order of a template: left to right, starting with the upper row.
    static func zoneLabels(for template: ZoneTemplate) -> [String] {
        let columns: [String]
        switch template.widths.count {
        case 2: columns = ["Vänster", "Höger"]
        case 3: columns = ["Vänster", "Mitten", "Höger"]
        default: columns = template.widths.indices.map { "Kolumn \($0 + 1)" }
        }
        if template.hasIndependentSplits {
            // Zones run level by level, so earlier zones in the same column give the level.
            var levels = Array(repeating: 0, count: columns.count)
            return template.columnIndices.map { column -> String in
                let heights = template.heights[column]
                let level = levels[column]
                levels[column] += 1
                let position = heights.count == 1
                    ? "hela höjden" : "zon \(level + 1) av \(heights.count) uppifrån"
                return "\(columns[column]) · \(position) · \(heights[level]) %"
            }
        }
        guard template.rows > 1 else { return columns }
        return ["Övre raden", "Nedre raden"].flatMap { row in
            columns.map { column in row + " · " + column }
        }
    }
}

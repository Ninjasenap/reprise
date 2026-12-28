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

    // Menu actions capture values and receive their owner. They never capture a menu or a menu item.
    func addLayouts(to menu: NSMenu, display: NSScreen?, target: Desktop.ZoneSelection?) {
        guard let desktop else { return }
        let project = desktop.active
        let id = project.id
        let options = project.options
        let key = display?.repriseKey
        let displayName = key == nil ? nil : display?.localizedName
        let current = project.template(for: key)
        let standard = options.custom ?? ZoneTemplate.preset(project.layout)
        let override = key.flatMap { options.byDisplay[$0] }
        let hasOverride = override != nil

        let quick = [UInt32(10), 11].compactMap { Self.quickLayout($0) }
        let builtIn = [ZoneTemplate.preset(.focus), ZoneTemplate.preset(.thirds), ZoneTemplate.preset(.halves)] + quick
        let saved = options.saved.filter { !builtIn.contains($0) }

        let layout = submenu("Layout · " + current.name, in: menu)
        if let display, displayName != nil {
            let once = submenu("Ordna en gång", in: layout)
            let preview = oneTimeLayout(on: display)
            add("Egen fördelning…", to: once) { owner in
                guard owner.desktop.active.id == id else { throw Desktop.Problem.changed }
                owner.recall(initial: "26/37/37", on: display)
            }.toolTip = "Skriv kolumnbredder och förhandsvisa utan att spara."
            once.addItem(.separator())
            addTemplates(builtIn, saved: saved, selected: nil, to: once) { _, choice in
                preview(choice)
            }
        }
        add("Skriv en layout…", to: layout) { $0.recall(initial: "Spara layout ") }
            .toolTip = "Spara layout 26/37/37 som Fördelning"
        if let display, displayName != nil {
            add("Skriv en layout för den här skärmen…", to: layout) {
                $0.recall(initial: "Spara layout här ", on: display)
            }.toolTip = "Spara layout här 26/37/37 som Fördelning"
        }
        add("Anpassa zoner…", to: layout) { owner in
            try owner.editLayout(current, for: id, key: key, displayName: displayName, displayOnly: hasOverride)
        }
        let previous = options.dragModifier
        let gestures = submenu("Zoner vid dragning · " + previous.label, in: layout)
        for choice in ZoneModifier.allCases {
            let item = add(choice.label, to: gestures) { owner in
                guard !owner.opening, !owner.modal,
                      owner.desktop.active.id == id, owner.desktop.active.options.dragModifier == previous
                else { throw Desktop.Problem.changed }
                guard choice != previous else { return }
                owner.drag.cancel()
                try owner.desktop.configure(id) { $0.dragModifier = choice }
                owner.inform("Zoner vid dragning · " + choice.label)
            }
            item.state = choice == previous ? .on : .off
            item.isEnabled = !opening && !modal
            item.toolTip = choice.guidance
        }
        layout.addItem(.separator())

        let defaults = submenu("Standard för arbetsytan", in: layout)
        addTemplates(builtIn, saved: saved, selected: standard, to: defaults) { owner, template in
            try owner.setDefaultLayout(template, for: id)
            owner.inform(hasOverride ? "Standard ändrad · Skärmen har egen layout" : "Standard · " + template.name)
        }

        let local = submenu("Endast på " + (displayName ?? "aktuell skärm"), in: layout)
        if let key {
            let follow = add("Följ arbetsytans standard", to: local) { owner in
                try owner.desktop.configure(id) { $0.byDisplay[key] = nil }
                owner.inform("Skärmen följer standard")
            }
            follow.state = hasOverride ? .off : .on
            local.addItem(.separator())
            addTemplates(builtIn, saved: saved, selected: override, to: local) { owner, template in
                try owner.checkDisplayCapacity(for: key)
                try owner.desktop.configure(id) { $0.byDisplay[key] = template }
                owner.inform("Skärmens layout · " + template.name)
            }
        } else {
            add("Skärmen kunde inte identifieras", to: local) { _ in }.isEnabled = false
        }

        add("Rensa alla skärmars layouter…", to: layout) { owner in
            guard owner.prompt("Rensa alla skärmars layouter?",
                               message: "Alla skärmar följer sedan arbetsytans standard, även skärmar som inte är anslutna nu. Sparade layouter finns kvar.",
                               button: "Rensa", cancel: true, destructive: true) != nil else { return }
            try owner.desktop.configure(id) { $0.byDisplay = [:] }
            owner.inform("Alla skärmar följer standard")
        }.isEnabled = !options.byDisplay.isEmpty

        let removal = submenu("Ta bort sparad layout", in: layout)
        for template in options.saved {
            let row = add(template.name + "…", to: removal) { owner in
                let removed = try owner.desktop.editSavedTemplate(
                    .forget(template), project: id, revision: owner.desktop.revision, visit: owner.desktop.visit
                ) { plan in
                    owner.prompt("Ta bort mallen ur listan?",
                                 message: "Fönstren ligger kvar. Arbetsytan och skärmarna behåller sina layouter.",
                                 button: "Ta bort", cancel: true, document: ConfigurationReview.summary(plan),
                                 destructive: true) != nil
                }
                guard removed else { return }
                owner.inform("Layouten togs bort från listan")
            }
            row.toolTip = Self.summary(of: template)
        }
        if options.saved.isEmpty {
            add("Inga sparade layouter", to: removal) { _ in }.isEnabled = false
        }

        layout.addItem(.separator())
        let highContrast = options.highContrast
        let contrast = add("Hög kontrast", to: layout) { owner in
            try owner.desktop.configure(id) { $0.highContrast = !highContrast }
            owner.inform(highContrast ? "Hög kontrast av" : "Hög kontrast på")
        }
        contrast.state = highContrast ? .on : .off

        let delays = submenu("Fördröjning före förhandsvisning", in: layout)
        let delayNames = [250: "Kort", 420: "Normal", 700: "Lång", 1000: "Extra lång"]
        for delay in Set(Array(delayNames.keys) + [options.previewDelay]).sorted() {
            let row = add("\(delayNames[delay] ?? "Egen") · \(delay) ms", to: delays) { owner in
                try owner.desktop.configure(id) { $0.previewDelay = delay }
            }
            row.state = delay == options.previewDelay ? .on : .off
        }

        let place = submenu("Placera aktivt fönster", in: menu)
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
                    + (note.map { ". " + $0 } ?? ""))
            }.isEnabled = target != nil
        }

        add("Ordna kopplade fönster", to: menu) { owner in
            guard let display, NSScreen.screens.contains(display), owner.desktop.active.id == id,
                  owner.desktop.active.template(for: key) == current else { throw Desktop.Problem.changed }
            owner.inform(try owner.desktop.arrange(on: display, template: current))
        }.isEnabled = display != nil
    }

    private func addTemplates(_ builtIn: [ZoneTemplate], saved: [ZoneTemplate], selected: ZoneTemplate?,
                              to menu: NSMenu,
                              _ action: @escaping (AppDelegate, ZoneTemplate) throws -> Void) {
        func addRow(_ template: ZoneTemplate, title: String) {
            let row = add(title, to: menu) { owner in try action(owner, template) }
            row.state = template == selected ? .on : .off
            row.toolTip = Self.summary(of: template)
        }
        for template in builtIn { addRow(template, title: template.name) }
        if !saved.isEmpty {
            menu.addItem(.separator())
            for template in saved { addRow(template, title: template.name) }
        }
        // A template removed from the saved list can still be in use.
        if let selected, !builtIn.contains(selected), !saved.contains(selected) {
            menu.addItem(.separator())
            addRow(selected, title: selected.name + " · Egen inställning")
        }
    }

    private func setDefaultLayout(_ template: ZoneTemplate, for id: UUID) throws {
        guard desktop.active.id == id else { throw Desktop.Problem.changed }
        if let preset = template.presetLayout {
            try desktop.edit { try $0.setLayout(preset, for: id) }
        } else {
            try desktop.configure(id) { $0.custom = template }
        }
    }

    private func editLayout(_ initial: ZoneTemplate, for id: UUID, key: String?,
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
                return prompt("Ersätt den sparade mallen?",
                              message: "Bara listan ändras. Arbetsytan och skärmarna behåller sina layouter.",
                              button: "Ersätt mallen", cancel: true, document: ConfigurationReview.summary(plan),
                              destructive: true) != nil
            }
            if changed { inform("Mall sparad · " + template.name) }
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
        inform((target == nil ? "Standard · " : "Skärmens layout · ") + template.name)
    }

    func checkDisplayCapacity(for key: String) throws {
        let overrides = desktop.active.options.byDisplay
        guard overrides[key] != nil || overrides.count < 8 else { throw LayoutLimit.displays }
    }

    private static func summary(of template: ZoneTemplate) -> String {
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

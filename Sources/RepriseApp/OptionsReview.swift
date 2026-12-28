import Foundation
import RepriseCore

extension ZoneModifier {
    var label: String {
        switch self {
        case .shift: "Skift"
        case .option: "Alternativ"
        case .shiftOption: "Skift + Alternativ"
        case .controlOption: "Kontroll + Alternativ"
        case .disabled: "Av"
        }
    }

    var guidance: String {
        self == .disabled
            ? "Zoner vid dragning är av. Placera fönster med menyn eller kortkommandon."
            : "Håll \(label) medan du drar ett fönster. Släpp fönstret i en zon. Escape avbryter."
    }
}

extension ConfigurationReview {
    /// Describe every net settings difference with separate lines for before and after.
    ///
    /// The result can contain private links, a document path and display identifiers.
    /// Show it only in the local approval view. Never log it, export it or add it to a prompt.
    static func describeOptions(from before: ProjectBook.Project, to after: ProjectBook.Project) -> [String] {
        let old = before.options
        let new = after.options
        var lines = describeLearning(from: old, to: new)

        if old.custom != new.custom {
            lines += comparison("rutnät för arbetsytan", adjective: "Nytt",
                                before: old.custom.map(describeTemplate) ?? "Följer layouten \(before.layout.label)",
                                after: new.custom.map(describeTemplate) ?? "Följer layouten \(after.layout.label)")
        }

        let displays = Set(old.byDisplay.keys).union(new.byDisplay.keys).sorted()
        for display in displays where old.byDisplay[display] != new.byDisplay[display] {
            lines += comparison("rutnät för skärm \(quotedName(display))", adjective: "Nytt",
                                before: describeDisplay(display, in: before),
                                after: describeDisplay(display, in: after))
        }

        if old.saved != new.saved {
            lines += describeSaved(from: old.saved, to: new.saved)
            if old.custom == new.custom, before.layout == after.layout {
                lines.append("Arbetsytans standardrutnät är oförändrat.")
            }
            if old.byDisplay == new.byDisplay {
                lines.append("Skärmarnas egna rutnät är oförändrade.")
            }
        }

        if old.highContrast != new.highContrast {
            lines += comparison("inställning för hög kontrast", adjective: "Ny",
                                before: switchLabel(old.highContrast), after: switchLabel(new.highContrast))
        }
        if old.dragModifier != new.dragModifier {
            lines += comparison("tangent för zoner", adjective: "Ny",
                                before: old.dragModifier.label, after: new.dragModifier.label)
        }
        if old.previewDelay != new.previewDelay {
            lines += comparison("fördröjning för förhandsvisning", adjective: "Ny",
                                before: "\(old.previewDelay) ms", after: "\(new.previewDelay) ms")
        }

        lines += describeResources(from: old.resources, to: new.resources)

        if old.resources != new.resources || old.byDisplay != new.byDisplay {
            lines.append("Integritet  Länkar, dokument och skärm-id visas bara här för lokal granskning. "
                + "De ingår inte i projektlistan som du delar med en AI-tjänst.")
        }
        return lines
    }

    /// List stored values for a created, restored or removed project.
    ///
    /// Labels are neutral. The caller explains whether the project is being added or removed.
    /// The result is as private as the output of `describeOptions` and must stay local.
    static func describeStoredOptions(_ options: ProjectOptions) -> [String] {
        var lines = [
            "Inlärning  \(switchLabel(options.learning)), \(observationLabel(options.history.observationCount))",
            "Hög kontrast  \(switchLabel(options.highContrast))",
            "Tangent för zoner  \(options.dragModifier.label)",
            "Fördröjning för förhandsvisning  \(options.previewDelay) ms"
        ]

        if let custom = options.custom {
            lines.append("Rutnät för arbetsytan  \(describeTemplate(custom))")
        }
        for (display, template) in options.byDisplay.sorted(by: { $0.key < $1.key }) {
            lines.append("Rutnät för skärm \(quotedName(display))  \(describeTemplate(template))")
        }
        for (index, template) in options.saved.enumerated() {
            lines.append("Sparad mall \(index + 1)  \(describeTemplate(template))")
        }
        for (index, tab) in options.resources.tabs.enumerated() {
            lines.append("Flik \(index + 1)  \(quotedName(tab))")
        }
        if let chat = options.resources.chat {
            lines.append("Chatt  \(quotedName(chat))")
        }
        if let document = options.resources.document {
            lines.append("Dokument  \(describeDocument(document))")
        }
        return lines
    }

    /// Static guidance for the transfer prompt. It must never contain project or device data.
    static var extraInstructions: String {
        #"""
        Eget rutnät

        {"op":"zones","id":"<id>","name":"<mallnamn>","widths":"30,40,30","rows":"1"}
        {"op":"zones","id":"<id>","name":"26/37/37","widths":"26/37/37","rows":"1","display":"current"}
        {"op":"zones","id":"<id>","name":"<mallnamn>","widths":"50,50","rows":"1","display":"<skärmens UUID>"}

        • I widths och i kortformen för layout anger du kolumnernas bredd i hela procent från vänster till höger. Använd antingen snedstreck eller kommatecken genom hela listan. Mellanslag runt avgränsarna går bra. Exempelvis ger 26/37/37 och 26, 37, 37 samma bredder. Välj 2 till 6 kolumner med minst 10 procent per kolumn och sammanlagt 100 procent.
        • Utan display ändrar du arbetsytans standardrutnät. Skärmar med egna rutnät behåller dem.
        • Om jag ber om den här skärmen, använd "display":"current". Skriv current exakt så, med små bokstäver. Då behövs inget UUID för skärmen. Bara zones och clearZones tillåter display.
        • Med current väljer Reprise skärmen lokalt när jag öppnar Reprise-menyn för att granska förslaget. Jag ser vilken skärm det gäller i förhandsvisningen. Reprise kontrollerar skärmen igen innan ändringen sparas.
        • Ange skärmens UUID i display bara om jag redan har delat det. Gissa aldrig. Fråga mig om det är oklart vilken ändring jag vill göra.
        • Rutnätet sparas också som mall och ersätter en sparad mall med samma namn, oavsett stora och små bokstäver.
        • När layout är focus, halves eller thirds tas arbetsytans eget rutnät bort. Rutnät för enskilda skärmar finns kvar.

        Ta bort ett eget rutnät

        {"op":"clearZones","id":"<id>"}
        {"op":"clearZones","id":"<id>","display":"current"}
        {"op":"clearZones","id":"<id>","display":"<skärmens UUID>"}

        • Utan display följer arbetsytan sin layout igen. Med display följer skärmen arbetsytan igen.
        • Sparade mallar finns kvar.

        Ändra bara listan med sparade mallar

        {"op":"saveTemplate","id":"<id>","name":"<mallnamn>","widths":"26/37/37","rows":"2"}
        {"op":"forgetTemplate","id":"<id>","name":"<mallnamn>"}

        • Alla fält i respektive exempel krävs. Lägg inte till andra fält. Arbetsytans standardrutnät och skärmarnas egna rutnät påverkas inte.
        • Projektlistan visar antalet sparade mallar men inga mallnamn. Gissa aldrig ett mallnamn. Fråga mig om jag inte har angett namnet.
        • saveTemplate lägger till en mall eller ersätter en mall med samma namn oavsett stora och små bokstäver. Ange bredder som för zones och skriv "1" eller "2" i rows.
        • forgetTemplate tar bort en sparad mall. Namnet måste stämma exakt, även stora och små bokstäver.

        Inställningar

        {"op":"preferences","id":"<id>","highContrast":"true","previewDelay":"420"}
        {"op":"preferences","id":"<id>","learning":"false"}
        {"op":"preferences","id":"<id>","dragModifier":"shiftOption"}

        • Ta med minst ett av fälten learning, highContrast, dragModifier och previewDelay. Utelämnade fält ändras inte.
        • dragModifier styr zoner när jag drar fönster i arbetsytan. Välj "shift" (Skift), "option" (Alternativ), "shiftOption" (Skift + Alternativ), "controlOption" (Kontroll + Alternativ) eller "disabled" (av). Menyn och kortkommandona fungerar även när zoner vid dragning är av.
        • learning får bara vara "false". Det stänger av inlärningen och raderar inlärningshistoriken. Ångra kan inte återställa historiken eller slå på inlärning igen. Föreslå det bara om jag har bett om det.
        • highContrast är "true" eller "false".
        • previewDelay anges i millisekunder som ett heltal från 150 till 1500.

        Länkar

        {"op":"resources","id":"<id>","tabs":"https://example.test/ett\nhttps://example.test/tva"}
        {"op":"resources","id":"<id>","tabs":"https://example.test/ett","chat":"https://chatgpt.com/c/<UUID>"}

        • Adresserna ovan visar bara formatet. Använd dem aldrig i ett förslag.
        • tabs är obligatoriskt och ersätter hela listan i angiven ordning. Ange högst 8 adresser, åtskilda med \n i JSON och utan tomma rader. En tom sträng tömmer den sparade fliklistan. Öppna flikar påverkas inte.
        • Projektlistan visar inte befintliga länkar. Om hasResources är "true" får du bara föreslå resources när jag redan har angett hela den nya fliklistan eller bett dig ta bort alla flikar. Det gäller även när bara chatten ska ändras.
        • Varje adress måste börja med https:// och får inte innehålla inloggningsuppgifter, frågesträng eller fragment. Sökvägen får inte ha delar som rör inloggning, till exempel login eller token.
        • chat är valfritt. Utelämna fältet för att behålla chatten. En tom sträng tar bort kopplingen.
        • resources behåller alltid länken till dokumentet. Förslaget kan inte läsa eller ändra dokumentet.

        Integritet

        • Använd bara länkar och skärm-id som jag redan har delat i den här konversationen. Hitta inte på några och be mig inte om fler.
        • Be inte om sökvägar, filnamn eller annan information om datorn, och ta inte med sådant i förslaget.
        """#
    }

    // MARK: - Formatting

    private static func comparison(_ subject: String, adjective: String,
                                   before: String, after: String) -> [String] {
        ["Tidigare \(subject)  \(before)", "\(adjective) \(subject)  \(after)"]
    }

    private static func switchLabel(_ isOn: Bool) -> String {
        isOn ? "På" : "Av"
    }

    private static func observationLabel(_ count: Int) -> String {
        switch count {
        case 0: "inga observationer"
        case 1: "1 observation"
        default: "\(count) observationer"
        }
    }

    /// Widths are column percentages from left to right.
    private static func describeTemplate(_ template: ZoneTemplate) -> String {
        if let preset = template.presetLayout { return "Förval  \(preset.label)" }
        let widths = template.widths.map { "\($0)" }.joined(separator: "/")
        let rows = template.rows == 1 ? "1 rad" : "\(template.rows) rader"
        return "\(quotedName(template.name)), bredder \(widths) procent, \(rows)"
    }

    private static func describeDisplay(_ display: String, in project: ProjectBook.Project) -> String {
        let source = project.options.byDisplay[display] == nil ? "Följer arbetsytan, " : ""
        return source + describeTemplate(project.template(for: display))
    }

    /// Learning history is never restored by undo, so any loss needs an explicit warning.
    private static func describeLearning(from old: ProjectOptions, to new: ProjectOptions) -> [String] {
        var lines: [String] = []
        let oldCount = old.history.observationCount
        let newCount = new.history.observationCount

        if old.learning != new.learning {
            lines += comparison("inställning för inlärning", adjective: "Ny",
                                before: switchLabel(old.learning), after: switchLabel(new.learning))
        }
        if old.history != new.history {
            let suffix = oldCount == newCount ? ", ändrat innehåll" : ""
            lines += comparison("inlärningshistorik", adjective: "Ny",
                                before: observationLabel(oldCount),
                                after: observationLabel(newCount) + suffix)
        }

        if old.history != .empty && new.history == .empty {
            lines.append("Varning  Inlärningshistoriken raderas. Ångra kan inte återställa den.")
        } else if newCount < oldCount {
            lines.append("Varning  En del av inlärningshistoriken försvinner. Ångra kan inte återställa den.")
        }
        if old.learning && !new.learning {
            lines.append("Observera  Ångra slår inte på inlärning igen. Det gör du själv i Reprise.")
        } else if !old.learning && new.learning {
            lines.append("Observera  Inlärning kräver ditt eget godkännande. Ett AI-förslag kan bara stänga av den.")
        }
        return lines
    }

    /// Saved templates are identified by lowercased name, matching the catalogue rule.
    private static func describeSaved(from old: [ZoneTemplate], to new: [ZoneTemplate]) -> [String] {
        let oldKeys = old.map { $0.name.lowercased() }
        let newKeys = new.map { $0.name.lowercased() }
        var lines: [String] = []

        func change(_ action: String, before: ZoneTemplate?, after: ZoneTemplate?) -> [String] {
            ["\(action) sparad mall",
             "Före  \(before.map(describeTemplate) ?? "Ingen")",
             "Efter  \(after.map(describeTemplate) ?? "Ingen")"]
        }

        for (key, template) in zip(oldKeys, old) where !newKeys.contains(key) {
            lines += change("Ta bort", before: template, after: nil)
        }
        for (key, template) in zip(newKeys, new) {
            guard let index = oldKeys.firstIndex(of: key) else {
                lines += change("Lägg till", before: nil, after: template)
                continue
            }
            if old[index] != template {
                lines += change("Ersätt", before: old[index], after: template)
            }
        }

        // New templates normally come first. Report any other movement explicitly.
        let expected = newKeys.filter { !oldKeys.contains($0) } + oldKeys.filter { newKeys.contains($0) }
        if newKeys != expected {
            lines += comparison("ordning för sparade mallar", adjective: "Ny",
                                before: old.map { quotedName($0.name) }.joined(separator: ", "),
                                after: new.map { quotedName($0.name) }.joined(separator: ", "))
        }
        return lines
    }

    private static func describeResources(from old: ProjectResources, to new: ProjectResources) -> [String] {
        var lines: [String] = []
        if old.tabs != new.tabs {
            lines.append("Sparade flikar  \(describeTabChange(from: old.tabs, to: new.tabs)). Öppna flikar påverkas inte.")
            lines += describeTabs(old.tabs, one: "Tidigare flik", many: "Tidigare flikar")
            lines += describeTabs(new.tabs, one: "Ny flik", many: "Nya flikar")
        }
        if old.chat != new.chat {
            lines += comparison("chattlänk", adjective: "Ny",
                                before: old.chat.map(quotedName) ?? "Ingen",
                                after: new.chat.map(quotedName) ?? "Ingen")
        }
        if old.document != new.document {
            lines += comparison("dokument", adjective: "Nytt",
                                before: describeDocument(old.document),
                                after: describeDocument(new.document))
        } else if old != new, old.document != nil {
            lines.append("Dokumentlänken är oförändrad.")
        }
        return lines
    }

    /// Summarize the replacement before the complete lists.
    private static func describeTabChange(from old: [String], to new: [String]) -> String {
        if old.isEmpty { return "En ny lista läggs till" }
        if new.isEmpty { return "Hela listan tas bort" }
        if old.sorted() == new.sorted() { return "Samma flikar får ny ordning" }
        return "Hela listan ersätts"
    }

    /// List every address in order so additions, removals and movement are all visible.
    private static func describeTabs(_ tabs: [String], one: String, many: String) -> [String] {
        guard !tabs.isEmpty else { return ["\(many)  Inga"] }
        return tabs.enumerated().map { "\(one) \($0.offset + 1)  \(quotedName($0.element))" }
    }

    private static func describeDocument(_ document: URL?) -> String {
        guard let document else { return "Inget" }
        return quotedName(document.path(percentEncoded: false))
    }
}

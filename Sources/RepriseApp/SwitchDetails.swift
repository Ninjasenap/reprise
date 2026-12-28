import Foundation

extension SwitchReport {
    var menuTitle: String {
        let time = totalTime
        return switch outcome {
        case .completed: "Senaste byte · \(time)…"
        case .focusFailed: "Senaste byte · fokus ej bekräftat · \(time)…"
        case .failed: "Senaste byte · misslyckades · \(time)…"
        case .incomplete: "Senaste byte · ofullständigt · \(time)…"
        }
    }

    var details: String {
        // Subtract exact durations first so rounding errors do not accumulate.
        let overhead = max(.zero, total - preparation - applications - dock - storage - focus)
        var text = """
        \(status)

        Totalt · \(totalTime)
        Förberedelser · \(Self.format(preparation))
        Visa och dölja appar · \(Self.format(applications))
        Enskilda fönster via Dock · \(Self.format(dock))
        Lagring · \(Self.format(storage))
        Fokus · \(Self.format(focus))
        Övrigt · \(Self.format(overhead))

        Inför bytet tar Reprise bort stängda fönster ur listan och kontrollerar vid behov fokus. \
        Tiden för appar omfattar slutkontroller och eventuell återställning. \
        Tiden för Dock omfattar läsning, ändring och bekräftelse.

        Begärda fönsterändringar via Dock · \(requestCount)
        Återställningar ingår i tiden men räknas inte som nya ändringar.
        """
        if !countIsUncertain && routes != Routes() {
            text += "\n\nHela appar · \(routes.hidden) doldes · \(routes.revealed) visades"
            if routes.shared > 0 {
                text += "\nAppar med fästa fönster eller fönster i andra arbetsytor · \(routes.shared)"
            }
            if routes.ineligible > 0 {
                text += "\nÖvriga appar som inte kunde döljas i sin helhet · \(routes.ineligible)"
            }
        }
        if dockRequests > 0 || (countIsUncertain && dock > .zero) {
            text += "\n\nmacOS styr animeringen i Dock. Den kan fortsätta efter mätningen."
        }
        if dockRequests > 0 && !countIsUncertain {
            text += "\n\nBytet kan gå snabbare om appens alla fönster hör till samma arbetsyta"
                + " och inget är fäst eller minimerat."
        }
        return text
    }

    private var status: String {
        switch outcome {
        case .completed: "Bytet är klart."
        case .focusFailed: "Reprise bytte arbetsyta men kunde inte bekräfta att rätt fönster fick fokus."
        case .failed: "Bytet misslyckades. Kontrollera fönstren."
        case .incomplete: "Reprise kunde inte bekräfta återställningen efter bytet. Kontrollera fönstren och Dock."
        }
    }

    // Only issued requests that returned a ticket are counted.
    private var countIsUncertain: Bool { outcome == .failed || outcome == .incomplete }

    private var requestCount: String {
        guard countIsUncertain else { return String(dockRequests) }
        return dockRequests > 0 ? "minst \(dockRequests)" : "okänt antal"
    }

    // The total is always measured, even when both clock samples are identical.
    private var totalTime: String { total == .zero ? "<1 ms" : Self.format(total) }

    private static func format(_ duration: Duration) -> String {
        guard duration > .zero else { return "0 ms" }
        guard duration >= .milliseconds(1) else { return "<1 ms" }
        return String(format: "%.0f ms", (duration / .milliseconds(1)).rounded())
    }
}

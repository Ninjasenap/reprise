import AppKit
import RepriseCore

/// Describes one learned group and builds its history alert. It changes nothing itself.
@MainActor
enum LearningReview {
    /// A menu label with the most recent widths. The caller provides a 1-based number.
    static func title(_ entry: ZoneLearning.Entry, number: Int, display: UUID?) -> String {
        let latest = entry.widths.last.map(ratios) ?? "inga bredder"
        return "Grupp \(number) · \(place(entry, display: display)) · \(latest)"
    }

    /// Visit widths from oldest to newest, followed by the state in words.
    static func details(_ entry: ZoneLearning.Entry) -> String {
        let visits = entry.widths.enumerated().map { index, widths in
            "Besök \(index + 1) · \(ratios(widths))"
        }
        return (["Kolumnbredder i procent, äldsta besöket först"] + visits + ["", state(entry)])
            .joined(separator: "\n")
    }

    /// Builds the alert without showing it. The first button closes and the second button deletes.
    static func alert(
        _ entry: ZoneLearning.Entry, number: Int, display: UUID?, project: String
    ) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Inlärningshistorik för \(ConfigurationReview.quotedName(project))"
        alert.informativeText = [
            title(entry, number: number, display: display),
            details(entry),
            "Bara den här gruppens historik raderas. "
                + "Sparade layouter finns kvar. Du kan inte ångra raderingen."
        ].joined(separator: "\n\n")

        let done = alert.addButton(withTitle: "Klar")
        let delete = alert.addButton(withTitle: "Radera gruppen")
        delete.hasDestructiveAction = true

        // Layout can assign default keys, so the final bindings are set afterwards.
        // Escape closes and Return never deletes.
        alert.layout()
        done.keyEquivalent = "\u{1b}"
        done.keyEquivalentModifierMask = []
        delete.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = done
        return alert
    }

    private static func place(_ entry: ZoneLearning.Entry, display: UUID?) -> String {
        guard let display else { return "okänd skärm" }
        return entry.onDisplay(display) ? "den här skärmen" : "annan skärm"
    }

    private static func state(_ entry: ZoneLearning.Entry) -> String {
        let explanation: String
        if entry.suppressed {
            // Acceptance and dismissal both suppress the current pattern.
            explanation = "Förslaget är dolt tills ett annat mönster återkommer."
        } else if let suggested = entry.suggested {
            explanation = "Besöken visar ett återkommande mönster med bredderna \(ratios(suggested))."
        } else if entry.widths.count < ZoneLearning.requiredVisits {
            explanation = "Reprise har registrerat \(entry.widths.count) av \(ZoneLearning.requiredVisits) besök. "
                + "Ett förslag kräver liknande bredder vid varje besök."
        } else {
            explanation = "Bredderna skiljer sig för mycket för ett förslag."
        }
        return explanation + " Inget ändras automatiskt."
    }

    private static func ratios(_ widths: [Int]) -> String {
        widths.map(String.init).joined(separator: "/")
    }
}

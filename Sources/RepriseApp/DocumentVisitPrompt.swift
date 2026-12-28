import AppKit

/// Asks before leaving the current workspace for the project that already holds a document reference.
@MainActor
enum DocumentVisitPrompt {
    /// Builds the alert without showing it. The first button stays and the second button switches.
    static func alert(name: String, editing: Bool) -> NSAlert {
        let quoted = ConfigurationReview.quotedName(name)
        let alert = NSAlert()
        alert.alertStyle = editing ? .warning : .informational
        alert.messageText = "Vill du byta till \(quoted)?"
        alert.informativeText = explanation(quotedName: quoted, editing: editing)

        let stay = alert.addButton(withTitle: editing ? "Fortsätt redigera" : "Avbryt")
        let visit = alert.addButton(withTitle: "Byt arbetsyta")
        visit.hasDestructiveAction = editing

        // Layout can assign default keys, so the final bindings are set afterwards.
        // Neither Return nor Escape may switch workspace.
        alert.layout()
        stay.keyEquivalent = "\u{1b}"
        stay.keyEquivalentModifierMask = []
        visit.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = stay
        return alert
    }

    private static func explanation(quotedName: String, editing: Bool) -> String {
        var paragraphs = [
            "Länken till Word-dokumentet är redan sparad i arbetsytan \(quotedName).",
            "Vid ett byte tar Reprise fram arbetsytans redan kopplade fönster. "
                + "Inga filer eller länkar öppnas. Inget dokument skapas eller skrivs över."
        ]
        if editing {
            paragraphs.append(
                "Byter du arbetsyta förlorar du osparade ändringar i resurslistan. "
                    + "Word-dokumentet påverkas inte. "
                    + "Välj ”Fortsätt redigera” för att gå tillbaka till utkastet."
            )
        }
        return paragraphs.joined(separator: "\n\n")
    }
}

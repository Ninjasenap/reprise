import AppKit
import Testing
@testable import RepriseApp

@MainActor
struct DocumentVisitPromptTests {
    @Test(arguments: [false, true])
    func choicesNeverSwitchImplicitly(editing: Bool) throws {
        _ = NSApplication.shared
        let alert = DocumentVisitPrompt.alert(name: "Studio", editing: editing)

        alert.layout()
        #expect(!alert.window.isVisible)
        try #require(alert.buttons.count == 2)
        let stay = alert.buttons[0]
        let visit = alert.buttons[1]

        #expect(stay.title == (editing ? "Fortsätt redigera" : "Avbryt"))
        #expect(stay.isEnabled && !stay.isHidden)
        #expect(stay.keyEquivalent == "\u{1b}")
        #expect(stay.keyEquivalentModifierMask.isEmpty)
        #expect(!stay.hasDestructiveAction)

        #expect(visit.title == "Byt arbetsyta")
        #expect(visit.isEnabled && !visit.isHidden)
        #expect(visit.keyEquivalent.isEmpty)
        #expect(visit.hasDestructiveAction == editing)

        #expect(alert.window.defaultButtonCell == nil)
        #expect(alert.window.initialFirstResponder === stay)
    }

    @Test(arguments: [false, true])
    func textExplainsTheSwitch(editing: Bool) {
        _ = NSApplication.shared
        let alert = DocumentVisitPrompt.alert(name: "Studio", editing: editing)
        let text = alert.informativeText

        #expect(alert.messageText == "Vill du byta till \"Studio\"?")
        #expect(text.contains("redan sparad i arbetsytan \"Studio\""))
        #expect(text.contains("tar Reprise fram arbetsytans redan kopplade fönster"))
        #expect(text.contains("Inga filer eller länkar öppnas"))
        #expect(text.contains("Inget dokument skapas eller skrivs över"))
    }

    @Test(arguments: [false, true])
    func draftLossIsDisclosedOnlyWhileEditing(editing: Bool) {
        _ = NSApplication.shared
        let alert = DocumentVisitPrompt.alert(name: "Studio", editing: editing)
        let text = alert.informativeText

        #expect(alert.alertStyle == (editing ? .warning : .informational))
        #expect(text.contains("förlorar du osparade ändringar i resurslistan") == editing)
        #expect(text.contains("Word-dokumentet påverkas inte") == editing)
        #expect(text.contains("gå tillbaka till utkastet") == editing)
    }

    @Test
    func controlCharactersInTheNameAreEscaped() {
        _ = NSApplication.shared
        let alert = DocumentVisitPrompt.alert(name: "Studio\u{202E}\nOther", editing: false)

        for text in [alert.messageText, alert.informativeText] {
            #expect(text.contains("\"Studio\\u{202E}\\u{A}Other\""))
            #expect(!text.unicodeScalars.contains("\u{202E}"))
        }
    }
}

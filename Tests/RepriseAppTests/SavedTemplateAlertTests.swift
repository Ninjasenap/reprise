import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct SavedTemplateAlertTests {
    @Test(arguments: [false, true])
    func explicitApprovalForTheSavedListAlone(replacing: Bool) throws {
        _ = NSApplication.shared
        let book = try ProjectBook(names: ["Studio", "Other"])
        let template = try ZoneTemplate(name: "Plan", widths: [26, 37, 37], rows: 2)
        let old = try ZoneTemplate(name: "PLAN", widths: [40, 60], rows: 1)
        let alert = AppDelegate.savedTemplateAlert(template, project: book.projects[0],
                                                    replaced: replacing ? old : nil,
                                                    area: CGSize(width: 5120, height: 1415))
        #expect(!alert.window.isVisible)
        #expect(alert.window.defaultButtonCell == nil)
        try #require(alert.buttons.count == 2)
        let approve = alert.buttons[0]
        let cancel = alert.buttons[1]
        #expect(approve.title == (replacing ? "Ersätt i listan" : "Spara i listan"))
        #expect(approve.keyEquivalent.isEmpty)
        #expect(approve.hasDestructiveAction == replacing)
        #expect(alert.alertStyle == (replacing ? .warning : .informational))
        #expect(cancel.title == "Avbryt")
        #expect(cancel.keyEquivalent == "\u{1b}")
        #expect(alert.window.initialFirstResponder === cancel)

        let text = alert.informativeText
        #expect(alert.messageText.contains("\"Plan\""))
        #expect(text.contains("\"Studio\"") && !text.contains("Other"))
        #expect(text.contains("\"Plan\" · 26/37/37 · 2 rader"))
        #expect(text.contains("Sparad layout  \"PLAN\" · 40/60 · 1 rad") == replacing)
        #expect(text.contains("Bara listan med sparade layouter ändras"))
        #expect(text.contains("Du stannar i samma arbetsyta"))
        #expect(text.contains("Standardlayouten och skärmarnas egna layouter behålls"))
        #expect(text.contains("Inga fönster flyttas"))
        #expect(text.contains("Inställningar › Ångra inställningsändring…"))
        #expect(text.contains("före nästa ändring, byte av arbetsyta eller avslut"))
        let diagram = try #require(alert.accessoryView as? LayoutDiagram)
        let label = try #require(diagram.accessibilityLabel())
        #expect(label.contains("5120 punkter"))
        #expect(label.contains("1331 punkter") && label.contains("2 rader"))
    }

    @Test func namesAreQuotedAndExactThirdsAreDistinguishedFromPercentages() throws {
        _ = NSApplication.shared
        let book = try ProjectBook(names: ["Studio \"A\"", "Other"])
        let template = try ZoneTemplate(name: "Plan \"A\"", widths: [33, 34, 33], rows: 1)
        let alert = AppDelegate.savedTemplateAlert(template, project: book.projects[0], replaced: .preset(.thirds),
                                                    area: CGSize(width: 900, height: 600))
        #expect(!alert.window.isVisible)
        #expect(alert.messageText.contains(#""Plan \"A\"""#))
        #expect(alert.informativeText.contains(#""Studio \"A\"""#))
        #expect(alert.informativeText.contains("tre lika breda kolumner"))
        #expect(alert.informativeText.contains("33/34/33 · 1 rad"))
    }
}

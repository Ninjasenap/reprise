import AppKit
import Testing
@testable import RepriseApp

@MainActor
struct LinkedWordPromptTests {
    private let original = URL(fileURLWithPath: "/Fixture/A/Rapport.docx", isDirectory: false)
    private let proposed = URL(fileURLWithPath: "/Fixture/B/Rapport.docx", isDirectory: false)

    @Test func consentNamesBothLookupsBeforeAnyReferenceIsShown() throws {
        _ = NSApplication.shared
        let alert = LinkedWordPrompt.consent(project: "Studio\u{202E}\nOther")
        #expect(alert.messageText.contains(#""Studio\u{202E}\u{A}Other""#))
        #expect(alert.informativeText.contains("det kopplade Word-fönstret"))
        #expect(alert.informativeText.contains("adresserna i andra Word-fönster"))
        #expect(alert.informativeText.contains("samma dokument är öppet flera gånger"))
        #expect(alert.informativeText.contains("granska sökvägen innan något sparas"))
        #expect(alert.accessoryView == nil)
        try expectButtons(alert, title: "Läs adresser")
    }

    @Test(arguments: [false, true])
    func storageScopeAndFullPathsAreExplicit(replacing: Bool) throws {
        _ = NSApplication.shared
        let alert = LinkedWordPrompt.save(project: "Studio \"A\"", previous: replacing ? original : nil,
                                          proposed: proposed)
        #expect(alert.alertStyle == (replacing ? .warning : .informational))
        #expect(alert.messageText.contains(#""Studio \"A\"""#))
        #expect(alert.messageText.hasPrefix(replacing ? "Ersätt" : "Spara"))
        #expect(alert.informativeText.contains("bara sökvägen, och den stannar på den här datorn"))
        #expect(!alert.informativeText.contains("SQLite"))
        #expect(alert.informativeText.contains("Filer, flikar, chatt och öppna fönster lämnas oförändrade"))
        let view = try preview(alert)
        let prefix = replacing ? "Sparad sökväg som ersätts\n\"\(original.path)\"\n\n" : ""
        #expect(view.string == prefix + "Ny sökväg\n\"\(proposed.path)\"")
        try expectButtons(alert, title: replacing ? "Ersätt sökväg" : "Spara sökväg", destructive: replacing)
    }

    @Test func longPathsRemainScrollableWithQuotedSeparatorsAndDirectionControls() throws {
        _ = NSApplication.shared
        let path = "/Fixture/" + String(repeating: "Lång katalog med mellanslag/", count: 29)
            + "Rapport \"A\"\u{202E}\n.docx"
        let file = URL(fileURLWithPath: path, isDirectory: false)
        let alert = LinkedWordPrompt.save(project: "Studio", previous: original, proposed: file)
        let view = try preview(alert)
        #expect(view.string.hasSuffix(ConfigurationReview.quotedName(path)))
        #expect(!view.string.contains("\u{202E}"))
        #expect(view.string.contains(#"\"A\"\u{202E}\u{A}.docx"#))
        let scroll = try #require(view.enclosingScrollView)
        view.scrollRangeToVisible(NSRange(location: view.string.utf16.count, length: 0))
        #expect(scroll.contentView.bounds.minY > 0)
    }

    @Test func unbrokenNamesWrapAndInvisibleMarkersStayDistinct() throws {
        _ = NSApplication.shared
        let segment = String(repeating: "W", count: 196)
        let path = "/Fixture/" + String(repeating: segment + "/", count: 4) + "Rapport\u{FE0F}.docx"
        let file = URL(fileURLWithPath: path, isDirectory: false)
        let alert = LinkedWordPrompt.save(project: "Studio", previous: nil, proposed: file)
        let view = try preview(alert)
        #expect(view.string.components(separatedBy: segment).count == 5)
        #expect(view.string.hasSuffix(#"Rapport\u{FE0F}.docx""#))
        #expect(!view.string.unicodeScalars.contains("\u{FE0F}"))
        let scroll = try #require(view.enclosingScrollView)
        #expect(view.textContainer?.widthTracksTextView == true)
        view.scrollRangeToVisible(NSRange(location: view.string.utf16.count, length: 0))
        #expect(scroll.contentView.bounds.minY > 0)
    }

    @Test func identicalLookingSpellingsExposeBothEncodings() throws {
        _ = NSApplication.shared
        let old = try #require(URL(string: "file:///Fixture/L%C3%A4s.docx", encodingInvalidCharacters: false))
        let new = try #require(URL(string: "file:///Fixture/La%CC%88s.docx", encodingInvalidCharacters: false))
        try #require(old.absoluteString != new.absoluteString)
        let alert = LinkedWordPrompt.save(project: "Studio", previous: old, proposed: new)
        let view = try preview(alert)
        #expect(view.string.contains(old.absoluteString))
        #expect(view.string.contains(new.absoluteString))
    }

    @Test(arguments: [
        "https://example.invalid/Rapport.docx", "file://host/Fixture/Rapport.docx",
        "file:///Fixture/Rapport.docx?version=1", "file:///Fixture/Rapport.docx#part",
        "file:///Fixture/A%2FRapport.docx"
    ])
    func aHiddenAddressComponentDisablesApproval(address: String) throws {
        _ = NSApplication.shared
        let unsafe = try #require(URL(string: address))
        for alert in [
            LinkedWordPrompt.save(project: "Studio", previous: nil, proposed: unsafe),
            LinkedWordPrompt.save(project: "Studio", previous: unsafe, proposed: proposed)
        ] {
            #expect(alert.accessoryView == nil)
            #expect(alert.informativeText.contains("Inget kan sparas"))
            #expect(!alert.window.isVisible)
            try #require(alert.buttons.count == 2)
            #expect(!alert.buttons[0].isEnabled)
            #expect(alert.buttons[1].isEnabled && alert.buttons[1].title == "Avbryt")
        }
    }

    private func preview(_ alert: NSAlert) throws -> NSTextView {
        #expect(!alert.window.isVisible)
        let scroll = try #require(alert.accessoryView as? NSScrollView)
        let view = try #require(scroll.documentView as? NSTextView)
        #expect(!view.isEditable && view.isSelectable && scroll.hasVerticalScroller)
        #expect(view.accessibilityLabel() == "Sökvägar till Word-dokument")
        return view
    }

    private func expectButtons(_ alert: NSAlert, title: String, destructive: Bool = false) throws {
        alert.layout()
        #expect(!alert.window.isVisible)
        try #require(alert.buttons.count == 2)
        let confirm = alert.buttons[0], cancel = alert.buttons[1]
        #expect(confirm.title == title && confirm.isEnabled)
        #expect(confirm.keyEquivalent.isEmpty)
        #expect(confirm.hasDestructiveAction == destructive)
        #expect(cancel.title == "Avbryt" && cancel.keyEquivalent == "\u{1b}")
        #expect(cancel.keyEquivalentModifierMask.isEmpty)
        #expect(alert.window.defaultButtonCell == nil)
        #expect(alert.window.initialFirstResponder === cancel)
    }
}

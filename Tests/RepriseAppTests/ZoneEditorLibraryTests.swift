import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct ZoneEditorLibraryTests {
    private func custom(_ name: String) throws -> ZoneTemplate {
        try ZoneTemplate(name: name, widths: [26, 37, 37], rows: 2)
    }

    private func fullList() throws -> [ZoneTemplate] {
        try (1...11).map { try custom("Mall \($0)") } + [custom("Läsning")]
    }

    @Test(arguments: [false, true])
    func templateOnlyIsExplicitAndTemporarilyOverridesDisplayChoice(previous: Bool) throws {
        let grid = try custom("Skriv")
        let draft = ZoneEditor.Draft(initial: grid, displayName: "Skärm", displayOnly: previous, saved: [])
        #expect(!draft.saveOnly)
        #expect(draft.saveAction.title == "Spara och använd")
        #expect(draft.choice == ZoneEditor.Choice(template: grid, displayOnly: previous, saveOnly: false))
        draft.saveOnly = true
        draft.effectiveDisplayOnly = !previous
        #expect(!draft.effectiveDisplayOnly)
        #expect(draft.displayOnly == previous)
        #expect(draft.saveAction.title == "Spara i listan")
        #expect(draft.choice == ZoneEditor.Choice(template: grid, displayOnly: false, saveOnly: true))
        draft.saveOnly = false
        #expect(draft.effectiveDisplayOnly == previous)
        #expect(draft.choice == ZoneEditor.Choice(template: grid, displayOnly: previous, saveOnly: false))
    }

    @Test(arguments: [false, true])
    func duplicateIsBlockedOnlyForSaveOnlyAndThePriorScopeSurvives(displayOnly: Bool) throws {
        let grid = try custom("Läsning")
        let draft = ZoneEditor.Draft(initial: grid, displayName: "Skärm", displayOnly: displayOnly,
                                     saved: try fullList())
        #expect(draft.saveAction.enabled)
        draft.saveOnly = true
        #expect(draft.saveWarning == "Layouten är redan sparad.")
        #expect(!draft.saveAction.enabled && draft.choice == nil)
        draft.rows = 1
        #expect(draft.saveWarning == nil && draft.saveAction.enabled)
        #expect(draft.saveAction.title == "Ersätt i listan")
        #expect(draft.choice?.displayOnly == false)
        draft.rows = grid.rows
        #expect(draft.choice == nil)
        draft.saveOnly = false
        #expect(draft.saveWarning == nil && draft.saveAction.enabled)
        #expect(draft.choice?.displayOnly == displayOnly)
    }

    @Test func missingScreenNeverProducesADisplayScope() throws {
        let draft = ZoneEditor.Draft(initial: try custom("Läs"), displayName: nil, displayOnly: true, saved: [])
        draft.effectiveDisplayOnly = true
        #expect(draft.choice?.displayOnly == false)
        draft.saveOnly = true
        #expect(draft.choice?.saveOnly == true)
        #expect(draft.choice?.displayOnly == false)
    }

    @Test(arguments: ZoneLayout.allCases)
    func builtInLayoutsNeedCustomLabelsOnlyWhenSavingToTheList(layout: ZoneLayout) {
        let original = ZoneTemplate.preset(layout)
        let draft = ZoneEditor.Draft(initial: original, displayName: nil, displayOnly: false, saved: [])
        #expect(draft.choice?.template == original)
        draft.saveOnly = true
        #expect(draft.choice == nil && !draft.saveAction.enabled)
        #expect(draft.saveWarning?.contains("eget namn") == true)
        draft.name = " " + original.name.uppercased() + " "
        draft.rows = 2
        #expect(draft.choice == nil)
        draft.name = "Planering"
        #expect(draft.choice?.template.presetLayout == nil)
        #expect(draft.saveAction.enabled)
    }

    @Test func customThirdsDiscloseIntegerWidthsAndUntouchedPresetRemainsExact() throws {
        let draft = ZoneEditor.Draft(initial: .preset(.thirds), displayName: nil, displayOnly: false, saved: [])
        let area = CGRect(x: 0, y: 0, width: 900, height: 600)
        draft.saveOnly = true
        draft.name = "Grupper"
        let grid = try #require(draft.choice?.template)
        #expect(draft.widthNote.contains("33/34/33"))
        #expect(grid.frames(in: area).map(\.width) == [297, 306, 297])
        draft.name = ZoneTemplate.preset(.thirds).name
        draft.saveOnly = false
        #expect(draft.choice?.template.frames(in: area).map(\.width) == [300, 300, 300])
    }

    @Test func fullLibraryAcceptsOnlyCanonicalReplacementOrAnAppliedPreset() throws {
        let saved = try fullList()
        let draft = ZoneEditor.Draft(initial: .preset(.halves), displayName: nil, displayOnly: false, saved: saved)
        #expect(draft.saveAction.enabled)
        draft.name = "Ny"
        for saveOnly in [true, false] {
            draft.saveOnly = saveOnly
            #expect(draft.choice == nil && !draft.saveAction.enabled)
            #expect(draft.saveWarning?.contains("12") == true)
        }
        draft.saveOnly = true
        draft.name = "  LA\u{308}SNING  "
        #expect(draft.saveAction.title == "Ersätt i listan")
        #expect(draft.saveAction.enabled)
        #expect(draft.choice?.template.name == "LÄSNING")
        #expect(draft.choice?.saveOnly == true)
        draft.percentages = "25/74"
        #expect(draft.choice == nil && !draft.saveAction.enabled)
        draft.restorePercentages()
        draft.name = " "
        #expect(draft.choice == nil && !draft.saveAction.enabled)
    }

    @Test(arguments: [nil, String(repeating: "Skärm ", count: 40)] as [String?])
    func hiddenAccessoryFitsAllSaveStates(display: String?) throws {
        func size(_ draft: ZoneEditor.Draft) -> CGSize {
            let host = ZoneEditor.makeHost(draft) { _ in }
            #expect(host.window == nil)
            #expect(host.frame.size == host.fittingSize)
            return host.fittingSize
        }
        let draft = ZoneEditor.Draft(initial: .preset(.thirds), displayName: display,
                                     displayOnly: true, saved: try fullList())
        let baseline = size(draft)
        #expect(baseline.width == 460 && baseline.height > 154 && baseline.height < 500)
        draft.saveOnly = true
        #expect(size(draft) == baseline)
        draft.name = "Ny"
        #expect(size(draft) == baseline)
        draft.name = "LÄSNING"
        #expect(size(draft) == baseline)
        draft.percentages = "10/10/10/10/10/50"
        draft.rows = 2
        #expect(size(draft) == baseline)
        draft.percentages = "26/37/37"
        draft.name = "Läsning"
        #expect(draft.saveWarning == "Layouten är redan sparad.")
        #expect(size(draft) == baseline)
        draft.percentages = "35/45"
        #expect(size(draft) == baseline)
    }
}

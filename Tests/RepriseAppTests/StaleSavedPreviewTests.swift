import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct StaleSavedPreviewTests {
    @Test func importPinsDisplayEvenWhenOnlyTheSavedTemplateChanges() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let id = desktop.active.id
        let standard = try ZoneTemplate(name: "Common", widths: [26, 37, 37], rows: 1)
        let override = try ZoneTemplate(name: "Common", widths: [50, 50], rows: 1)
        let screen = UUID()
        let area = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let selected = ConfigurationDisplay(id: screen, name: "Synthetic", frame: area, area: area, generation: 1)
        let resized = CGRect(x: 0, y: 0, width: 1200, height: 875)
        let current = ConfigurationDisplay(id: screen, name: "Synthetic", frame: area, area: resized, generation: 2)
        try desktop.edit { book in
            var options = ProjectOptions.empty
            try options.setTemplate(standard)
            try options.setTemplate(override, display: screen.uuidString)
            try book.setOptions(options, for: id)
        }

        // Re-saving the default replaces the same-name saved template, leaving both layouts intact.
        let preview = try #require(LayoutPreview(project: id, revision: desktop.revision, template: standard,
                                                 width: 1200, height: 900))
        let input = try preview.encoded()
        let full = try desktop.previewEditorInput(input, only: id, display: selected)
        let raw = try desktop.previewEditorInput(try preview.proposalData(), only: id, display: selected)
        #expect(full.plan.after == raw.plan.after)
        #expect(full.plan.boundDisplay == nil)
        #expect(full.geometry == nil)
        #expect(raw.reviewDisplay == nil)
        let result = try #require(full.plan.after.projects.first { $0.id == id })
        #expect(result.options.saved == [standard])
        #expect(result.options.custom == standard)
        #expect(result.options.byDisplay[screen.uuidString] == override)

        // The dialog checks this snapshot on both sides of approval, even with no diagram.
        let required = try #require(full.reviewDisplay)
        #expect(required.matches([selected]))
        #expect(!required.matches([current]))
        #expect(!required.matches([]))
        #expect(throws: Desktop.Problem.invalidProposal) {
            _ = try desktop.previewEditorInput(input, only: id, display: current)
        }
        #expect(desktop.active.options.saved == [override])
    }
}

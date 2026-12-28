import Foundation
import RepriseCore
import Testing

struct TemplateLibraryTests {
    private typealias Change = [String: String]

    private func data(_ changes: [Change]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": 1, "revision": 7, "changes": changes])
    }

    private func save(_ id: UUID, _ name: String) -> Change {
        ["op": "saveTemplate", "id": id.uuidString, "name": name, "widths": "26/37/37", "rows": "2"]
    }

    private func forget(_ id: UUID, _ name: String) -> Change {
        ["op": "forgetTemplate", "id": id.uuidString, "name": name]
    }

    private func fixture() throws -> ProjectBook {
        var book = try ProjectBook(names: ["Alpha", "Beta"])
        let grid = try ZoneTemplate(name: "Saved Å", widths: [50, 50], rows: 1)
        var options = ProjectOptions.empty
        try options.setTemplate(grid)
        try options.setTemplate(grid, display: UUID().uuidString)
        options.highContrast = true
        for project in book.projects { try book.setOptions(options, for: project.id) }
        return book
    }

    @Test func scopedReplacementAndRemovalPreserveInUseCopiesAndSnapshotPrivacy() throws {
        let book = try fixture()
        let id = book.active
        let original = book.projects[0].options
        let replacement = try ZoneTemplate(name: "saved Å", widths: [26, 37, 37], rows: 2)
        let plan = try ConfigurationProposal.preview(data([save(id, replacement.name)]), in: book,
                                                     revision: 7, only: id, currentDisplay: UUID())
        var expected = original
        try expected.saveTemplate(replacement)
        #expect(expected.saved == [replacement])
        #expect(plan.after.projects[0].options == expected)
        #expect(expected.custom == original.custom && expected.byDisplay == original.byDisplay)
        #expect(plan.after.projects[1] == book.projects[1])
        #expect(plan.boundDisplay == nil)
        #expect(plan.after.active == id)
        #expect(try ConfigurationProposal.snapshot(plan.after, revision: 7) ==
                ConfigurationProposal.snapshot(book, revision: 7))
        let text = String(decoding: try ConfigurationProposal.snapshot(plan.after, revision: 7, only: id), as: UTF8.self)
        #expect(!text.contains("saved Å") && !text.contains("26/37/37"))

        let removed = try ConfigurationProposal.preview(data([forget(id, replacement.name)]),
                                                        in: plan.after, revision: 7, only: id)
        var remaining = original
        remaining.saved = []
        #expect(removed.after.projects[0].options == remaining)
        #expect(removed.after.projects[1] == book.projects[1])
        #expect(removed.boundDisplay == nil)
        let inUse = try ConfigurationProposal.preview(data([forget(id, "Saved Å")]), in: book, revision: 7)
        #expect(inUse.after == removed.after)
    }

    @Test func unchangedTemplateDoesNotMoveUpOrMakeABatchEffective() throws {
        let book = try fixture()
        let id = book.active
        let batch = try data([save(id, "First"), save(id, "Second")])
        let two = try ConfigurationProposal.preview(batch, in: book, revision: 7).after
        let repeatSave = try data([save(id, "First")])
        #expect(throws: ConfigurationProposal.Failure.unchanged) {
            _ = try ConfigurationProposal.preview(repeatSave, in: two, revision: 7, only: id)
        }
        let combined = try data([save(id, "First"), forget(id, "Saved Å")])
        let result = try ConfigurationProposal.preview(combined, in: two, revision: 7).after
        #expect(result.projects[0].options.saved.map(\.name) == ["Second", "First"])
        #expect(result.projects[0].options.custom == book.projects[0].options.custom)
    }

    @Test func fullLibraryAllowsOnlyReplacementAndManualFailuresAreAtomic() throws {
        var options = ProjectOptions.empty
        for i in 0..<12 {
            try options.saveTemplate(ZoneTemplate(name: "Grid \(i)", widths: [40, 60], rows: 1))
        }
        let full = options
        let extra = try ZoneTemplate(name: "Extra", widths: [50, 50], rows: 1)
        #expect(throws: ProjectBook.Failure.invalidCatalog) { try options.saveTemplate(extra) }
        #expect(throws: ZoneTemplate.Failure.invalidPreset) { try options.saveTemplate(.preset(.focus)) }
        #expect(throws: ZoneTemplate.Failure.invalidName) { try options.forgetTemplate("grid 6") }
        #expect(options == full)
        var book = try fixture()
        try book.setOptions(full, for: book.active)
        let over = try data([save(book.active, "Extra")])
        #expect(throws: ProjectBook.Failure.invalidCatalog) {
            _ = try ConfigurationProposal.preview(over, in: book, revision: 7)
        }
        let replacing = try data([save(book.active, "grid 6")])
        let plan = try ConfigurationProposal.preview(replacing, in: book, revision: 7)
        let saved = plan.after.projects[0].options.saved
        #expect(saved.count == 12 && saved.first?.name == "grid 6")
        #expect(Array(saved.dropFirst()) == full.saved.filter { $0.name != "Grid 6" })
    }

    @Test(arguments: ["", "Unknown", "saved Å", " Saved Å", "Saved Å ", "Saved\u{a0}Å", "Saved A\u{30A}"])
    func forgetRequiresAnExactNameAndRejectsTheWholeBatch(_ name: String) throws {
        let book = try fixture()
        let batch = try data([save(book.active, "Other"), forget(book.active, name)])
        #expect(throws: ZoneTemplate.Failure.invalidName) {
            _ = try ConfigurationProposal.preview(batch, in: book, revision: 7, only: book.active)
        }
        #expect(book.projects[0].options.saved.count == 1)
    }

    @Test func strictScopeRevisionFieldsAndGridValues() throws {
        let book = try fixture()
        let id = book.active, other = book.projects[1].id
        let addition = save(id, "New")
        let removal = forget(id, "Saved Å")
        for change in [addition, removal] {
            let input = try data([change])
            #expect(throws: ConfigurationProposal.Failure.stale) {
                _ = try ConfigurationProposal.preview(input, in: book, revision: 8, only: id)
            }
            for field in ["display", "layout", "learning", "tabs"] {
                var invalid = change
                invalid[field] = "current"
                #expect(throws: ConfigurationProposal.Failure.invalid) {
                    _ = try ConfigurationProposal.preview(data([invalid]), in: book, revision: 7, currentDisplay: UUID())
                }
            }
        }
        for violation in [[save(other, "X"), forget(other, "X")], [forget(other, "Saved Å")]] {
            let batch = try data([addition] + violation)
            #expect(throws: ConfigurationProposal.Failure.invalid) {
                _ = try ConfigurationProposal.preview(batch, in: book, revision: 7, only: id)
            }
        }
        for (field, value) in [("rows", "02"), ("rows", "0"), ("rows", "3"), ("widths", "26,37/37"),
                               ("widths", "50/49"), ("name", " "), ("name", "A\u{200B}B")] {
            var invalid = addition
            invalid[field] = value
            let batch = try data([removal, invalid])
            #expect(throws: (any Error).self) {
                _ = try ConfigurationProposal.preview(batch, in: book, revision: 7, only: id)
            }
        }
    }
}

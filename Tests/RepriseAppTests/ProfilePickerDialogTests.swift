import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

/// Pure values only. No dialog is shown and no directory is read.
struct ProfilePickerDialogTests {
    @Test func choicesShowSavedLabelsAndReuse() throws {
        let first = UUID(), second = UUID(), third = UUID()
        var book = ProfileBook()
        let work = try book.add(label: "Arbete", directory: "Profile 2")
        let home = try book.add(label: "Privat", directory: "Default")
        try book.link(first, to: work.id)
        try book.link(second, to: work.id)
        try book.link(third, to: home.id)
        // A reference left by a removed workspace must not be counted.
        try book.link(UUID(), to: home.id)

        let found = try ["Default", "Profile 2", "Profile 3"].map { try #require(ProfileDirectory($0)) }
        let workspaces = [(id: first, name: "A"), (id: second, name: "B"), (id: third, name: "C")]
        let choices = ProfileChoice.choices(found, book: book, workspaces: workspaces, active: third)

        #expect(choices.map(\.directory) == found)
        #expect(choices.map(\.saved) == [home, work, nil])
        #expect(choices.map(\.workspaces) == [["C"], ["A", "B"], []])
        #expect(choices.map(\.isCurrent) == [true, false, false])
        #expect(choices.map(\.title) == ["Default · Privat · Används här", "Profile 2 · Arbete · 2 arbetsytor",
                                         "Profile 3 · Inte sparad"])
    }
}

import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Taking back an assistant's change piece by piece. Synthetic workspaces only, and a catalogue in a folder of the
/// test's own.
@MainActor
struct AssistantUndoTests {
    private func proposal(_ changes: String, in book: ProjectBook, revision: Int64 = 1) throws -> ConfigurationProposal {
        try ConfigurationProposal.preview(Data(#"{"version":1,"revision":\#(revision),"changes":[\#(changes)]}"#.utf8),
                                          in: book, revision: revision)
    }

    private func tabs(_ pages: String...) throws -> ProjectResources {
        try ProjectResources(tabs: pages.map { "https://example.test/" + $0 }, chat: nil, document: nil)
    }

    private var one: ProjectResources { get throws { try tabs("ett") } }

    /// Two workspaces. The first has a saved web page.
    private func start() throws -> ProjectBook {
        var book = try ProjectBook(names: ["Alfa", "Beta"])
        var options = ProjectOptions.empty
        options.resources = try tabs("ett")
        try book.setOptions(options, for: book.active)
        return book
    }

    private func project(_ id: UUID, in book: ProjectBook) throws -> ProjectBook.Project {
        try #require(book.projects.first { $0.id == id })
    }

    @Test func everyValueGoesBackWhenNothingHasChangedSince() throws {
        let before = try start(), id = before.active
        let after = try proposal(#"""
        {"op":"resources","id":"\#(id)","tabs":""},
        {"op":"rename","id":"\#(id)","name":"Gamma"},
        {"op":"layout","id":"\#(id)","layout":"thirds"},
        {"op":"zones","id":"\#(id)","name":"Rutnät","widths":"30/70","rows":"1"},
        {"op":"preferences","id":"\#(id)","highContrast":"true","dragModifier":"option"}
        """#, in: before).after
        #expect(after != before)
        let undone = AssistantUndo.catalogue(before: before, after: after, current: after)
        #expect(undone.book == before && undone.left.isEmpty && undone.restored >= 5)
    }

    /// The fault: the earlier undo put the whole catalogue back and gave up after any save, also a switch.
    @Test func aSwitchAndWorkElsewhereDoNotStandInTheWay() throws {
        let before = try start(), id = before.active, other = before.projects[1].id
        let after = try proposal(#"{"op":"resources","id":"\#(id)","tabs":""}"#, in: before).after
        var current = after
        try current.select(other)
        try current.rename(other, to: "Mitt eget namn")
        _ = try current.create("Min nya")
        let undone = AssistantUndo.catalogue(before: before, after: after, current: current)
        #expect(undone.left.isEmpty && undone.restored == 1)
        let page = try one
        #expect(try project(id, in: undone.book).options.resources == page)
        // Everything that the user did meanwhile stands.
        #expect(undone.book.active == other && undone.book.projects.count == 3)
        #expect(try project(other, in: undone.book).name == "Mitt eget namn")
    }

    @Test func whatTheUserHasChangedSinceIsLeftAndNamed() throws {
        let before = try start(), id = before.active
        let after = try proposal(#"""
        {"op":"resources","id":"\#(id)","tabs":""},
        {"op":"rename","id":"\#(id)","name":"Gamma"},
        {"op":"preferences","id":"\#(id)","highContrast":"true"}
        """#, in: before).after
        var current = after
        var options = try project(id, in: current).options
        options.resources = try tabs("mitt-eget")
        try current.setOptions(options, for: id)
        try current.rename(id, to: "Delta")

        let undone = AssistantUndo.catalogue(before: before, after: after, current: current)
        let now = try project(id, in: undone.book)
        // The user's page and name stand. The contrast is still as the assistant left it, so it goes back.
        #expect(now.options.resources == options.resources && now.name == "Delta" && !now.options.highContrast)
        #expect(undone.restored == 1)
        #expect(undone.left == ["En del av inställningarna för Delta har ändrats sedan dess och är kvar."])
        // The text can reach the client, so it names the workspace and no stored value.
        #expect(!undone.left.joined().contains("example.test"))
    }

    @Test func learningIsNeverTurnedOnAgain() throws {
        var before = try start()
        let id = before.active
        var options = try project(id, in: before).options
        options.learning = true
        try before.setOptions(options, for: id)
        let after = try proposal(#"""
        {"op":"preferences","id":"\#(id)","learning":"false","highContrast":"true"}
        """#, in: before).after
        let undone = AssistantUndo.catalogue(before: before, after: after, current: after)
        let now = try project(id, in: undone.book)
        #expect(!now.options.learning && now.options.history == .empty && !now.options.highContrast)
        #expect(undone.left == ["Inlärningen för Alfa är fortsatt avstängd och dess historik är borta."])
    }

    @Test func aCreatedWorkspaceGoesOnlyWhileItIsUntouchedAndEmpty() throws {
        let before = try start()
        let after = try proposal(#"{"op":"create","name":"Gamma","layout":"halves"}"#, in: before).after
        let created = try #require(after.projects.last).id
        let gone = AssistantUndo.catalogue(before: before, after: after, current: after)
        #expect(gone.book == before && gone.restored == 1 && gone.left.isEmpty)

        let kept = ["Arbetsytan Gamma används eller har ändrats och är kvar."]
        // Windows or links are there.
        let used = AssistantUndo.catalogue(before: before, after: after, current: after) { $0 != created }
        #expect(used.book == after && used.restored == 0 && used.left == kept)
        // The user is in it.
        var active = after
        try active.select(created)
        #expect(AssistantUndo.catalogue(before: before, after: after, current: active).book == active)
        // The user has given it another layout.
        var changed = after
        try changed.setLayout(.thirds, for: created)
        let stays = AssistantUndo.catalogue(before: before, after: after, current: changed)
        #expect(stays.book == changed && stays.left == kept)
        // The user has removed it already. Nothing to do and nothing to report.
        let already = AssistantUndo.catalogue(before: before, after: after, current: before)
        #expect(already.book == before && already.restored == 0 && already.left.isEmpty)
    }

    @Test func aRemovedWorkspaceComesBackInItsPlaceWithoutLearning() throws {
        var before = try ProjectBook(names: ["Alfa", "Beta", "Gamma"])
        let removed = before.projects[1].id
        var options = ProjectOptions.empty
        options.learning = true
        options.resources = try tabs("ett")
        try before.setOptions(options, for: removed)
        let after = try proposal(#"{"op":"remove","id":"\#(removed)"}"#, in: before).after
        #expect(after.projects.map(\.name) == ["Alfa", "Gamma"])

        let undone = AssistantUndo.catalogue(before: before, after: after, current: after)
        #expect(undone.book.projects.map(\.name) == ["Alfa", "Beta", "Gamma"] && undone.restored == 1)
        let back = try project(removed, in: undone.book)
        #expect(back.symbol == before.projects[1].symbol && back.options.resources == options.resources)
        #expect(!back.options.learning && back.options.history == .empty)
        #expect(undone.left == ["Inlärningen för Beta är avstängd och dess historik är borta."])

        // A workspace that the user created meanwhile has taken its symbol or its name.
        var taken = after
        _ = try taken.create("Beta")
        let blocked = AssistantUndo.catalogue(before: before, after: after, current: taken)
        #expect(blocked.book == taken && blocked.restored == 0)
        #expect(blocked.left == ["Arbetsytan Beta kunde inte återskapas, eftersom dess namn eller plats är upptagen."])
    }

    @Test func aNameThatIsTakenIsLeftAndTheRestGoesBack() throws {
        let before = try start(), id = before.active, other = before.projects[1].id
        let after = try proposal(#"""
        {"op":"rename","id":"\#(id)","name":"Gamma"},
        {"op":"preferences","id":"\#(id)","highContrast":"true"}
        """#, in: before).after
        var current = after
        try current.rename(other, to: "Alfa")
        let undone = AssistantUndo.catalogue(before: before, after: after, current: current)
        let now = try project(id, in: undone.book)
        // The contrast goes back all the same.
        #expect(now.name == "Gamma" && !now.options.highContrast && undone.restored == 1)
        #expect(undone.left == ["Namnet Alfa är upptaget, så arbetsytan heter fortfarande Gamma."])
    }

    /// The same thing through the saved catalogue: the whole-catalogue undo is gone after any save, and the
    /// piece by piece one still works.
    @Test func theCatalogueIsRestoredAfterALaterSave() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let before = desktop.book, id = before.active, other = before.projects[1].id
        let plan = try proposal(#"""
        {"op":"resources","id":"\#(id)","tabs":"https://example.test/ny"},
        {"op":"preferences","id":"\#(id)","highContrast":"true"}
        """#, in: before, revision: desktop.revision)
        try desktop.applyConfiguration(plan)
        #expect(desktop.canUndoConfiguration)
        try desktop.edit { try $0.rename(other, to: "Mitt eget namn") }
        #expect(!desktop.canUndoConfiguration)

        let undone = AssistantUndo.catalogue(before: plan.before, after: plan.after, current: desktop.book)
        try desktop.edit { $0 = undone.book }
        #expect(desktop.active.options == before.projects[0].options && undone.left.isEmpty)
        #expect(desktop.book.projects[1].name == "Mitt eget namn")
        #expect(try Desktop(directory: root).book == desktop.book)
    }

    // MARK: - The reply

    @Test func theReplyNeverClaimsMoreThanWasDone() {
        var all = AssistantUndo.Outcome()
        all.restored = 2
        #expect(AssistantUndo.text("Ändrade arbetsytan Alfa.", all) == "Ångrat: Ändrade arbetsytan Alfa.")
        all.notes = ["På plats: Notes i zon 1."]
        #expect(AssistantUndo.text("Ändrade arbetsytan Alfa.", all) == "Ångrat: Ändrade arbetsytan Alfa. På plats: Notes i zon 1.")

        var part = AssistantUndo.Outcome()
        part.restored = 1
        part.left = ["Du har bytt arbetsyta sedan dess, så bytet togs inte tillbaka."]
        #expect(AssistantUndo.text("Ändrade arbetsytan Alfa.", part)
            == "Delvis ångrat: Ändrade arbetsytan Alfa. Du har bytt arbetsyta sedan dess, så bytet togs inte tillbaka.")

        var none = AssistantUndo.Outcome()
        none.left = ["Zonlayouten har ändrats sedan dess och är kvar."]
        let text = AssistantUndo.text("Ändrade arbetsytan Alfa.", none)
        #expect(text == "Inget kunde ångras av: Ändrade arbetsytan Alfa. Zonlayouten har ändrats sedan dess och är kvar.")
        #expect(!text.contains("Ångrat"))
    }

    @Test func aStepThatFailsIsNamedAndDoesNotStopTheNext() {
        var result = AssistantUndo.Outcome()
        result.step("Första steget misslyckades.") { throw AssistantFailure("Fönstret svarar inte.") }
        result.step("Andra steget misslyckades.") {}
        #expect(result.restored == 1 && result.left == ["Första steget misslyckades. Fönstret svarar inte."])
        #expect(AssistantUndo.text("X.", result).hasPrefix("Delvis ångrat: X."))
    }

    // MARK: - What counts as a change

    @Test func aRequestThatChangedNothingIsNotAStepToUndo() throws {
        var change = AssistantControl.Change()
        change.summary = "Ändrade arbetsytan Alfa."
        change.project = UUID()
        #expect(change.isEmpty && change.parts.isEmpty)
        change.added = [.legacy("test.notes")]
        #expect(!change.isEmpty && change.parts == ["Kopplar loss det som kopplades. Fönster i arbetsytan som visas minimeras."])
        #expect(AssistantControl.Change(summary: "x", previous: UUID()).isEmpty == false)
        #expect(AssistantControl.Change().id != AssistantControl.Change().id)
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        var settings = AssistantControl.Change()
        settings.catalogue = (book, book)
        #expect(!settings.isEmpty && settings.parts.count == 1 && settings.parts[0].contains("Avstängd inlärning slås inte på"))
    }
}

/// A window that moves where it is told.
@MainActor
private final class MarkWindow: PlacementWindow {
    var closed = false
    var current = CGRect(x: 0, y: 0, width: 100, height: 100)
    func frame() throws -> CGRect { current }
    func place(_ frame: CGRect, ifUnchanged expected: CGRect?) throws -> CGRect? {
        guard current == expected else { return nil }
        current = frame
        return frame
    }
}

/// An assistant's undo moves windows back only if the placement to undo is its own.
@MainActor
struct AssistantPlacementMarkTests {
    @Test func theMarkTellsWhoseThePlacementIs() throws {
        let history = PlacementHistory<MarkWindow>(), window = MarkWindow()
        func place(_ frame: CGRect) throws {
            try history.apply([(window, frame)], allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
        }
        // The user places a window.
        try place(CGRect(x: 10, y: 10, width: 200, height: 200))
        let users = history.recorded
        #expect(users == 1 && history.canUndo)
        // An arrangement that finds every window in place records nothing, so the placement to undo is the user's.
        try history.apply([], allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
        #expect(history.recorded == users && history.canUndo)
        // One that moves a window records its own.
        try place(CGRect(x: 50, y: 50, width: 300, height: 300))
        #expect(history.recorded == users + 1)
        // A placement that is refused moves nothing and leaves the mark.
        #expect(throws: Desktop.Problem.changed) {
            try history.apply([(window, .zero)], allowed: { _ in false }, reachable: { _ in true }, canWrite: { true })
        }
        #expect(history.recorded == users + 1)
    }
}

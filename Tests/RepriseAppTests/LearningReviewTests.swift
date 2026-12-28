import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct LearningReviewTests {
    private let display = UUID()
    private let roles = [UUID(), UUID()]

    private func entry(_ widths: [[Int]], dismissed: Bool = false) throws -> ZoneLearning.Entry {
        var learning = ZoneLearning()
        for visit in widths {
            try learning.record(display: display, roles: roles, visit: UUID(), widths: visit)
        }
        if dismissed { learning.dismiss(display: display, roles: roles) }
        return try #require(learning.entries.first)
    }

    @Test
    func titleShowsLatestWidthsAndDisplay() throws {
        let entry = try entry([[50, 50], [60, 40]])

        #expect(LearningReview.title(entry, number: 1, display: display)
            == "Grupp 1 · den här skärmen · 60/40")
        #expect(LearningReview.title(entry, number: 2, display: UUID())
            == "Grupp 2 · annan skärm · 60/40")
        #expect(LearningReview.title(entry, number: 3, display: nil)
            == "Grupp 3 · okänd skärm · 60/40")
    }

    @Test
    func detailsListVisitsOldestFirst() throws {
        let details = LearningReview.details(try entry([[50, 50], [60, 40], [70, 30]]))
        let lines = details.components(separatedBy: "\n")

        #expect(Array(lines.prefix(4)) == [
            "Kolumnbredder i procent, äldsta besöket först",
            "Besök 1 · 50/50",
            "Besök 2 · 60/40",
            "Besök 3 · 70/30"
        ])
    }

    @Test
    func detailsExplainEveryStateInWords() throws {
        let few = LearningReview.details(try entry([[60, 40]]))
        let different = LearningReview.details(try entry([[50, 50], [60, 40], [70, 30]]))
        let matching = LearningReview.details(try entry([[58, 42], [62, 38], [60, 40]]))
        let hidden = LearningReview.details(
            try entry([[60, 40], [60, 40], [60, 40]], dismissed: true)
        )

        #expect(few.contains("registrerat 1 av 3 besök."))
        #expect(different.contains("Bredderna skiljer sig för mycket"))
        #expect(matching.contains("återkommande mönster med bredderna 60/40."))
        #expect(hidden.contains("Förslaget är dolt tills ett annat mönster återkommer."))
        #expect(!hidden.contains("återkommande mönster med bredderna"))
        for details in [few, different, matching, hidden] {
            #expect(details.hasSuffix("Inget ändras automatiskt."))
        }
    }

    @Test
    func alertStaysHiddenAndNeverDeletesImplicitly() throws {
        _ = NSApplication.shared
        let entry = try entry([[60, 40]])
        let alert = LearningReview.alert(entry, number: 1, display: display, project: "Studio")

        alert.layout()
        #expect(!alert.window.isVisible)
        try #require(alert.buttons.count == 2)
        let done = alert.buttons[0]
        let delete = alert.buttons[1]

        #expect(done.title == "Klar")
        #expect(done.isEnabled && !done.isHidden)
        #expect(done.keyEquivalent == "\u{1b}")
        #expect(done.keyEquivalentModifierMask.isEmpty)
        #expect(!done.hasDestructiveAction)

        #expect(delete.title == "Radera gruppen")
        #expect(delete.isEnabled && !delete.isHidden)
        #expect(delete.keyEquivalent.isEmpty)
        #expect(delete.hasDestructiveAction)

        #expect(alert.window.defaultButtonCell == nil)
        #expect(alert.window.initialFirstResponder === done)
    }

    @Test
    func alertExplainsDeletionWithoutIdentifiers() throws {
        _ = NSApplication.shared
        let entry = try entry([[60, 40]])
        let project = "Studio\nNord"
        let alert = LearningReview.alert(entry, number: 1, display: display, project: project)
        let text = alert.messageText + "\n" + alert.informativeText

        #expect(alert.messageText.contains(ConfigurationReview.quotedName(project)))
        #expect(text.contains(LearningReview.title(entry, number: 1, display: display)))
        #expect(text.contains(LearningReview.details(entry)))
        #expect(text.contains("Bara den här gruppens historik raderas."))
        #expect(text.contains("Sparade layouter finns kvar."))
        #expect(text.contains("Du kan inte ångra raderingen."))
        for id in [display] + roles {
            #expect(!text.localizedCaseInsensitiveContains(id.uuidString))
        }
    }
}

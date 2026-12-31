import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// A refusal is a notice, and a dialog is kept for what must not vanish unread. Nothing is shown here.
@MainActor
struct FailureReportTests {
    private struct Plain: Error {}
    private struct Worded: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    private func text(_ count: Int) -> String { String(repeating: "a", count: count) }

    @Test func aNoticeHoldsWhatCanBeReadBeforeItGoes() {
        #expect(StatusNotice.holds(""))
        #expect(StatusNotice.holds(text(116)))
        #expect(!StatusNotice.holds(text(117)))
        // The limit is where the ten seconds start to cut the reading time.
        for count in [0, 60, 116] { #expect(StatusNotice.duration(for: text(count), atWindow: false) < StatusNotice.longest) }
        #expect(StatusNotice.duration(for: text(117), atWindow: false) == StatusNotice.longest)
    }

    @Test func anOrdinaryRefusalIsANoticeWithTheFailureSymbol() {
        for problem in [Desktop.Problem.noWindow, .pinned, .shared, .wrongOwner, .inUse, .noGroup, .noPermission,
                        .changed, .activeRemoval, .protectedProfile, .alreadyLinked] {
            #expect(FailureReport.of(problem) == .notice(problem.rawValue, .failure), "\(problem)")
        }
        #expect(FailureReport.of(ProjectBook.Failure.duplicateName)
            == .notice("Välj ett unikt namn med 1 till 40 tecken. Du kan ha upp till 12 arbetsytor.", .failure))
        #expect(FailureReport.of(ProjectBook.Failure.full) == FailureReport.of(ProjectBook.Failure.invalidName))
        #expect(FailureReport.of(Worded(text: "Temat är ogiltigt och har inte sparats."))
            == .notice("Temat är ogiltigt och har inte sparats.", .failure))
    }

    /// The window is linked, or the change holds for now. The text says what is left to look at.
    @Test func aCommandThatDidPartOfItsWorkIsAWarning() {
        let misfit = ZoneMisfit(text: text(300))
        #expect(FailureReport.of(misfit) == .notice(misfit.text, .warning))
        #expect(FailureReport.of(Desktop.Problem.unsupported)
            == .notice("Appen kunde inte bekräfta placeringen. Reprise försökte återställa den.", .warning))
        #expect(FailureReport.of(AutoLinkFailure.notUpdated) == .notice(AutoLinkFailure.notUpdated.rawValue, .warning))
        #expect(FailureReport.kind(of: AutoLinkFailure.notRemoved) == .warning)
        #expect(FailureReport.kind(of: AutoLinkFailure.forgotten) == .failure)
        #expect(FailureReport.kind(of: ResourceRecall.Failure.partial(reason: nil)) == .warning)
        #expect(FailureReport.kind(of: ResourceRecall.Failure.edge) == .failure)
    }

    /// Windows may still be hidden or out of place, or the saved list is not the one in use.
    @Test func whatTheUserHasToCheckStaysADialogAtAnyLength() {
        for problem in [Desktop.Problem.incomplete, .partialPlacement, .retryPlacement, .externalEdit, .restart] {
            #expect(FailureReport.of(problem) == .dialog(title: FailureReport.title, message: problem.rawValue))
        }
        #expect(StatusNotice.holds(Desktop.Problem.incomplete.rawValue))
        #expect(FailureReport.of(ProjectBook.Failure.invalidLocation)
            == .dialog(title: "Reprise kunde inte slutföra åtgärden", message: FailureReport.unconfirmedSave))
        // Nothing is known about what an error without a text left behind.
        #expect(FailureReport.of(Plain())
            == .dialog(title: FailureReport.title,
                       message: "Kontrollera fönstren i Dock och behörigheten för fönsterstyrning."))
    }

    /// A command with a title of its own reaches the same texts, and a short one would otherwise be a notice.
    @Test func whatTheUserHasToCheckStaysADialogAlsoUnderATitleOfItsOwn() {
        let title = "Arbetsytan kunde inte bytas"
        #expect(StatusNotice.holds(title + ". " + Desktop.Problem.incomplete.rawValue))
        for problem in [Desktop.Problem.incomplete, .partialPlacement, .retryPlacement, .externalEdit, .restart] {
            #expect(FailureReport.titled(title, problem.rawValue) == .dialog(title: title, message: problem.rawValue))
        }
        // A refusal that leaves nothing to check is still a notice.
        #expect(FailureReport.titled(title, Desktop.Problem.noWindow.rawValue)
            == .notice(title + ". " + Desktop.Problem.noWindow.rawValue, .failure))
    }

    @Test func aTextTooLongToReadInTimeStaysADialog() {
        for problem in [Desktop.Problem.pinnedEverywhere, .notVisible, .positionScreen] {
            #expect(!StatusNotice.holds(problem.rawValue))
            #expect(FailureReport.of(problem) == .dialog(title: FailureReport.title, message: problem.rawValue))
        }
        #expect(FailureReport.of(AutoLinkFailure.notRemoved)
            == .dialog(title: FailureReport.title, message: AutoLinkFailure.notRemoved.rawValue))
        #expect(FailureReport.of(Worded(text: text(116))) == .notice(text(116), .failure))
        #expect(FailureReport.of(Worded(text: text(117))) == .dialog(title: FailureReport.title, message: text(117)))
    }

    /// The detail alone does not say what failed, so the title comes first in the notice.
    @Test func aFailureWithItsOwnTitleKeepsItInTheNotice() {
        #expect(FailureReport.titled("Edge-fönstret kunde inte kopplas", "Edge-fönstret är redan kopplat.")
            == .notice("Edge-fönstret kunde inte kopplas. Edge-fönstret är redan kopplat.", .failure))
        #expect(FailureReport.titled("Inget Word-dokument är sparat",
                                     "Lägg först till ett lokalt dokument i arbetsytans resurser.")
            == .notice("Inget Word-dokument är sparat. Lägg först till ett lokalt dokument i arbetsytans resurser.",
                       .failure))
        let long = "Visa dokumentet i ett eget Word-fönster. Flera kopior eller ett annat fönster utan en tydlig "
            + "dokumentadress kan hindra återkopplingen."
        #expect(FailureReport.titled("Word-fönstret kunde inte kopplas", long)
            == .dialog(title: "Word-fönstret kunde inte kopplas", message: long))
    }

    @Test func theSummariesOfOpenedAndRestoredAppsHaveAKind() {
        #expect(AppDelegate.resumeKind(.init(opened: ["A"], linked: ["A"])) == .done)
        #expect(AppDelegate.resumeKind(.init(opened: ["A", "B"], linked: ["A"])) == .warning)
        #expect(AppDelegate.resumeKind(.init(opened: ["A"], linked: ["A"], failed: [.legacy("test.c")])) == .warning)
        #expect(AppDelegate.restoreKind(.init(linked: ["A"])) == .neutral)
        #expect(AppDelegate.restoreKind(.init(linked: ["A"], failed: ["test.c"])) == .warning)
        #expect(AppDelegate.restoreKind(.init(ambiguous: ["A"])) == .warning)
    }

    /// Where a dialog with nothing but OK is still shown. Each is there for a reason: the user asked to read it,
    /// or it tells of a state that has to be checked. A new one fails here until it is added with its reason.
    @Test func everyDialogWithOneButtonIsThereForAReason() throws {
        let kept = [
            "About.swift": 1,                 // Asked for: name, version and build.
            "AppDelegate.swift": 2,           // Asked for: the help. At start: the saved files could not be moved.
            "FailureReport.swift": 1,         // The dialog that this type decides on.
            "PositionMenu.swift": 2,          // Asked for: the last switch and the log of automatic links.
            "ProjectActions.swift": 3,        // After opening resources or Edge: what the user has to check.
            "SavedFileRepair.swift": 1,       // A saved file could not be moved aside.
            "SettingsPanelAssistant.swift": 1, // Asked for: how assistant control works.
            "SettingsPanelLinks.swift": 1     // Asked for: why a link is not saved.
        ]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/RepriseApp")
        var found: [String: Int] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let count = text.components(separatedBy: #"button: "OK""#).count - 1
            if count > 0 { found[file.lastPathComponent] = count }
        }
        #expect(found == kept)
    }
}

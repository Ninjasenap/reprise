#if DEBUG
import AppKit
import RepriseMac
import Testing
@testable import RepriseApp

/// Quitting while Reprise shows a dialog, at logout and after a signal. No dialog is shown and no window is touched.
@MainActor
struct QuitRequestTests {
    private let window = HiddenWindow(pid: 10, started: 1234.5, number: 77)

    private final class Count { var value = 0 }

    /// The delegate, the note of its folder and how many times the windows have been shown.
    private func delegate(remaining: Int, _ body: (AppDelegate, QuitNote, Count) throws -> Void) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root), directory: root)
        let releases = Count()
        let revealed = [window]
        app.quitSeams.release = {
            releases.value += 1
            return (remaining, revealed, [], [])
        }
        try body(app, QuitNote(directory: root), releases)
    }

    @Test func aQuitWhileADialogIsOpenIsNotRefused() throws {
        try delegate(remaining: 0) { app, note, releases in
            app.quitSeams.ask = {
                Issue.record("No question may be asked on top of an open dialog")
                return false
            }
            app.modal = true
            #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
            #expect(releases.value == 1)
            #expect(note.take() == [window])
        }
    }

    @Test func theUserIsAskedOnlyWhenWindowsRemainAndSomeoneCanAnswer() throws {
        try delegate(remaining: 2) { app, note, releases in
            var asked = 0, answer = false
            app.quitSeams.ask = {
                asked += 1
                return answer
            }
            // Staying keeps the links and writes nothing.
            #expect(app.applicationShouldTerminate(.shared) == .terminateCancel)
            #expect(asked == 1 && releases.value == 1)
            #expect(note.take().isEmpty)
            // A later attempt shows the windows again, which is what the question offers.
            answer = true
            #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
            #expect(asked == 2 && releases.value == 2)
            #expect(note.take() == [window])
        }
    }

    @Test func logoutAndSignalsLetGoWithoutAQuestion() throws {
        try delegate(remaining: 2) { app, note, releases in
            app.quitSeams.ask = {
                Issue.record("Nobody can answer")
                return false
            }
            app.quitSignalled = true
            #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
            #expect(releases.value == 1)
            #expect(note.take() == [window])
        }
    }

    @Test func aDialogThatIsOpenIsAbandonedWithoutASecondOne() throws {
        try delegate(remaining: 2) { app, note, releases in
            app.quitSeams.ask = {
                Issue.record("No question may be asked on top of an open dialog")
                return false
            }
            app.modal = true
            #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
            #expect(releases.value == 1)
            #expect(note.take() == [window])
        }
    }

    @Test func aRequestFromOutsideAsksAppKitOnce() throws {
        try delegate(remaining: 0) { app, _, _ in
            var terminated = 0
            app.quitSeams.terminate = { terminated += 1 }
            app.quitSeams.abort = { Issue.record("Nothing is open") }
            // The seam returns, as AppKit does when the user chose to stay.
            #expect(app.requestQuit(unattended: false))
            #expect(terminated == 1 && !app.quitUnattended)
            #expect(app.requestQuit(unattended: true))
            #expect(terminated == 2 && app.quitUnattended)
        }
    }

    /// Logout while Reprise asks about windows that could not be shown. The question ends, the note is written
    /// and the quit that asked finishes. AppKit is not asked a second time.
    @Test func logoutEndsAnOpenQuestionAndTheFirstQuitFinishes() throws {
        try delegate(remaining: 2) { app, note, releases in
            var aborted = 0
            app.quitSeams.terminate = { Issue.record("The quit is already under way") }
            app.quitSeams.abort = { aborted += 1 }
            app.quitSeams.ask = {
                // Another program asks again. The question stands.
                #expect(app.requestQuit(unattended: false))
                #expect(aborted == 0)
                #expect(!app.requestQuit(unattended: true))
                // The aborted dialog gives no answer.
                return false
            }
            #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
            #expect(aborted == 1 && releases.value == 1)
            #expect(note.take() == [window])
        }
    }

    @Test func theRulesForAskingAndForSystemReasons() {
        #expect(QuitRules.step(remaining: 1, dialogOpen: false, unattended: false) == .ask)
        #expect(QuitRules.step(remaining: 0, dialogOpen: false, unattended: false) == .leave)
        #expect(QuitRules.step(remaining: 1, dialogOpen: true, unattended: false) == .leave)
        #expect(QuitRules.step(remaining: 1, dialogOpen: false, unattended: true) == .leave)

        func code(_ text: String) -> OSType { text.utf8.reduce(0) { $0 << 8 | OSType($1) } }
        for reason in ["logo", "rlgo", "rrst", "rest", "rsdn", "shut"] { #expect(QuitRules.system(reason: code(reason))) }
        #expect(!QuitRules.system(reason: nil))
        #expect(!QuitRules.system(reason: 0))
        #expect(!QuitRules.system(reason: code("quit")))

        #expect(!QuitRules.unattended(signalled: false, sincePowerOff: nil))
        #expect(QuitRules.unattended(signalled: true, sincePowerOff: nil))
        #expect(QuitRules.unattended(signalled: false, sincePowerOff: .seconds(20)))
        #expect(QuitRules.unattended(signalled: false, sincePowerOff: QuitRules.poweringOff))
        #expect(!QuitRules.unattended(signalled: false, sincePowerOff: QuitRules.poweringOff + .seconds(1)))
    }
}
#endif

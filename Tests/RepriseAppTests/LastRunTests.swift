#if DEBUG
import AppKit
import RepriseMac
import Testing
@testable import RepriseApp

/// What a run leaves for the next one when it does not end in order, and what the next one offers.
/// Invented process numbers, a temporary folder and no real window.
@MainActor
struct LastRunTests {
    private func folder(_ body: (SessionMarker, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(SessionMarker(directory: directory), directory.appendingPathComponent(SessionMarker.name))
    }

    @Test func theMarkerIsPrivateAndHoldsNoNames() throws {
        try folder { marker, file in
            #expect(marker.last() == .nothing)
            #expect(marker.write(.running, pid: 4242, started: 1_700_000_000_123_456))
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            let content = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            #expect(Set(content.keys) == ["version", "pid", "started", "state", "session"])
            // Which start of the Mac and which login: two identifiers, no name.
            let session = try #require(content["session"] as? [String: Any])
            #expect(Set(session.keys) == ["boot", "login"])
            #expect(marker.remove())
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(marker.remove())
        }
    }

    @Test func aRunThatNeverRemovedItsMarkerDidNotEndInOrder() throws {
        try folder { marker, file in
            // The process is gone, or its number now belongs to a process that started at another time.
            marker.write(.running, pid: 4242, started: 100)
            #expect(marker.last(me: 7, started: { _ in nil }) == .ended(.running))
            #expect(marker.last(me: 7, started: { _ in 101 }) == .ended(.running))
            #expect(FileManager.default.fileExists(atPath: file.path))
            marker.write(.unfinished, pid: 4242, started: 100)
            #expect(marker.last(me: 7, started: { _ in nil }) == .ended(.unfinished))
            // Still running, and it is another process than the one that asks.
            #expect(marker.last(me: 7, started: { $0 == 4242 ? 100 : nil }) == .working(4242))
            // This run's own marker says nothing about the last one.
            #expect(marker.last(me: 4242, started: { _ in 100 }) == .nothing)
        }
    }

    /// A logout, a restart or a shutdown can leave the marker. At the next login every app has been started anew,
    /// so nothing that the run hid is still hidden by it.
    @Test func aMarkerFromAnEarlierLoginSaysNothingAboutTheWindowsNow() throws {
        try folder { marker, _ in
            let then = LoginSession(boot: "start-a", login: 100_015)
            for state in [SessionMarker.State.running, .unfinished] {
                #expect(marker.write(state, pid: 4242, started: 100, session: then))
                // The same login: the run did not end in order, and its windows may still be hidden.
                #expect(marker.last(me: 7, started: { _ in nil }, here: then) == .ended(state))
                // Logged out and in again, and the Mac started again. The login numbers begin anew at each start.
                #expect(marker.last(me: 7, started: { _ in nil }, here: LoginSession(boot: "start-a", login: 100_200)) == .earlier)
                #expect(marker.last(me: 7, started: { _ in nil }, here: LoginSession(boot: "start-b", login: 100_015)) == .earlier)
                // A login that cannot be told is taken to be the same one, so the start asks.
                #expect(marker.last(me: 7, started: { _ in nil }, here: nil) == .ended(state))
            }
            // A copy that is still running stops the start whichever login it belongs to.
            #expect(marker.last(me: 7, started: { $0 == 4242 ? 100 : nil }, here: LoginSession(boot: "start-b", login: 1))
                    == .working(4242))
        }
    }

    @Test func aMarkerThatDoesNotSayWhichLoginStillAsks() throws {
        try folder { marker, file in
            let now = LoginSession(boot: "start-b", login: 100_200)
            // As an earlier build wrote it.
            try Data(#"{"version":1,"pid":4242,"started":100,"state":"unfinished"}"#.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #expect(marker.last(me: 7, started: { _ in nil }, here: now) == .ended(.unfinished))
            // Written by a run that could not read its own login.
            #expect(marker.write(.running, pid: 4242, started: 100, session: nil))
            #expect(marker.last(me: 7, started: { _ in nil }, here: now) == .ended(.running))
            // One that cannot be read at all.
            try Data("{}".utf8).write(to: file)
            #expect(marker.last(me: 7, started: { _ in nil }, here: now) == .ended(.running))
        }
    }

    @Test func theLoginOfThisProcessCanBeRead() throws {
        let here = try #require(LoginSession.current)
        // The kernel's identifier of this start of the Mac, and the number of the audit session that this
        // process runs in. The number depends on how the tests were started, so only its being the same at
        // every look is checked.
        #expect(UUID(uuidString: here.boot) != nil)
        #expect(LoginSession.current == here)
    }

    @Test func aMarkerThatCannotBeReadStillCounts() throws {
        try folder { marker, file in
            for text in ["", "{}", "[1]", "{\"version\":2,\"pid\":1,\"started\":1,\"state\":\"running\"}",
                         String(repeating: " ", count: 5000)] {
                try Data(text.utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                #expect(marker.last(me: 7, started: { _ in nil }) == .ended(.running))
            }
            marker.write(.unfinished, pid: 4242, started: 100)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(marker.last(me: 7, started: { _ in 100 }) == .ended(.running))
            #expect(marker.remove())
            let real = file.deletingLastPathComponent().appendingPathComponent("real")
            try Data("x".utf8).write(to: real)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: real)
            #expect(marker.last(me: 7, started: { _ in nil }) == .ended(.running))
            // Writing never follows the link.
            #expect(marker.write(.running, pid: 7, started: 5))
            #expect(try Data(contentsOf: real) == Data("x".utf8))
        }
    }

    private struct App: Equatable { let id: Int; var hidden = false; var windows: [Int]? = [] }

    /// A desktop of invented apps. Each question costs `cost`, as a question to a slow app would.
    private final class Desk {
        var apps: [App]
        var minimized: Set<Int>
        var silent: Set<Int> = []
        var refuses: Set<Int> = []
        var time = ContinuousClock.now
        var cost: Duration = .milliseconds(10)
        var shown: [Int] = [], restored: [Int] = [], questions = 0

        init(_ apps: [App], minimized: Set<Int>) {
            self.apps = apps
            self.minimized = minimized
        }

        var reveal: RevealAll<App, Int> {
            RevealAll(apps: { self.apps }, hidden: { $0.hidden }, unhide: { app in
                self.shown.append(app.id)
                return !self.refuses.contains(app.id)
            }, windows: { app in
                self.ask()
                return app.windows
            }, minimized: { window in
                self.ask()
                return self.silent.contains(window) ? nil : self.minimized.contains(window)
            }, restore: { window in
                self.ask()
                self.restored.append(window)
                return !self.refuses.contains(window)
            }, now: { self.time })
        }

        private func ask() {
            questions += 1
            time += cost
        }
    }

    @Test func everyHiddenAppAndEveryMinimizedWindowComesBack() {
        let desk = Desk([App(id: 1, hidden: true, windows: [10, 11]), App(id: 2, windows: [20]),
                         App(id: 3, hidden: true, windows: [])], minimized: [11, 20])
        let outcome = desk.reveal.run(limit: .seconds(8), windowControl: true)
        #expect(outcome == .init(apps: 2, windows: 2, silent: 0, complete: true))
        #expect(desk.shown == [1, 3] && desk.restored == [11, 20])
    }

    @Test func anAppThatDoesNotAnswerIsLeftAndTheOthersAreStillShown() {
        let desk = Desk([App(id: 1, windows: nil), App(id: 2, windows: [20, 21, 22]), App(id: 3, windows: [30]),
                         App(id: 4, hidden: true, windows: [40, 41])], minimized: [20, 22, 30, 40, 41])
        // The second app stops answering at its second window, and the last one refuses to take a window out.
        desk.silent = [21]
        desk.refuses = [40]
        let outcome = desk.reveal.run(limit: .seconds(8), windowControl: true)
        #expect(outcome == .init(apps: 1, windows: 2, silent: 3, complete: true))
        #expect(desk.restored == [20, 30, 40])
    }

    @Test func nothingIsAskedOnceTheTimeIsUsedUp() {
        let apps = (1...40).map { App(id: $0, windows: [$0 * 100]) }
        let desk = Desk(apps, minimized: Set(apps.map { $0.id * 100 }))
        desk.cost = .milliseconds(400)
        let outcome = desk.reveal.run(limit: .seconds(8), windowControl: true)
        #expect(!outcome.complete)
        // Twenty questions fill the time. None is put after that.
        #expect(desk.questions == 20)
        #expect(outcome.windows == 6 && desk.restored.count == 6)
    }

    @Test func withoutWindowControlOnlyHiddenAppsAreShown() {
        let desk = Desk([App(id: 1, hidden: true, windows: [10]), App(id: 2, hidden: true, windows: [20])], minimized: [10, 20])
        desk.refuses = [2]
        let outcome = desk.reveal.run(limit: .seconds(8), windowControl: false)
        #expect(outcome == .init(apps: 1, windows: 0, silent: 1, complete: true))
        #expect(desk.questions == 0 && desk.restored.isEmpty)
    }

    @Test func theQuestionSaysWhatTheButtonDoes() {
        #expect(LastRun.title(.running) == "Reprise avslutades oväntat")
        #expect(LastRun.title(.unfinished) == "Reprise avslutades innan alla fönster hade visats")
        #expect(LastRun.buttons == ["Visa alla fönster", "Låt dem vara"])
        for control in [true, false] {
            let text = LastRun.message(windowControl: control)
            // Reprise cannot tell its own from the user's, and says so.
            #expect(text.contains("Reprise vet inte längre vilka det själv lade undan"))
            #expect(text.contains("även dem du själv"))
            #expect(text.contains("Inget stängs."))
            #expect(!text.contains("—") && !text.contains("–"))
        }
        #expect(LastRun.message(windowControl: true).contains("alla minimerade fönster"))
        #expect(LastRun.message(windowControl: true).contains("högst tio sekunder"))
        #expect(LastRun.message(windowControl: false).contains("saknar behörighet för fönsterstyrning"))
        // What the text promises holds: the limit and one last question stay under ten seconds.
        #expect(LastRun.Reveal.limit <= .seconds(9))
    }

    @Test func theNoticeCountsWhatWasDone() {
        typealias Outcome = LastRun.Outcome
        #expect(LastRun.notice(Outcome(), windowControl: true) == "Inga dolda appar eller minimerade fönster hittades.")
        #expect(LastRun.notice(Outcome(apps: 1, windows: 3), windowControl: true)
                == "Visade 1 dold app och tog fram 3 fönster ur Dock.")
        #expect(LastRun.notice(Outcome(apps: 2, windows: 0, silent: 1, complete: false), windowControl: true)
                == "Visade 2 dolda appar och tog fram 0 fönster ur Dock. 1 app svarade inte. Tiden tog slut. Titta i Dock efter resten.")
        #expect(LastRun.notice(Outcome(apps: 0, windows: 0, silent: 2), windowControl: true)
                == "Inga dolda appar eller minimerade fönster hittades. 2 appar svarade inte.")
        #expect(LastRun.notice(Outcome(apps: 2), windowControl: false) == "Visade 2 dolda appar. Minimerade fönster ligger kvar i Dock.")
        #expect(LastRun.notice(Outcome(), windowControl: false) == "Inga dolda appar hittades. Minimerade fönster ligger kvar i Dock.")
    }

    private func delegate(_ body: (AppDelegate, SessionMarker) throws -> Void) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root), directory: root)
        app.startSeams.windowControl = { true }
        app.startSeams.reveal = {
            Issue.record("Nothing may be shown without the user's answer")
            return .init()
        }
        try body(app, SessionMarker(directory: root))
    }

    /// How the look at the last run ended: whether the start went on, and the copy it must give way to.
    private struct Settled: Equatable {
        var went = 0
        var working: pid_t?
    }

    private func settle(_ app: AppDelegate) -> Settled {
        var settled = Settled()
        app.settleLastRun { working in
            settled.went += 1
            settled.working = working
        }
        return settled
    }

    /// A user who answers at once.
    private func answer(_ app: AppDelegate, _ choice: @escaping (_ title: String, _ message: String) -> LastRun.Choice?) {
        app.startSeams.askLastRun = { title, message, answer in
            answer(choice(title, message))
            return {}
        }
    }

    @Test func aCleanStartAsksNothing() throws {
        try delegate { app, marker in
            answer(app) { _, _ in
                Issue.record("Nothing to ask about")
                return nil
            }
            #expect(settle(app) == Settled(went: 1))
            #expect(!app.questionWaits)
            #expect(!app.askedAtStart && app.startNotice == nil)
            #expect(marker.last() == .nothing)
        }
    }

    @Test func aMarkerFromAnEarlierLoginIsForgottenWithoutAQuestion() throws {
        try delegate { app, marker in
            marker.write(.unfinished, pid: 4242, started: 100, session: LoginSession(boot: "an earlier start", login: 100_015))
            answer(app) { _, _ in
                Issue.record("Every app has been started anew since that login")
                return .reveal
            }
            #expect(settle(app) == Settled(went: 1))
            #expect(!app.askedAtStart && app.startNotice == nil)
            let file = app.directory.appendingPathComponent(SessionMarker.name)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func afterACrashTheStartOffersToShowEveryWindow() throws {
        try delegate { app, marker in
            marker.write(.running, pid: 4242, started: 100)
            var titles: [String] = [], reveals = 0
            answer(app) { title, message in
                titles.append(title)
                #expect(message == LastRun.message(windowControl: true))
                return .reveal
            }
            app.startSeams.reveal = {
                reveals += 1
                // The marker is still there while the windows are shown.
                #expect(marker.last() == .ended(.running))
                return .init(apps: 1, windows: 2)
            }
            #expect(settle(app) == Settled(went: 1))
            #expect(titles == ["Reprise avslutades oväntat"] && reveals == 1)
            #expect(app.askedAtStart && !app.questionWaits)
            #expect(app.startNotice == "Visade 1 dold app och tog fram 2 fönster ur Dock.")
            #expect(marker.last() == .nothing)
        }
    }

    @Test func leavingTheWindowsForgetsTheMarkerWithoutTouchingThem() throws {
        try delegate { app, marker in
            marker.write(.unfinished, pid: 4242, started: 100)
            var titles: [String] = []
            answer(app) { title, _ in
                titles.append(title)
                return .leave
            }
            #expect(settle(app) == Settled(went: 1))
            #expect(titles == ["Reprise avslutades innan alla fönster hade visats"])
            #expect(app.askedAtStart && app.startNotice == nil)
            #expect(marker.last() == .nothing)
        }
    }

    @Test func withoutAnAnswerTheNextStartAsksAgain() throws {
        try delegate { app, marker in
            marker.write(.running, pid: 4242, started: 100)
            answer(app) { _, _ in nil }
            #expect(settle(app) == Settled(went: 1))
            #expect(app.startNotice == nil)
            #expect(marker.last() == .ended(.running))
        }
    }

    /// The question holds up nothing but the start. Until it is answered Reprise reads nothing, hides nothing and
    /// writes nothing, and opening Reprise once more leads to the question.
    @Test func theStartWaitsForTheAnswerAndChangesNothingMeanwhile() throws {
        _ = NSApplication.shared
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let marker = SessionMarker(directory: root)
        marker.write(.running, pid: 4242, started: 100)
        QuitNote(directory: root).write([HiddenWindow(pid: 10, started: 1234.5, number: 77)])
        func contents() throws -> [String: Data] {
            try Dictionary(uniqueKeysWithValues: files.contentsOfDirectory(atPath: root.path).map {
                ($0, try Data(contentsOf: root.appendingPathComponent($0)))
            })
        }
        let before = try contents()
        #expect(Set(before.keys) == [SessionMarker.name, QuitNote.name])

        let app = AppDelegate(directory: root)
        app.startSeams.windowControl = { true }
        var reveals = 0, forwards = 0
        var pending: ((LastRun.Choice?) -> Void)?
        app.startSeams.reveal = {
            reveals += 1
            return .init(apps: 1, windows: 2)
        }
        app.startSeams.askLastRun = { title, _, answer in
            #expect(title == "Reprise avslutades oväntat")
            pending = answer
            return { forwards += 1 }
        }
        var settled = Settled()
        app.settleLastRun { working in
            settled.went += 1
            settled.working = working
        }

        // Asked, and nothing more.
        let answer = try #require(pending)
        #expect(settled.went == 0 && app.questionWaits && app.askedAtStart)
        #expect(app.desktop == nil && reveals == 0 && app.startNotice == nil)
        #expect(try contents() == before)

        // Opening Reprise once more brings the question forward, and shows no dial.
        #expect(app.applicationShouldHandleReopen(.shared, hasVisibleWindows: false))
        app.reopened()
        #expect(forwards == 2 && !app.dial.visible)
        #expect(settled.went == 0 && reveals == 0)
        #expect(try contents() == before)

        // The answer is acted on once, and the start goes on once.
        answer(.reveal)
        #expect(settled == Settled(went: 1) && reveals == 1 && !app.questionWaits)
        #expect(app.startNotice == "Visade 1 dold app och tog fram 2 fönster ur Dock.")
        #expect(marker.last() == .nothing)
        answer(.reveal)
        answer(.leave)
        #expect(settled.went == 1 && reveals == 1)
        // The question is gone, so there is nothing to bring forward.
        app.reopened()
        #expect(forwards == 2)
    }

    @Test func aQuitWhileTheQuestionWaitsLeavesItForTheNextStart() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = SessionMarker(directory: root)
        marker.write(.unfinished, pid: 4242, started: 100)
        let app = AppDelegate(directory: root)
        app.startSeams.windowControl = { true }
        app.startSeams.reveal = {
            Issue.record("Nothing may be shown without the user's answer")
            return .init()
        }
        app.startSeams.askLastRun = { _, _, _ in {} }
        var went = 0
        app.settleLastRun { _ in went += 1 }
        #expect(app.questionWaits && went == 0)
        // Nothing has been hidden by this run, so there is nothing to show and nothing to write.
        #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
        #expect(went == 0 && marker.last() == .ended(.unfinished))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [SessionMarker.name])
    }

    @Test func theQuestionIsAWindowOfItsOwnThatHoldsUpNothing() {
        _ = NSApplication.shared
        var answers: [Int] = []
        let question = StartQuestion(title: LastRun.title(.running), message: LastRun.message(windowControl: true),
                                     buttons: LastRun.buttons, escape: 1) { answers.append($0) }
        let panel = question.panel
        // Made, and not shown until it is asked for.
        #expect(!panel.isVisible)
        // It cannot be closed or minimized away, it stays when another app comes in front, and it is above
        // ordinary windows on the Space that the user is looking at.
        #expect(panel.styleMask == [.titled])
        #expect(!panel.hidesOnDeactivate && panel.level == .modalPanel)
        #expect(panel.collectionBehavior.contains(.moveToActiveSpace))
        #expect(panel.title == "Reprise")
        // The buttons in the order of the choices. Return gives the first and Escape the harmless one.
        let buttons = question.buttons
        #expect(buttons.map(\.title) == LastRun.buttons)
        #expect(buttons.map(\.keyEquivalent) == ["\r", "\u{1b}"])
        // The whole text is on the panel, where VoiceOver reads it.
        var texts: [String] = []
        func look(_ view: NSView) {
            if let label = view as? NSTextField { texts.append(label.stringValue) }
            view.subviews.forEach(look)
        }
        look(try! #require(panel.contentView))
        #expect(texts == [LastRun.title(.running), LastRun.message(windowControl: true)])
        // One answer, however many times a button is pressed.
        buttons[1].performClick(nil)
        buttons[0].performClick(nil)
        buttons[1].performClick(nil)
        #expect(answers == [1] && !panel.isVisible)
    }

    @Test func theMenuOfAStartThatWaitsLeadsToTheQuestionAndOut() {
        _ = NSApplication.shared
        var shown = 0, quits = 0
        let start = StartMenu(show: { shown += 1 }, quit: { quits += 1 })
        #expect(start.menu.items.map(\.title) == ["Visa frågan som väntar på svar", "Avsluta Reprise"])
        #expect(start.menu.items.allSatisfy { $0.isEnabled && $0.target === start } && !start.menu.autoenablesItems)
        // Without this AppKit drops the action of a row while a dialog runs as a modal session.
        #expect(start.worksWhenModal())
        start.menu.performActionForItem(at: 0)
        #expect(shown == 1 && quits == 0)
        start.menu.performActionForItem(at: 1)
        #expect(shown == 1 && quits == 1)
        for text in [StartMenu.showTitle, StartMenu.quitTitle, StartMenu.waiting] {
            #expect(!text.contains("—") && !text.contains("–") && !text.lowercased().contains("projekt"))
        }
    }

    /// Two starts within the same moment can both pass the first look. Only one of them may ask.
    @Test func theQuestionIsLeftToACopyThatStartedFirst() throws {
        try delegate { app, marker in
            marker.write(.running, pid: 4242, started: 100)
            var looks = 0
            app.startSeams.verdict = {
                looks += 1
                return .yield(to: 777)
            }
            answer(app) { _, _ in
                Issue.record("The copy that started first asks")
                return .reveal
            }
            #expect(settle(app) == Settled(went: 1, working: 777))
            #expect(looks == 1 && app.startedFirst == 777 && !app.questionWaits && !app.askedAtStart)
            // Nothing of the last run has been touched.
            #expect(marker.last() == .ended(.running))
        }
    }

    @Test func aStartThatIsAloneAsksAfterOneMoreLook() throws {
        try delegate { app, marker in
            marker.write(.running, pid: 4242, started: 100)
            var looks = 0, asked = 0
            app.startSeams.verdict = {
                looks += 1
                return .run
            }
            answer(app) { _, _ in
                // Looked before the question was put.
                #expect(looks == 1)
                asked += 1
                return .leave
            }
            #expect(settle(app) == Settled(went: 1))
            #expect(looks == 1 && asked == 1 && app.startedFirst == nil)
        }
    }

    /// The answer can come long after the question. A copy that has begun to work by then has hidden windows of
    /// its own and written its own marker.
    @Test func anAnswerNeverTouchesTheWindowsOrTheMarkerOfACopyThatWorks() throws {
        try delegate { app, marker in
            marker.write(.unfinished, pid: 4242, started: 100)
            var pending: ((LastRun.Choice?) -> Void)?
            app.startSeams.askLastRun = { _, _, answer in
                pending = answer
                return {}
            }
            var settled = Settled()
            app.settleLastRun { working in
                settled.went += 1
                settled.working = working
            }
            #expect(settled.went == 0 && app.questionWaits)
            // The process that runs the tests stands in for the other copy.
            let other = getppid()
            let started = try #require(ProcessFacts.started(other))
            marker.write(.running, pid: other, started: started)
            let answer = try #require(pending)
            answer(.reveal)
            // Nothing was shown, since the reveal seam of this helper records an issue, and this start gives way.
            #expect(settled == Settled(went: 1, working: other) && !app.questionWaits)
            #expect(app.startNotice == nil && marker.last() == .working(other))
        }
    }

    @Test func aMarkerOfACopyThatIsStillAtWorkStopsTheStart() throws {
        try delegate { app, marker in
            // The process that runs the tests stands in for another copy.
            let other = getppid()
            let started = try #require(ProcessFacts.started(other))
            marker.write(.running, pid: other, started: started)
            answer(app) { _, _ in
                Issue.record("The other copy has not ended")
                return nil
            }
            #expect(settle(app) == Settled(went: 1, working: other))
            #expect(marker.last() == .working(other))
        }
    }

    private func quitting(remaining: Int, _ body: (AppDelegate, SessionMarker) throws -> Void) throws {
        try delegate { app, marker in
            app.quitSeams.release = { (remaining, [], [], []) }
            marker.write(.running, started: ProcessFacts.started(getpid()) ?? 0)
            #expect(marker.last() == .nothing)
            try body(app, marker)
        }
    }

    @Test func aQuitThatShowedEveryWindowRemovesTheMarker() throws {
        try quitting(remaining: 0) { app, marker in
            #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
            #expect(marker.last(me: 1, started: { _ in nil }) == .nothing)
        }
    }

    @Test func aQuitThatTheUserAcceptedRemovesTheMarkerAndOneThatWasDeclinedKeepsIt() throws {
        try quitting(remaining: 1) { app, marker in
            var answer = false
            app.quitSeams.ask = { answer }
            #expect(app.applicationShouldTerminate(.shared) == .terminateCancel)
            // Still at work.
            #expect(marker.last(me: 1, started: { _ in nil }) == .ended(.running))
            answer = true
            #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
            #expect(marker.last(me: 1, started: { _ in nil }) == .nothing)
        }
    }

    @Test func aQuitThatLeftWindowsWithNobodyToAskSaysSoToTheNextStart() throws {
        for dialog in [false, true] {
            try quitting(remaining: 1) { app, marker in
                app.quitSeams.ask = {
                    Issue.record("Nobody can answer")
                    return false
                }
                app.quitSignalled = !dialog
                app.modal = dialog
                #expect(app.applicationShouldTerminate(.shared) == .terminateNow)
                #expect(marker.last(me: 1, started: { _ in nil }) == .ended(.unfinished))
            }
        }
    }
}
#endif

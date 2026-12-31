import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

/// What one run of Reprise tells the next about hidden windows.
struct QuitNoteTests {
    private let window = HiddenWindow(pid: 10, started: 1234.5678901, number: 77)

    private func folder(_ body: (QuitNote, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(QuitNote(directory: directory), directory.appendingPathComponent(QuitNote.name))
    }

    @MainActor @Test func onlyTheLinkedCopyWaitsForRestore() {
        let id = "test.synthetic.leftovers"
        let one = AppKey(bundleID: id, location: "/Applications/One.app")
        let two = AppKey(bundleID: id, location: "/Applications/Two.app")
        func waits(_ key: AppKey, for saved: AppKey, sole: AppKey?) -> Bool {
            LinkedCopies.matches(key, pid: 1, contains: { $0 == saved }, sole: { _ in sole })
        }
        #expect(waits(one, for: one, sole: nil))
        #expect(!waits(two, for: one, sole: nil))
        #expect(!waits(one, for: .legacy(id), sole: nil))
        #expect(waits(one, for: .legacy(id), sole: one))
        #expect(!waits(two, for: .legacy(id), sole: one))
    }

    @Test func theNoteIsPrivateAndReadOnce() throws {
        try folder { note, file in
            note.write([window])
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            let text = try String(contentsOf: file, encoding: .utf8)
            let content = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            #expect(Set(content.keys) == ["version", "written", "windows", "links"])
            #expect((content["windows"] as? [[String: Any]])?.map { Set($0.keys) } == [["pid", "started", "number"]])
            #expect(note.take() == [window])
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(note.take().isEmpty)
        }
    }

    /// The start is compared for equality at the next start, so the note must not round it.
    @Test func aStartFromTheKernelSurvivesTheNoteExactly() throws {
        let start = try #require(ProcessStart.of(pid: getpid())).timeIntervalSinceReferenceDate
        let own = HiddenWindow(pid: getpid(), started: start, number: 77)
        try folder { note, _ in
            note.write([own])
            let read = try #require(note.take().first)
            #expect(read.started.bitPattern == start.bitPattern)
            #expect(read == own && read.processLives)
        }
    }

    @Test func aLaterQuitReplacesTheNote() throws {
        try folder { note, file in
            note.write([window])
            note.write([])
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func anOldFutureOrDamagedNoteGivesNothingAndIsDeleted() throws {
        try folder { note, file in
            let now = Date()
            for (offset, count) in [(0, 1), (QuitNote.lifetime, 1), (QuitNote.lifetime + 1, 0), (-1, 0)] {
                note.write([window], now: now)
                #expect(note.take(now: now + offset).count == count)
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
            for text in ["", "{}", "[1]", String(repeating: " ", count: 70_000)] {
                try Data(text.utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                #expect(note.take().isEmpty)
                #expect(!FileManager.default.fileExists(atPath: file.path))
            }
        }
    }

    @Test func aNoteOthersCanReadOrALinkIsRefused() throws {
        try folder { note, file in
            note.write([window])
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(note.take().isEmpty)
            note.write([window])
            let real = file.deletingLastPathComponent().appendingPathComponent("real")
            try FileManager.default.moveItem(at: file, to: real)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: real)
            #expect(note.take().isEmpty)
            #expect(FileManager.default.fileExists(atPath: real.path))
        }
    }

}

/// The whole sequence after a restart, with fake windows. Nothing here asks an app or the window server.
@MainActor
struct LeftoverTests {
    private final class Window {
        let entry: HiddenWindow
        var concealed = false, belongs = false, inFront = false, stubborn = false, slow = false
        init(_ pid: Int32, _ number: UInt32) { entry = HiddenWindow(pid: pid, started: 1, number: number) }
    }

    @MainActor
    private final class Rig {
        let visit = UUID(), start = ContinuousClock.now
        let windows: [Window]
        var log: [LeftoverCode] = [], hides = 0, blocked: LeftoverCode?, answers = true, input = InputCount(presses: 5, secondsSince: 60)
        var alike = false
        /// What the user was told had been put away.
        var told: [Window] = []
        private(set) var left: Leftovers<Window>!

        /// `noted` are the windows from the note, if not all of them. `open` as when Reprise starts.
        init(_ windows: Window..., front: pid_t? = nil, noted: [Window]? = nil, open: Bool = false) {
            self.windows = windows
            left = Leftovers((noted ?? windows).map(\.entry), visit: visit, front: front, input: input, now: start,
                             open: open) { [unowned self] in log.append($0) }
            left.putAway = { [unowned self] in told += $0 }
        }

        func press() { input = InputCount(presses: input.presses + 1, secondsSince: 0) }

        func attempt(at seconds: Double, held: Set<pid_t> = [], visit: UUID? = nil) {
            left.attempt(held: held, visit: visit ?? self.visit, input: input, now: start + .seconds(seconds), desk: LeftoverDesk(
                blocked: { self.blocked },
                find: { noted in
                    guard self.answers else { return [] }
                    let open = self.windows.filter { !$0.concealed && noted.contains($0.entry) }
                    return open.map { ($0, self.alike ? open.map(\.entry) : [$0.entry]) }
                },
                belongs: { $0.belongs }, inFront: { $0.inFront },
                hide: { chosen in
                    self.hides += 1
                    for window in chosen where !window.stubborn && !window.slow { window.concealed = true }
                }, concealed: { $0.concealed }))
        }
    }

    @Test func windowsArePutAwayAtOnce() {
        let rig = Rig(Window(10, 1), Window(20, 2))
        rig.attempt(at: 1)
        #expect(rig.windows.allSatisfy(\.concealed) && rig.left.windows.isEmpty && rig.log == [.putAway, .putAway])
    }

    /// The first attempts fail for one reason after another, and nothing is lost.
    @Test func aFailedAttemptIsMadeAgain() {
        let window = Window(10, 1), rig = Rig(window)
        rig.answers = false
        rig.attempt(at: 1)
        rig.attempt(at: 2)
        #expect(rig.left.windows == [window.entry] && rig.log == [.notFound])
        rig.answers = true
        for (time, code) in [(3.0, LeftoverCode.buttonDown), (4, .busy), (5, .switchedOff)] {
            rig.blocked = code
            rig.attempt(at: time)
            #expect(rig.log.last == code && rig.hides == 0)
        }
        rig.blocked = nil
        window.stubborn = true
        rig.attempt(at: 6)
        #expect(rig.log.last == .noEffect && rig.left.windows == [window.entry])
        window.stubborn = false
        rig.attempt(at: 7)
        #expect(window.concealed && rig.left.windows.isEmpty && rig.hides == 2)
        #expect(rig.log == [.notFound, .buttonDown, .busy, .switchedOff, .noEffect, .putAway])
    }

    /// The window server no longer lists it by then.
    @Test func aWindowThatGoesAwayLateIsConfirmedNextTime() {
        let window = Window(10, 1), rig = Rig(window)
        window.slow = true
        rig.attempt(at: 1)
        window.concealed = true
        rig.attempt(at: 2)
        #expect(rig.log == [.noEffect, .putAway] && rig.left.windows.isEmpty && rig.hides == 1)
    }

    @Test func oneThatNeverSucceedsEndsWithItsReasons() {
        let window = Window(10, 1), other = Window(20, 2), rig = Rig(window, other)
        window.stubborn = true
        for time in [1.0, 2, 4, 8, 16] { rig.attempt(at: time) }
        #expect(other.concealed && !window.concealed && rig.left.windows == [window.entry])
        rig.attempt(at: QuitNote.lifetime)
        #expect(rig.left.windows.isEmpty && rig.log == [.putAway, .noEffect, .late])
        let hides = rig.hides
        rig.attempt(at: QuitNote.lifetime + 1)
        #expect(rig.hides == hides)
    }

    /// Quitting shows the windows, and macOS then activates one app after another.
    @Test func activationsWithoutAPressAreNoChoice() {
        let rig = Rig(Window(10, 1), Window(20, 2), front: 30)
        rig.left.activated(10, input: rig.input, now: rig.start + .seconds(1))
        rig.left.focusChanged(in: 20, input: rig.input, now: rig.start + .seconds(1))
        rig.attempt(at: 1.2)
        // A press can be counted up to half a second late.
        #expect(rig.log == [.held, .held] && rig.hides == 0)
        rig.left.settle(rig.input, now: rig.start + .seconds(1.6))
        // Typing long afterwards, in another app, does not change that.
        rig.press()
        rig.attempt(at: 5)
        #expect(rig.windows.allSatisfy(\.concealed) && rig.log == [.held, .held, .putAway, .putAway])
    }

    @Test func anAppThatTheUserChoosesKeepsItsWindows() {
        let rig = Rig(Window(10, 1), Window(20, 2), Window(20, 3), front: 10)
        rig.press()
        // Returning to the app that was in front, for example when Krans closes.
        rig.left.activated(10, input: rig.input, now: rig.start + .seconds(1))
        rig.left.activated(20, input: rig.input, now: rig.start + .seconds(1.5))
        rig.attempt(at: 2)
        #expect(rig.windows.map(\.concealed) == [true, false, false])
        #expect(rig.log == [.visited, .visited, .putAway] && rig.left.windows.isEmpty)
        let late = Rig(Window(10, 1))
        late.left.focusChanged(in: 10, input: late.input, now: late.start + .seconds(1))
        late.press()
        late.left.settle(late.input, now: late.start + .seconds(1.5))
        late.attempt(at: 2)
        #expect(late.log == [.visited] && late.hides == 0)
    }

    @Test func theWindowInFrontWaitsUntilItIsLeftOrUsed() {
        let window = Window(10, 1), rig = Rig(window, front: 10)
        window.inFront = true
        rig.attempt(at: 1)
        #expect(rig.log == [.inFront] && rig.left.windows == [window.entry])
        window.inFront = false
        rig.attempt(at: 2)
        #expect(window.concealed && rig.log == [.inFront, .putAway])
        let used = Window(10, 1), other = Rig(used, front: 10)
        used.inFront = true
        other.press()
        other.attempt(at: 1)
        used.inFront = false
        other.attempt(at: 2)
        #expect(!used.concealed && other.log == [.visited])
    }

    @Test func onlyAppsLinkedHereWaitForTheSavedLinks() {
        let here = Window(10, 1), rig = Rig(here, Window(20, 2))
        rig.attempt(at: 1, held: [10])
        #expect(rig.windows.map(\.concealed) == [false, true] && rig.log == [.held, .putAway])
        here.belongs = true
        rig.attempt(at: 2)
        #expect(!here.concealed && rig.log.last == .linkedHere && rig.hides == 1)
    }

    /// Putting one window away moves focus to the next, which is not a choice even if the user typed before.
    @Test func focusMovedByReprisesOwnStepIsNoChoice() {
        let slow = Window(20, 2), rig = Rig(Window(10, 1), slow)
        slow.stubborn = true
        rig.press()
        rig.attempt(at: 1)
        rig.left.activated(20, input: rig.input, now: rig.start + .seconds(1.1))
        slow.stubborn = false
        rig.attempt(at: 2)
        #expect(slow.concealed && rig.log == [.putAway, .noEffect, .putAway])
    }

    // MARK: Windows that the start links only to other workspaces

    /// The note names one window. The start then links another one elsewhere, which goes the same way, and the
    /// user is told about that one only: the first was out of view a moment ago as well.
    @Test func aWindowLinkedOnlyElsewhereAtStartIsPutAwayAndTold() {
        let old = Window(10, 1), linked = Window(20, 2), rig = Rig(old, linked, noted: [old], open: true)
        // Both got their links back. Only the second was not in the note.
        rig.left.add([old.entry, linked.entry])
        #expect(rig.left.windows == [old.entry, linked.entry])
        rig.attempt(at: 1)
        #expect(old.concealed && linked.concealed && rig.left.windows.isEmpty && rig.left.open)
        #expect(rig.told.count == 1 && rig.told.first === linked && rig.log == [.putAway, .putAway])
    }

    /// The rules for the note hold for these windows too: never the window in front, never an app that the user
    /// has turned to since the start, never one that belongs here.
    @Test func aWindowLinkedElsewhereAtStartIsLeftWhenInFrontChosenOrLinkedHere() {
        let front = Window(10, 1), chosen = Window(20, 2), here = Window(30, 3)
        let rig = Rig(front, chosen, here, front: 10, noted: [], open: true)
        front.inFront = true
        here.belongs = true
        rig.left.add([front.entry, chosen.entry, here.entry])
        rig.press()
        rig.left.activated(20, input: rig.input, now: rig.start + .seconds(1))
        rig.left.settle(rig.input, now: rig.start + .seconds(1.5))
        rig.attempt(at: 2)
        #expect(rig.hides == 0 && rig.told.isEmpty && rig.windows.allSatisfy { !$0.concealed })
        #expect(Set(rig.log) == [.visited, .linkedHere])
    }

    /// Nothing is added once every saved link has been looked at, after a switch or when the time has run out.
    @Test func nothingIsAddedOnceTheStartIsOver() {
        let window = Window(10, 1)
        let closed = Rig(window, noted: [], open: true)
        closed.left.close()
        closed.left.add([window.entry])
        #expect(closed.left.windows.isEmpty && !closed.left.open)
        let switched = Rig(window, noted: [], open: true)
        switched.attempt(at: 1, visit: UUID())
        switched.left.add([window.entry])
        #expect(switched.left.windows.isEmpty && !switched.left.open)
        // A list that only holds the note takes nothing more, as before.
        let plain = Rig(window, noted: [])
        plain.left.add([window.entry])
        #expect(plain.left.windows.isEmpty)
    }

    @Test func theNoticeNamesEachAppOnceAndTheWorkspace() {
        #expect(AppDelegate.putAwayNotice([], workspace: "Kod") == nil)
        #expect(AppDelegate.putAwayNotice(["Anteckningar"], workspace: "Kod")
            == "Lade undan Anteckningar, som inte hör till Kod. Fönstret visas igen på sin arbetsyta eller när du tar fram det från Dock.")
        #expect(AppDelegate.putAwayNotice(["Anteckningar", "Kartor", "Anteckningar"], workspace: "Skriva")
            == "Lade undan Anteckningar och Kartor, som inte hör till Skriva. Fönstren visas igen på sin arbetsyta eller när du tar fram dem från Dock.")
    }

    @Test func aSwitchEndsIt() {
        let rig = Rig(Window(10, 1))
        rig.attempt(at: 1, visit: UUID())
        #expect(rig.log == [.workspaceChanged] && rig.left.windows.isEmpty && rig.hides == 0)
    }

    /// Krans opens at launch and can stay open longer than the whole lifetime.
    @Test func timeWithKransOpenDoesNotCount() {
        let window = Window(10, 1), rig = Rig(window), hour = 3600.0
        rig.left.cover(true, now: rig.start + .seconds(1))
        rig.attempt(at: 2)
        rig.left.cover(true, now: rig.start + .seconds(3))
        rig.attempt(at: hour)
        #expect(rig.log == [.busy] && rig.hides == 0 && rig.left.windows == [window.entry])
        window.stubborn = true
        rig.left.cover(false, now: rig.start + .seconds(hour + 1))
        rig.attempt(at: hour + 1)
        #expect(rig.log == [.busy, .noEffect])
        // One second passed before Krans opened. The rest of the time remains, but no more.
        rig.attempt(at: hour + QuitNote.lifetime - 1)
        #expect(rig.left.windows == [window.entry])
        rig.attempt(at: hour + QuitNote.lifetime)
        #expect(rig.left.windows.isEmpty && rig.log.last == .late)
    }

    @Test func windowsArePutAwayWhenKransCloses() {
        let window = Window(10, 1), rig = Rig(window)
        rig.left.cover(true, now: rig.start)
        rig.attempt(at: 1)
        // Esc is a press but no choice of an app.
        rig.press()
        rig.left.cover(false, now: rig.start + .seconds(600))
        rig.attempt(at: 600.5)
        #expect(window.concealed && rig.log == [.busy, .putAway])
    }

    @Test func aWorkspaceChosenInKransEndsIt() {
        let rig = Rig(Window(10, 1))
        rig.left.cover(true, now: rig.start)
        rig.press()
        rig.left.cover(false, now: rig.start + .seconds(600))
        rig.attempt(at: 600.5, visit: UUID())
        #expect(rig.log == [.workspaceChanged] && rig.left.windows.isEmpty && rig.hides == 0)
    }

    @Test func anAppChosenWhileKransIsOpenKeepsItsWindow() {
        let chosen = Window(10, 1), other = Window(20, 2), rig = Rig(chosen, other, front: 30)
        rig.left.cover(true, now: rig.start)
        rig.press()
        rig.left.activated(10, input: rig.input, now: rig.start + .seconds(600))
        rig.left.cover(false, now: rig.start + .seconds(600))
        rig.attempt(at: 600.5)
        #expect(!chosen.concealed && other.concealed && rig.log == [.visited, .putAway])
    }

    /// `open` tells whether Krans is open at a time. Returns the times of the attempts.
    private func attempts(until end: Duration = .seconds(9999), open: (Duration) -> Bool) async throws -> [Duration] {
        var time = Duration.zero, made: [Duration] = []
        try await Leftovers<Window>.retry(covered: { open(time) }, attempt: {
            made.append(time)
            return time < end
        }, sleep: { time += $0 })
        return made
    }

    @Test func attemptsFollowTheirPausesAndStopWhenDone() async throws {
        #expect(try await attempts { _ in false } == [1, 3, 7, 15, 30].map { .seconds($0) })
        #expect(try await attempts(until: .seconds(3)) { _ in false } == [.seconds(1), .seconds(3)])
    }

    @Test func noAttemptIsSpentWhileKransIsOpen() async throws {
        // Open from the third attempt and for longer than all the pauses together.
        let made = try await attempts { $0 >= .seconds(5) && $0 < .seconds(100) }
        #expect(made == [1, 3, 100.5, 101.5, 103.5, 107.5, 115.5, 130.5].map { .seconds($0) })
    }

    @Test func kransOpenedAgainAtOnceIsWaitedForToo() async throws {
        let made = try await attempts { $0 < .seconds(10) || $0 >= .seconds(10.25) && $0 < .seconds(20) }
        #expect(made.first == .seconds(20.5) && made.count == 6)
    }

    @Test func windowsThatLookAlikeAreConfirmedTogether() {
        let first = Window(10, 1), second = Window(10, 2), rig = Rig(first, second)
        rig.alike = true
        second.stubborn = true
        rig.attempt(at: 1)
        #expect(rig.left.windows.count == 2 && rig.log == [.noEffect, .noEffect])
        second.stubborn = false
        // The one that is left is still told apart, since the window server lists only that.
        rig.attempt(at: 2)
        #expect(first.concealed && second.concealed && rig.left.windows.isEmpty)
    }

    @Test func theReportCountsReasonsWithoutNames() {
        var log = LinkLog()
        #expect(!log.report.contains("omstart:"))
        log.add(LeftoverCode.putAway)
        log.add(LeftoverCode.notFound)
        log.add(LeftoverCode.notFound)
        #expect(log.report.hasSuffix("omstart:\nLades undan igen: 1\n" + LeftoverCode.notFound.text + ": 2"))
        #expect(Set(LeftoverCode.allCases.map(\.text)).count == LeftoverCode.allCases.count)
    }
}

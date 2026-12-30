#if DEBUG
import AppKit
import RepriseMac
import Testing
@testable import RepriseApp

/// A start where the list cannot be opened. A temporary folder, no dialog and no real window.
@MainActor
struct StartFailureTests {
    private let files = FileManager.default
    private let window = HiddenWindow(pid: 10, started: 1234.5, number: 77)

    /// A private folder that exists, as the data folder does after the first run.
    private func folder(_ body: (URL) throws -> Void) throws {
        _ = NSApplication.shared
        let path = files.temporaryDirectory.path
        let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path)
        let root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try body(root)
    }

    private struct Refused: Error {}

    @Test func aStartThatFailsLeavesTheQuitNote() throws {
        try folder { root in
            QuitNote(directory: root).write([window])
            let app = AppDelegate(directory: root)
            var asked = 0
            app.startSeams.open = { _ in throw Refused() }
            app.startSeams.askStart = { _, _, _ in
                asked += 1
                return .quit
            }
            #expect(app.beginSession() == nil)
            #expect(asked == 1 && app.desktop == nil && app.askedAtStart)
            // The only record of the windows that the last run hid is still there for the next start.
            #expect(QuitNote(directory: root).take() == [window])
        }
    }

    @Test func theNoteIsTakenOnceTheListIsOpen() throws {
        try folder { root in
            QuitNote(directory: root).write([window])
            let app = AppDelegate(directory: root)
            app.startSeams.askStart = { _, _, _ in
                Issue.record("The list opens")
                return .quit
            }
            let note = try #require(app.beginSession())
            #expect(note.windows == [window])
            #expect(app.desktop != nil && !app.askedAtStart && app.startNotice == nil)
            #expect(QuitNote(directory: root).take().isEmpty)
        }
    }

    @Test func theUserSeesTheCauseAndMayLookStartOverOrQuit() throws {
        try folder { root in
            // A list, a file beside it that stops the start, and saved links that point into the list.
            _ = try Desktop(directory: root)
            try Data("fixture".utf8).write(to: root.appendingPathComponent("reprise.sqlite-wal"))
            let links = root.appendingPathComponent(DurableStore.folder)
            try files.createDirectory(at: links, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try Data("links".utf8).write(to: links.appendingPathComponent("links.sqlite"))
            let old = try Data(contentsOf: root.appendingPathComponent("reprise.sqlite"))
            QuitNote(directory: root).write([window])

            let app = AppDelegate(directory: root)
            var answers: [StartFailure.Choice] = [.show, .startOver, .startOver]
            var confirmations = [false, true]
            var shown: [URL] = [], asked = 0
            app.startSeams.askStart = { problem, message, buttons in
                asked += 1
                #expect(problem == .sidecar)
                #expect(message == StartFailure.message(.sidecar))
                #expect(buttons == ["Visa mappen", "Börja om med ny lista", "Avsluta"])
                // Nothing has been moved before the user has said yes twice.
                #expect((try? Data(contentsOf: root.appendingPathComponent("reprise.sqlite"))) == old)
                return answers.isEmpty ? .quit : answers.removeFirst()
            }
            app.startSeams.confirmStartOver = { confirmations.removeFirst() }
            app.startSeams.showFolder = { shown.append($0) }
            app.startSeams.tell = { title, _ in Issue.record("Unexpected message: \(title)") }

            let note = try #require(app.beginSession())
            #expect(asked == 3 && shown == [root] && confirmations.isEmpty)
            #expect(note.windows == [window])
            #expect(app.desktop != nil && app.askedAtStart)

            let names = try files.contentsOfDirectory(atPath: root.path)
            let aside = try #require(names.first { $0.hasPrefix("Undanlagd lista ") })
            #expect(app.startNotice == "Ny lista skapad. Den gamla ligger i mappen \(aside).")
            #expect(Set(names) == [aside, "reprise.sqlite"])
            let moved = root.appendingPathComponent(aside)
            #expect(try Set(files.contentsOfDirectory(atPath: moved.path)) == ["reprise.sqlite", "reprise.sqlite-wal", DurableStore.folder])
            #expect(try Data(contentsOf: moved.appendingPathComponent("reprise.sqlite")) == old)
            #expect(try Data(contentsOf: moved.appendingPathComponent(DurableStore.folder + "/links.sqlite")) == Data("links".utf8))
        }
    }

    /// Two starts within the same moment can both pass the first look. The one that started later gives way at
    /// the last point where it has taken nothing that only one copy may have.
    @Test func aStartThatSeesAnEarlierCopyGivesWayBeforeItTakesTheNote() throws {
        try folder { root in
            _ = try Desktop(directory: root)
            QuitNote(directory: root).write([window])
            let before = try Set(files.contentsOfDirectory(atPath: root.path))
            let note = try Data(contentsOf: root.appendingPathComponent(QuitNote.name))
            let app = AppDelegate(directory: root)
            var looks = 0
            app.startSeams.verdict = {
                // Asked when the list is open: an earlier look would not have seen a copy that was still loading.
                #expect(app.desktop != nil)
                looks += 1
                return .yield(to: 4242)
            }
            app.startSeams.askStart = { _, _, _ in
                Issue.record("Nothing is wrong with the list")
                return .quit
            }
            #expect(app.beginSession() == nil)
            #expect(looks == 1 && app.startedFirst == 4242 && !app.askedAtStart)
            // The note is there for the copy that keeps running, and this copy has written nothing.
            #expect(try Set(files.contentsOfDirectory(atPath: root.path)) == before)
            #expect(try Data(contentsOf: root.appendingPathComponent(QuitNote.name)) == note)
            #expect(SessionMarker(directory: root).last() == .nothing)
        }
    }

    @Test func aStartThatIsAloneLooksOnceMoreAndTakesTheNote() throws {
        try folder { root in
            QuitNote(directory: root).write([window])
            let app = AppDelegate(directory: root)
            var looks = 0
            app.startSeams.verdict = {
                #expect(app.desktop != nil)
                // The note is still there when the look is made.
                #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(QuitNote.name).path))
                looks += 1
                return .run
            }
            let note = try #require(app.beginSession())
            #expect(looks == 1 && note.windows == [window] && app.startedFirst == nil)
            #expect(!files.fileExists(atPath: root.appendingPathComponent(QuitNote.name).path))
        }
    }

    /// A list that cannot be opened may be held by the copy that started first. The user is then asked nothing.
    @Test func aListThatCannotBeOpenedIsLeftToACopyThatStartedFirst() throws {
        try folder { root in
            QuitNote(directory: root).write([window])
            let app = AppDelegate(directory: root)
            app.startSeams.open = { _ in throw Refused() }
            app.startSeams.verdict = { .yield(to: 4242) }
            app.startSeams.askStart = { _, _, _ in
                Issue.record("The copy that started first has the list")
                return .quit
            }
            #expect(app.beginSession() == nil)
            #expect(app.startedFirst == 4242 && app.desktop == nil && !app.askedAtStart)
            let names = try files.contentsOfDirectory(atPath: root.path)
            #expect(names == [QuitNote.name])
        }
    }

    @Test func quittingFromTheQuestionMovesNothing() throws {
        try folder { root in
            _ = try Desktop(directory: root)
            try Data("fixture".utf8).write(to: root.appendingPathComponent("reprise.sqlite-wal"))
            let before = try Set(files.contentsOfDirectory(atPath: root.path))
            let app = AppDelegate(directory: root)
            // No answer, as when the dialog is ended from outside.
            app.startSeams.askStart = { _, _, _ in nil }
            app.startSeams.confirmStartOver = {
                Issue.record("Nothing was chosen")
                return true
            }
            #expect(app.beginSession() == nil)
            #expect(try Set(files.contentsOfDirectory(atPath: root.path)) == before)
        }
    }

    @Test func startingOverIsNotDoneWhereItCannotHelp() throws {
        try folder { root in
            _ = try Desktop(directory: root)
            let held = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            try #require(held >= 0)
            defer { close(held) }
            try #require(flock(held, LOCK_EX | LOCK_NB) == 0)
            let app = AppDelegate(directory: root)
            var answers: [StartFailure.Choice] = [.startOver, .quit]
            app.startSeams.askStart = { problem, _, buttons in
                #expect(problem == .busy && buttons == ["Visa mappen", "Avsluta"])
                return answers.removeFirst()
            }
            app.startSeams.confirmStartOver = {
                Issue.record("Not offered while another program holds the folder")
                return true
            }
            #expect(app.beginSession() == nil)
            #expect(answers.isEmpty)
            #expect(try files.contentsOfDirectory(atPath: root.path) == ["reprise.sqlite"])
        }
    }

    @Test func aMoveThatFailsIsToldAndTheQuestionComesBack() throws {
        try folder { root in
            // A list that a file beside it stops, and saved links in a folder that cannot be moved.
            _ = try Desktop(directory: root)
            try Data("fixture".utf8).write(to: root.appendingPathComponent("reprise.sqlite-wal"))
            let links = root.appendingPathComponent(DurableStore.folder)
            try files.createDirectory(at: links, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
            defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: links.path) }
            let app = AppDelegate(directory: root)
            var answers: [StartFailure.Choice] = [.startOver, .quit]
            var told: [String] = []
            app.startSeams.askStart = { problem, _, _ in
                #expect(problem == .sidecar)
                return answers.removeFirst()
            }
            app.startSeams.confirmStartOver = { true }
            app.startSeams.tell = { title, message in
                told.append(title)
                #expect(message == StartFailure.notMovedMessage)
            }
            #expect(app.beginSession() == nil)
            #expect(told == ["Den gamla listan kunde inte flyttas"] && answers.isEmpty)
            // Nothing is deleted. What had been moved by then is in the new folder, and the links are where they were.
            let names = try files.contentsOfDirectory(atPath: root.path)
            let aside = try #require(names.first { $0.hasPrefix("Undanlagd lista ") })
            #expect(Set(names) == [aside, DurableStore.folder])
            #expect(try Set(files.contentsOfDirectory(atPath: root.appendingPathComponent(aside).path))
                    == ["reprise.sqlite", "reprise.sqlite-wal"])
        }
    }

    /// The reviewer's case: the start is refused once, and by the time the folder is looked at again the list reads.
    @Test func whenNothingIsSeenToBeWrongTheStartIsTriedAgainAndNothingIsMoved() throws {
        try folder { root in
            _ = try Desktop(directory: root)
            QuitNote(directory: root).write([window])
            let before = try Data(contentsOf: root.appendingPathComponent("reprise.sqlite"))
            let app = AppDelegate(directory: root)
            var tries = 0
            // Refused from outside the first time, as when another copy holds the folder for a moment.
            app.startSeams.open = { directory in
                tries += 1
                if tries == 1 { throw Refused() }
                return try Desktop(directory: directory)
            }
            // Starting over is not among the buttons. An answer that asks for it anyway moves nothing.
            var answers: [StartFailure.Choice] = [.startOver, .retry]
            app.startSeams.askStart = { problem, message, buttons in
                #expect(problem == .unknown)
                #expect(message == StartFailure.message(.unknown))
                #expect(buttons == ["Försök igen", "Visa mappen", "Avsluta"])
                return answers.removeFirst()
            }
            app.startSeams.confirmStartOver = {
                Issue.record("Not offered for a list that can be read")
                return true
            }
            app.startSeams.tell = { title, _ in Issue.record("Unexpected message: \(title)") }

            let note = try #require(app.beginSession())
            #expect(tries == 2 && answers.isEmpty && note.windows == [window])
            #expect(app.desktop != nil && app.askedAtStart && app.startNotice == nil)
            #expect(try !files.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("Undanlagd") })
            #expect(try Data(contentsOf: root.appendingPathComponent("reprise.sqlite")) == before)
        }
    }

    /// The question can stay open for a long time. What stopped the start may be gone when the user says yes.
    @Test func aListThatReadsByTheTimeOfTheMoveStaysAndTheStartGoesOn() throws {
        try folder { root in
            _ = try Desktop(directory: root)
            let beside = root.appendingPathComponent("reprise.sqlite-wal")
            try Data("fixture".utf8).write(to: beside)
            let before = try Data(contentsOf: root.appendingPathComponent("reprise.sqlite"))
            let app = AppDelegate(directory: root)
            var asked = 0
            var told: [String] = []
            app.startSeams.askStart = { problem, _, buttons in
                asked += 1
                #expect(problem == .sidecar && buttons.contains("Börja om med ny lista"))
                return .startOver
            }
            app.startSeams.confirmStartOver = {
                try? FileManager.default.removeItem(at: beside)
                return true
            }
            app.startSeams.tell = { title, message in
                told.append(title)
                #expect(message == StartFailure.keptMessage)
            }

            #expect(app.beginSession() != nil)
            #expect(asked == 1 && told == [StartFailure.keptTitle])
            #expect(app.desktop != nil && app.startNotice == nil)
            #expect(try !files.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("Undanlagd") })
            #expect(try Data(contentsOf: root.appendingPathComponent("reprise.sqlite")) == before)
        }
    }

    @Test func everyCauseHasItsOwnShortText() {
        let problems = ProjectStore.StartProblem.allCases
        let texts = problems.map(StartFailure.message)
        #expect(Set(texts).count == problems.count)
        for (problem, text) in zip(problems, texts) {
            #expect(text.count < 420)
            #expect(text.contains("Ingen annan lista har lästs in i stället."))
            #expect(!text.contains("—") && !text.contains("–"))
            let offered = StartFailure.choices(problem).map(\.label)
            #expect(offered.contains("Visa mappen") && offered.last == "Avsluta")
            #expect(offered.contains("Börja om med ny lista") == ProjectStore.canStartOver(problem))
            #expect(text.contains("raderar inget") == ProjectStore.canStartOver(problem))
            // Another try is offered exactly where nothing is seen to be wrong, and comes first there.
            #expect(offered.contains("Försök igen") == (problem == .unknown))
            #expect(offered.first == (problem == .unknown ? "Försök igen" : "Visa mappen"))
            #expect(text.contains("Försök igen") == (problem == .unknown))
        }
        // A list that reads is never offered to be moved aside.
        #expect(!ProjectStore.canStartOver(.unknown))
        #expect(StartFailure.choices(.unknown).map(\.choice) == [.retry, .show, .quit])
        #expect(StartFailure.message(.journal).contains("journalfilen"))
        #expect(StartFailure.message(.journal).contains("reprise.sqlite-journal"))
        #expect(StartFailure.message(.busy).contains("annan kopia av Reprise"))
        #expect(StartFailure.message(.newer).contains("nyare version"))
        #expect(StartFailure.confirmMessage.contains("Inget raderas."))
        // The interface says workspace, never project. The file name of the earlier list is not a word of ours.
        let shown = texts + [StartFailure.title, StartFailure.confirmTitle, StartFailure.confirmMessage,
                             StartFailure.notMovedTitle, StartFailure.notMovedMessage, StartFailure.moved(to: "X"),
                             StartFailure.keptTitle, StartFailure.keptMessage]
        for text in shown {
            #expect(!text.lowercased().contains("projekt"), "\(text)")
            #expect(!text.contains("—") && !text.contains("–"), "\(text)")
        }
        #expect(StartFailure.keptTitle.contains("arbetsytor"))
        #expect(StartFailure.title.contains("arbetsytor"))
    }
}
#endif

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
            // Nothing to move: the folder is in order but holds no list, and the list is refused by the seam.
            let app = AppDelegate(directory: root)
            app.startSeams.open = { _ in throw Refused() }
            var answers: [StartFailure.Choice] = [.startOver, .quit]
            var told: [String] = []
            app.startSeams.askStart = { problem, _, _ in
                #expect(problem == .unknown)
                return answers.removeFirst()
            }
            app.startSeams.confirmStartOver = { true }
            app.startSeams.tell = { title, message in
                told.append(title)
                #expect(message == StartFailure.notMovedMessage)
            }
            #expect(app.beginSession() == nil)
            #expect(told == ["Den gamla listan kunde inte flyttas"] && answers.isEmpty)
            let left = try files.contentsOfDirectory(atPath: root.path)
            #expect(left.isEmpty)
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
            #expect(offered.first == "Visa mappen" && offered.last == "Avsluta")
            #expect(offered.contains("Börja om med ny lista") == ProjectStore.canStartOver(problem))
            #expect(text.contains("raderar inget") == ProjectStore.canStartOver(problem))
        }
        #expect(StartFailure.message(.journal).contains("journalfilen"))
        #expect(StartFailure.message(.journal).contains("reprise.sqlite-journal"))
        #expect(StartFailure.message(.busy).contains("annan kopia av Reprise"))
        #expect(StartFailure.message(.newer).contains("nyare version"))
        #expect(StartFailure.confirmMessage.contains("Inget raderas."))
        // The interface says workspace, never project. The file name of the earlier list is not a word of ours.
        let shown = texts + [StartFailure.title, StartFailure.confirmTitle, StartFailure.confirmMessage,
                             StartFailure.notMovedTitle, StartFailure.notMovedMessage, StartFailure.moved(to: "X")]
        for text in shown { #expect(!text.lowercased().contains("projekt"), "\(text)") }
        #expect(StartFailure.title.contains("arbetsytor"))
    }
}
#endif

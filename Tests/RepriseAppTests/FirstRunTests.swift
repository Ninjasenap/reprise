#if DEBUG
import AppKit
import RepriseCore
import SwiftUI
import Testing
@testable import RepriseApp

/// Stands in for macOS and for the app's shortcuts, and counts what the guide asked of them.
@MainActor
private final class Rig {
    var trusted = false
    var asks = 0
    var privacyOpened = 0
    var current = FirstRunSeams.Shortcuts()
    var saved: [ShortcutSettings] = []
    var saveError: (any Error)?
    var said: [String] = []

    var seams: FirstRunSeams {
        FirstRunSeams(
            trusted: { self.trusted },
            // As the app's own request: macOS is asked the first time only.
            ask: {
                self.asks += 1
                return self.asks == 1
            },
            openPrivacy: { self.privacyOpened += 1 },
            shortcuts: { self.current },
            save: {
                if let error = self.saveError { throw error }
                self.saved.append($0)
                self.current.settings = $0
            },
            announce: { self.said.append($0) },
            interval: .milliseconds(10))
    }
}

@MainActor
@Suite("First run")
struct FirstRunTests {
    private static let seeded = ["Atlas", "Studio", "Analys", "Skriva", "Kod", "Arkiv"]

    private func folder() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("Reprise-first-run-" + UUID().uuidString, isDirectory: true)
    }

    /// A guide on a list of its own in a temporary folder. Nothing of the user's is read.
    private func withGuide(_ rig: Rig = Rig(),
                           _ test: @MainActor (FirstRunModel, Rig, AppDelegate, URL) throws -> Void) throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let app = try AppDelegate(testing: Desktop(directory: root))
        try test(FirstRunModel(owner: app, seams: rig.seams), rig, app, root)
        withExtendedLifetime(app) {}
    }

    private func names(_ app: AppDelegate) -> [String] { app.desktop.book.projects.map(\.name) }

    private func go(_ model: FirstRunModel, to step: FirstRun.Step) {
        while model.step.rawValue < step.rawValue { model.next() }
    }

    // MARK: When it opens

    @Test func aFolderThatIsAbsentOrEmptyIsANewUser() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(FirstRun.isNew(directory: root))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        #expect(FirstRun.isNew(directory: root))
        // Finder leaves this in a folder that was only looked at.
        try Data().write(to: root.appendingPathComponent(".DS_Store"))
        #expect(FirstRun.isNew(directory: root))
    }

    @Test(arguments: ["reprise.sqlite", "projects.json", "shortcuts.sqlite", "themes.sqlite", "hidden-windows.json",
                      "reprise.sqlite-wal", "något annat"])
    func anySavedFileIsAnExistingUser(name: String) throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Unreadable content counts as well: only the name is looked at.
        try Data([0xFF, 0x00]).write(to: root.appendingPathComponent(name))
        #expect(!FirstRun.isNew(directory: root))
    }

    @Test(arguments: ["Durable", "Browser", "Control", "Undanlagda kortkommandon 2026-01-02 03.04.05",
                      "Undanlagda kopplingar 2026-01-02 03.04.05"])
    func aFolderFromLinksOrFromARepairIsAnExistingUser(name: String) throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        #expect(!FirstRun.isNew(directory: root))
    }

    @Test func theListThatAStartCreatesIsAnExistingUserFromThenOn() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(FirstRun.isNew(directory: root))
        _ = try Desktop(directory: root)
        #expect(!FirstRun.isNew(directory: root))
    }

    @Test func whatCannotBeLookedIntoIsNeverANewUser() throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let file = root.appendingPathComponent("fil")
        try Data().write(to: file)
        #expect(!FirstRun.isNew(directory: file))

        let empty = root.appendingPathComponent("tom", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("länk")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: empty)
        #expect(FirstRun.isNew(directory: empty))
        #expect(!FirstRun.isNew(directory: link))

        let closed = root.appendingPathComponent("stängd", isDirectory: true)
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: closed.path) }
        #expect(!FirstRun.isNew(directory: closed))
        // A folder whose parent cannot be searched gives an error that is not "absent".
        #expect(!FirstRun.isNew(directory: closed.appendingPathComponent("Reprise", isDirectory: true)))
    }

    @Test func theGuideOpensByItselfOnlyAtAnOrdinaryFirstStart() {
        #expect(FirstRun.opens(new: true, askedAtStart: false, arguments: ["Reprise"]))
        #expect(!FirstRun.opens(new: false, askedAtStart: false, arguments: ["Reprise"]))
        // A question after a crash, or about a list that cannot be read, is never covered.
        #expect(!FirstRun.opens(new: true, askedAtStart: true, arguments: ["Reprise"]))
        // A start at login is quiet.
        #expect(!FirstRun.opens(new: true, askedAtStart: false, arguments: ["Reprise", "--quiet"]))
        for mode in ["--check-access", "--check-shortcuts", "--fixture", "--preview-dial", "--configuration-schema"] {
            #expect(!FirstRun.opens(new: true, askedAtStart: false, arguments: ["Reprise", mode]), "\(mode)")
        }
    }

    // MARK: Steps

    @Test func theStepsComeInOrderAndOnlyTheLastStaysAboveOtherWindows() {
        #expect(FirstRun.Step.allCases == [.welcome, .access, .workspaces, .shortcuts, .tryIt])
        #expect(FirstRun.Step.welcome.position == "Steg 1 av 5")
        #expect(FirstRun.Step.tryIt.position == "Steg 5 av 5")
        #expect(FirstRun.Step.welcome.previous == nil)
        #expect(FirstRun.Step.tryIt.next == nil)
        for step in FirstRun.Step.allCases {
            #expect(step.floats == (step == .tryIt))
            #expect(FirstRunWindow.level(for: step) == (step == .tryIt ? .floating : .normal))
        }
        // The question from macOS and System Settings must be able to lie in front of the step that asks.
        #expect(FirstRunWindow.level(for: .access) == .normal)
    }

    @Test func theLastStepStandsAtTheRightEdgeAndStaysOnTheScreen() {
        let visible = CGRect(x: 0, y: 70, width: 1280, height: 692)
        let centred = CGRect(x: 310, y: 94, width: 660, height: 644)
        #expect(FirstRun.aside(centred, in: visible) == CGPoint(x: 604, y: 94))
        // A second display to the left has negative coordinates.
        let left = CGRect(x: -1440, y: 0, width: 1440, height: 875)
        #expect(FirstRun.aside(CGRect(x: -1050, y: 100, width: 660, height: 644), in: left) == CGPoint(x: -676, y: 100))
        // On a display that is smaller than the window, the title bar and the left edge stay in view.
        let small = CGRect(x: 0, y: 0, width: 600, height: 500)
        #expect(FirstRun.aside(CGRect(x: 20, y: 300, width: 660, height: 644), in: small) == CGPoint(x: 0, y: -144))
        #expect(FirstRun.aside(CGRect(x: 20, y: -40, width: 660, height: 644), in: visible).y == 70)
    }

    @Test func readingTheWholeGuideChangesNothing() throws {
        try withGuide { model, rig, app, root in
            let revision = app.desktop.revision
            let automatic = app.desktop.linksAutomatically
            var closed = 0
            model.close = { closed += 1 }
            var shown: [FirstRun.Step] = []
            model.stepChanged = { shown.append($0) }

            for _ in FirstRun.Step.allCases.dropLast() { model.next() }
            #expect(model.step == .tryIt)
            #expect(shown == [.access, .workspaces, .shortcuts, .tryIt])
            #expect(closed == 0)
            model.next()
            #expect(closed == 1)

            #expect(rig.asks == 0 && rig.privacyOpened == 0)
            #expect(rig.saved.isEmpty)
            #expect(names(app) == Self.seeded)
            #expect(app.desktop.revision == revision)
            // Automatic linking keeps the value that it had.
            #expect(app.desktop.linksAutomatically == automatic)
            let saved = try Desktop(directory: root).book.projects.map(\.name)
            #expect(saved == Self.seeded)
            // Each step is said aloud when it comes.
            #expect(rig.said == ["Steg 2 av 5. Fönsterstyrning", "Steg 3 av 5. Namnge dina arbetsytor",
                                 "Steg 4 av 5. Välj tangenter för kortkommandon", "Steg 5 av 5. Prova"])
        }
    }

    @Test func goingBackChangesNothingEither() throws {
        try withGuide { model, rig, app, _ in
            go(model, to: .shortcuts)
            model.choose(.controlOption)
            model.back()
            model.back()
            #expect(model.step == .access)
            model.back()
            model.back()
            #expect(model.step == .welcome)
            #expect(rig.asks == 0 && rig.saved.isEmpty && names(app) == Self.seeded)
        }
    }

    // MARK: Access

    @Test func macOSIsAskedOnlyWhenTheButtonIsPressed() throws {
        try withGuide { model, rig, _, _ in
            go(model, to: .access)
            #expect(rig.asks == 0)
            #expect(model.accessButton == "Be macOS om åtkomst")
            #expect(model.accessState.text == "Fönsterstyrning är inte aktiv.")
            #expect(model.accessState.symbol == "circle.dashed")

            model.requestAccess()
            #expect(rig.asks == 1 && rig.privacyOpened == 0)
            #expect(model.accessButton == "Öppna Systeminställningar")
            #expect(model.accessState.symbol == "hourglass")

            // macOS shows its question once for each start. After that the button leads to the page itself.
            model.requestAccess()
            #expect(rig.privacyOpened == 1)
            model.requestAccess()
            #expect(rig.privacyOpened == 2)
        }
    }

    @Test func theStateFollowsWhatMacOSReports() throws {
        try withGuide { model, rig, _, _ in
            go(model, to: .access)
            var granted = 0
            model.accessGranted = { granted += 1 }
            model.requestAccess()
            model.refresh()
            #expect(!model.granted && granted == 0)

            rig.trusted = true
            model.refresh()
            model.refresh()
            #expect(model.granted && granted == 1)
            #expect(model.accessButton == nil)
            #expect(model.accessState.symbol == "checkmark.circle.fill")
            #expect(model.accessState.text == "Fönsterstyrning är aktiv.")
            #expect(rig.said.last == "Fönsterstyrning är aktiv.")

            // Taken back in System Settings while the guide is open.
            rig.trusted = false
            model.refresh()
            #expect(!model.granted && model.accessButton == "Öppna Systeminställningar")
        }
    }

    @Test func nothingIsAskedWhenAccessIsAlreadyGiven() throws {
        let rig = Rig()
        rig.trusted = true
        try withGuide(rig) { model, rig, _, _ in
            go(model, to: .access)
            #expect(model.granted && model.accessButton == nil)
            model.requestAccess()
            #expect(rig.asks == 0 && rig.privacyOpened == 0)
        }
    }

    @Test func anOpenGuideNoticesTheGrantByItself() async throws {
        let root = folder()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let app = try AppDelegate(testing: Desktop(directory: root))
        let rig = Rig()
        let model = FirstRunModel(owner: app, seams: rig.seams)
        model.start()
        defer { model.stop() }
        rig.trusted = true
        for _ in 0..<200 where !model.granted { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.granted)
        model.stop()
        rig.trusted = false
        try await Task.sleep(for: .milliseconds(60))
        // A closed guide reads nothing more.
        #expect(model.granted)
        withExtendedLifetime(app) {}
    }

    // MARK: Names

    @Test func theGuideOffersTheFirstThreeWorkspacesWithTheirSavedNames() throws {
        try withGuide { model, _, app, _ in
            #expect(model.workspaces.map(\.name) == ["Atlas", "Studio", "Analys"])
            #expect(model.workspaces.map(\.id) == Array(app.desktop.book.projects.prefix(3).map(\.id)))
            #expect(model.total == 6)
            #expect(model.pendingNames.isEmpty)
        }
    }

    @Test func aNewNameIsSavedThroughTheSettingsCodeAndNothingElseChanges() throws {
        try withGuide { model, rig, app, root in
            let before = app.desktop.book.projects
            go(model, to: .workspaces)
            model.setName("  Budget 2027 ", of: model.workspaces[0])
            model.setName("Kursen", of: model.workspaces[2])
            // Typing saves nothing.
            #expect(names(app) == Self.seeded)
            #expect(model.pendingNames.map(\.name) == ["Budget 2027", "Kursen"])

            #expect(model.saveNames())
            let expected = ["Budget 2027", "Studio", "Kursen", "Skriva", "Kod", "Arkiv"]
            #expect(names(app) == expected)
            #expect(model.namesFeedback == .done("Namnen har sparats."))
            #expect(rig.said.last == "Namnen har sparats.")
            #expect(model.workspaces.map(\.name) == ["Budget 2027", "Studio", "Kursen"])
            #expect(model.pendingNames.isEmpty)

            // The same workspaces, in the same order and with everything else as it was.
            let after = try Desktop(directory: root).book.projects
            #expect(after.map(\.name) == expected)
            #expect(after.map(\.id) == before.map(\.id))
            #expect(after.map(\.options) == before.map(\.options))
            #expect(rig.saved.isEmpty && rig.asks == 0)
        }
    }

    @Test func nextSavesTheNamesAndStaysWhenOneIsRefused() throws {
        try withGuide { model, _, app, _ in
            go(model, to: .workspaces)
            model.setName("Studio", of: model.workspaces[0])
            model.next()
            #expect(model.step == .workspaces)
            #expect(model.namesFeedback == .failure(
                "Det finns redan en arbetsyta som heter \"Studio\". Välj ett annat namn."))
            #expect(names(app) == Self.seeded)

            model.setName("Budget", of: model.workspaces[0])
            // A new choice takes the old answer away.
            #expect(model.namesFeedback == nil)
            model.next()
            #expect(model.step == .shortcuts)
            #expect(names(app).first == "Budget")
        }
    }

    @Test func aRefusedNameLeavesTheEarlierOnesSavedAndSaysWhichOneFailed() throws {
        try withGuide { model, _, app, _ in
            go(model, to: .workspaces)
            let long = String(repeating: "a", count: ProjectBook.maximumNameLength + 1)
            model.setName("Budget", of: model.workspaces[0])
            model.setName(long, of: model.workspaces[1])
            model.setName("Kursen", of: model.workspaces[2])
            #expect(!model.saveNames())
            #expect(names(app) == ["Budget", "Studio", "Analys", "Skriva", "Kod", "Arkiv"])
            #expect(model.namesFeedback == .failure(
                "\"\(long)\" är inget giltigt namn. Ange ett namn med högst 40 tecken."))
            // What was refused and what was not yet tried stay in their fields.
            #expect(model.name(of: model.workspaces[1]) == long)
            #expect(model.pendingNames.map(\.name) == [long, "Kursen"])
        }
    }

    @Test func anEmptiedFieldAndAnUnchangedNameSaveNothing() throws {
        try withGuide { model, _, app, _ in
            let revision = app.desktop.revision
            go(model, to: .workspaces)
            model.setName("   ", of: model.workspaces[0])
            model.setName("Studio", of: model.workspaces[1])
            #expect(model.pendingNames.isEmpty)
            #expect(model.saveNames())
            #expect(model.namesFeedback == nil)
            #expect(app.desktop.revision == revision)
            // The field shows the saved name again.
            #expect(model.name(of: model.workspaces[0]) == "Atlas")
        }
    }

    @Test func aNameChangedInTheSettingsShowsInTheGuide() throws {
        try withGuide { model, _, app, _ in
            let desktop = try #require(app.desktop)
            let first = desktop.book.projects[0].id
            _ = try SettingsProjects.apply(.rename(first, "Från inställningarna"), to: desktop,
                                           revision: desktop.revision, visit: desktop.visit)
            model.refresh()
            #expect(model.workspaces[0].name == "Från inställningarna")
            #expect(model.name(of: model.workspaces[0]) == "Från inställningarna")
        }
    }

    @Test func everyRefusalOfANameIsSaidInWordsForTheUser() {
        #expect(FirstRunModel.nameProblem(ProjectBook.Failure.duplicateName, name: "Alfa")
            == "Det finns redan en arbetsyta som heter \"Alfa\". Välj ett annat namn.")
        #expect(FirstRunModel.nameProblem(Desktop.Problem.inUse, name: "Alfa") == Desktop.Problem.inUse.rawValue)
        // A list that changed meanwhile is a reason to try again, not to read about a workspace.
        let fallback = "Namnet \"Alfa\" kunde inte sparas. Försök igen, eller byt namn under Inställningar, "
            + "fliken Arbetsytor."
        #expect(FirstRunModel.nameProblem(Desktop.Problem.changed, name: "Alfa") == fallback)
        #expect(FirstRunModel.nameProblem(CocoaError(.fileWriteNoPermission), name: "Alfa") == fallback)
    }

    // MARK: Shortcuts

    @Test func theGuideStartsFromTheModifiersInUseAndProposesNothing() throws {
        try withGuide { model, rig, _, _ in
            go(model, to: .shortcuts)
            #expect(model.modifiers == .hyper)
            #expect(model.proposedShortcuts == nil)
            #expect(model.shortcutSummary == "Nu använder 15 av 16 kortkommandon Hyper.")
            model.applyModifiers()
            #expect(rig.saved.isEmpty && model.shortcutFeedback == nil)
        }
    }

    @Test func shortcutsChangeOnlyWhenTheButtonIsPressed() throws {
        try withGuide { model, rig, _, _ in
            go(model, to: .shortcuts)
            model.choose(.controlOption)
            #expect(model.proposedShortcuts != nil)
            #expect(rig.saved.isEmpty)
            model.next()
            #expect(model.step == .tryIt)
            // Leaving the step saves nothing, and the last step still names the saved keys.
            #expect(rig.saved.isEmpty)
            #expect(model.shortcut(7) == "Hyper + W")

            model.back()
            model.applyModifiers()
            let expected = ShortcutSettings.defaults.settingModifiers(.controlOption).settings
            #expect(rig.saved == [expected])
            #expect(model.shortcuts.settings == expected)
            #expect(model.proposedShortcuts == nil)
            #expect(model.shortcutSummary == "Nu använder 15 av 16 kortkommandon Control + Option.")
            let text = "15 av 16 kortkommandon använder Control + Option. \"Öppna eller stäng Krans (alternativ)\" "
                + "har Control + Command + K, eftersom två kortkommandon inte kan vara lika."
            #expect(model.shortcutFeedback == .done(text))
            #expect(rig.said.last == text)
            #expect(model.shortcut(7) == "Control + Option + W")
            // A second press has nothing left to do.
            model.applyModifiers()
            #expect(rig.saved.count == 1)
        }
    }

    @Test func aRefusedSaveLeavesTheShortcutsAndSaysWhy() throws {
        try withGuide { model, rig, _, _ in
            go(model, to: .shortcuts)
            model.choose(.controlCommand)
            let problem = ShortcutSettings.Problem.unavailable(names: ["Control + Command + W"], restored: true)
            rig.saveError = problem
            model.applyModifiers()
            #expect(rig.saved.isEmpty)
            #expect(model.shortcuts.settings == .defaults)
            #expect(model.shortcutFeedback == .failure(problem.localizedDescription))
            #expect(model.shortcut(7) == "Hyper + W")

            // An error from the system has no words for the user.
            rig.saveError = CocoaError(.fileWriteNoPermission)
            model.applyModifiers()
            #expect(model.shortcutFeedback == .failure(
                "Kortkommandona kunde inte sparas. Försök igen under Inställningar, fliken Kortkommandon."))
        }
    }

    @Test func shortcutsThatMacOSDidNotTakeAreToldAfterTheSave() throws {
        try withGuide { model, rig, _, _ in
            go(model, to: .shortcuts)
            model.choose(.controlOption)
            rig.current.failures = [7]
            model.applyModifiers()
            guard case .warning(let text) = model.shortcutFeedback else {
                Issue.record("expected a warning")
                return
            }
            #expect(text.hasSuffix("Alla kunde inte aktiveras. Se Inställningar, fliken Kortkommandon."))
            #expect(model.shortcut(7) == nil)
        }
    }

    @Test func anUnreadableShortcutFileIsNeverSavedOver() throws {
        let rig = Rig()
        rig.current.unreadable = true
        try withGuide(rig) { model, rig, _, _ in
            go(model, to: .shortcuts)
            model.choose(.controlOption)
            model.applyModifiers()
            #expect(rig.saved.isEmpty && model.shortcutFeedback == nil)
        }
    }

    @Test func theGuideSaysThatAClashWithAnotherAppCannotBeSeen() {
        #expect(FirstRunModel.clashNote.contains("macOS säger inte till om en annan app redan använder samma tangenter"))
        #expect(FirstRunModel.clashNote.contains("Prova"))
        #expect(FirstRunStepView.example(.controlOption) == "Control + Option, till exempel Control + Option + W")
    }

    // MARK: Trying

    @Test func theLastStepNamesTheShortcutsAsTheyAreSaved() throws {
        try withGuide { model, rig, app, _ in
            go(model, to: .tryIt)
            #expect(model.tryLink.contains("tryck Hyper + W."))
            #expect(model.tryLink.contains("Fönstret hör sedan till den aktiva arbetsytan."))
            #expect(!model.tryLink.contains("automatiskt"))
            #expect(model.trySwitch.contains("Fönster som bara är kopplade till andra arbetsytor läggs undan."))
            // The app turns automatic linking on at an ordinary start. A window may then be linked before the key
            // is pressed, and a switch puts away also what is linked nowhere.
            app.desktop.linksAutomatically = true
            model.refresh()
            #expect(model.tryLink.contains("Koppla fönster automatiskt är på"))
            #expect(model.trySwitch.contains("också de som inte är kopplade någonstans, utom i Finder."))
            #expect(model.trySwitch.contains("Öppna Krans med Hyper + K eller Control + Command + K."))
            #expect(model.trySwitch.contains("Hyper + B tar dig tillbaka."))
            #expect(model.tryZone.hasPrefix("Håll Skift medan du drar ett fönster."))
            #expect(model.tryZone.contains("Utan mus: Hyper + G visar zonerna"))

            rig.current.settings = ShortcutSettings.defaults.settingModifiers(.controlOption).settings
            model.refresh()
            #expect(model.tryLink.contains("tryck Control + Option + W."))
            #expect(model.trySwitch.contains("Control + Option + B tar dig tillbaka."))
            #expect(model.tryZone.contains("Control + Option + G visar zonerna"))
        }
    }

    @Test func aShortcutThatIsNotActiveIsReplacedByTheMenu() throws {
        let rig = Rig()
        rig.current.failures = [7, 9, 14, 15]
        try withGuide(rig) { model, _, _, _ in
            go(model, to: .tryIt)
            #expect(model.tryLink.contains("välj Koppla eller lossa fönster i Reprise-menyn i menyraden."))
            #expect(!model.tryLink.contains("Hyper + W"))
            // The dial has a second shortcut.
            #expect(model.trySwitch.contains("Öppna Krans med Hyper + K. "))
            #expect(!model.trySwitch.contains("tar dig tillbaka"))
            #expect(!model.tryZone.contains("Utan mus"))
        }
        rig.current.failures = [2, 9]
        try withGuide(rig) { model, _, _, _ in
            go(model, to: .tryIt)
            #expect(model.trySwitch.contains("Öppna Krans med Visa Krans i Reprise-menyn i menyraden."))
        }
    }

    @Test func theDragTextFollowsTheWorkspacesOwnSetting() throws {
        try withGuide { model, _, app, _ in
            try app.desktop.configure(app.desktop.active.id) { $0.dragModifier = .option }
            go(model, to: .tryIt)
            #expect(model.tryZone.hasPrefix("Håll Alternativ medan du drar ett fönster."))
            try app.desktop.configure(app.desktop.active.id) { $0.dragModifier = .disabled }
            model.refresh()
            #expect(model.tryZone.hasPrefix("Zoner vid dragning är av för Atlas."))
        }
    }

    @Test func progressTellsWhatIsLinkedZonedAndSwitched() throws {
        try withGuide { _, _, app, _ in
            let projects = app.desktop.book.projects
            let first = projects[0], second = projects[1]
            func items(_ windows: [DialWindow]) -> [DialItem] {
                [DialItem(project: first, windows: windows, snapshot: true), DialItem(project: second, snapshot: true)]
            }

            var seen = FirstRun.Progress(items: items([]), active: first.id, opened: first.id)
            #expect(seen.workspace == "Atlas" && seen.linked == 0 && seen.zoned == 0 && !seen.switched)
            #expect(seen.linkState.done == false && seen.linkState.text == "Inga kopplingar i Atlas ännu")
            #expect(seen.switchState.done == false && seen.switchState.text == "Aktiv arbetsyta: Atlas")
            #expect(seen.zoneState.done == false && seen.zoneState.text == "Inget fönster i en zon i Atlas ännu")

            seen = FirstRun.Progress(items: items([DialWindow(app: "Alfa"), DialWindow(app: "Beta", zone: 2)]),
                                     active: first.id, opened: first.id, earlier: seen)
            #expect(seen.linkState.done && seen.linkState.text == "2 kopplingar i Atlas")
            #expect(seen.zoneState.done && seen.zoneState.text == "1 fönster i en zon i Atlas")
            #expect(!seen.switched)

            seen = FirstRun.Progress(items: items([]), active: second.id, opened: first.id, earlier: seen)
            #expect(seen.switched && seen.workspace == "Studio")
            #expect(seen.switchState.text == "Du har bytt arbetsyta. Aktiv nu: Studio")
            // Having switched stays true after the way back.
            seen = FirstRun.Progress(items: items([]), active: first.id, opened: first.id, earlier: seen)
            #expect(seen.switched && seen.workspace == "Atlas")

            #expect(FirstRun.symbol(done: true) == "checkmark.circle.fill")
            #expect(FirstRun.symbol(done: false) == "circle.dashed")
        }
    }

    @Test func theLastStepReadsTheLinksThatRepriseHolds() throws {
        try withGuide { model, _, app, _ in
            go(model, to: .tryIt)
            #expect(model.progress.workspace == "Atlas")
            #expect(model.progress.linkState.text == "Inga kopplingar i Atlas ännu")
            // No window is linked in a test, so the switch reads and moves nothing on the screen.
            _ = try app.desktop.select(app.desktop.book.projects[1].id)
            model.refresh()
            #expect(model.progress.switched)
            #expect(model.progress.switchState.text == "Du har bytt arbetsyta. Aktiv nu: Studio")
        }
    }

    // MARK: Menu

    @Test func theMenuOffersTheGuideOnlyInTheRunThatBeganWithIt() throws {
        try withGuide { _, _, app, _ in
            let menu = NSMenu()
            app.fillMenu(menu)
            #expect(!menu.items.contains { $0.title.hasPrefix(FirstRunWindow.title) })

            // Marks the start as the first one without opening any window.
            FirstRunWindow.shared.offer(to: app)
            menu.removeAllItems()
            app.fillMenu(menu)
            let titles = menu.items.map(\.title)
            let row = try #require(titles.firstIndex(of: "Kom igång med Reprise…"))
            #expect(titles[row - 1] == "Kortkommandon och hjälp…")

            // Another app object, as in every other test, is not offered it.
            try withGuide { _, _, other, _ in
                let menu = NSMenu()
                other.fillMenu(menu)
                #expect(!menu.items.contains { $0.title.hasPrefix(FirstRunWindow.title) })
            }
        }
    }

    // MARK: Wording

    @Test func theGuideSaysArbetsytaAndUsesNoDashes() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/RepriseApp")
        let literal = try NSRegularExpression(pattern: #""[^"]*projekt[^"]*""#, options: .caseInsensitive)
        for name in ["FirstRun", "FirstRunModel", "FirstRunView", "FirstRunWindow"] {
            let text = try String(contentsOf: sources.appendingPathComponent(name + ".swift"), encoding: .utf8)
            #expect(!text.contains("\u{2013}") && !text.contains("\u{2014}"), "\(name)")
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let code = String(line).trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                let found = literal.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil
                #expect(!found, "\(name).swift:\(number + 1) \(code)")
            }
        }
        #expect(FirstRunWindow.title == "Kom igång med Reprise")
        #expect(FirstRun.Step.workspaces.title == "Namnge dina arbetsytor")
    }

    @Test func theGuideNamesTheSettingsTabThatHoldsItsButton() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/RepriseApp")
        // The button is in the pane of the general settings, and that pane is the tab named Allmänt.
        let general = try String(contentsOf: sources.appendingPathComponent("SettingsPanelGeneral.swift"), encoding: .utf8)
        #expect(general.contains(#"Button("Visa guiden…", action: openGuide)"#))
        let panel = try String(contentsOf: sources.appendingPathComponent("SettingsPanel.swift"), encoding: .utf8)
        #expect(panel.contains(#"Label("Allmänt", systemImage: "gearshape") }.tag(SettingsTab.general)"#))
        #expect(FirstRunStepView.reopen.contains("Visa guiden under Inställningar, fliken Allmänt."))
        #expect(!FirstRunStepView.reopen.contains("Kortkommandon"))
    }

    // MARK: Layout

    /// The whole window, drawn without ever being shown.
    private func draw(_ model: FirstRunModel, dark: Bool = false) throws -> NSBitmapImageRep {
        try draw(FirstRunWindow.make(model), dark: dark)
    }

    private func draw(_ window: NSWindow, dark: Bool = false) throws -> NSBitmapImageRep {
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // The frame around the content draws the title bar and the background, which a dark window needs.
        let content = try #require(window.contentView)
        let view = content.superview ?? content
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        #expect(!window.isVisible)
        return bitmap
    }

    /// Kept only when a folder is named, so that an ordinary test run writes nothing.
    private func keep(_ bitmap: NSBitmapImageRep, as name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["REPRISE_FIRST_RUN_RENDERS"], !folder.isEmpty else { return }
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(name + ".png"))
    }

    /// How tall the step wants to be at the width of the window.
    private func height(_ model: FirstRunModel) -> CGFloat {
        NSHostingView(rootView: FirstRunStepView(model: model).frame(width: FirstRunView.size.width)).fittingSize.height
    }

    @Test func theWindowFitsASmallDisplay() throws {
        try withGuide { model, _, _, _ in
            let window = FirstRunWindow.make(model)
            #expect(window.contentView?.frame.size == FirstRunView.size)
            #expect(window.title == "Kom igång med Reprise")
            #expect(window.styleMask.contains(.closable))
            // 1280 by 800, less a tall menu bar and a Dock of ordinary size.
            #expect(window.frame.width <= 1280)
            #expect(window.frame.height <= 800 - 38 - 80)
            #expect(!window.isVisible)
        }
    }

    @Test func everyStepFitsWithoutScrollingAlsoAtItsLongest() throws {
        let rig = Rig()
        try withGuide(rig) { model, rig, app, _ in
            // The longest names there can be, in the texts that repeat them.
            let long = (0..<3).map { String(repeating: "W", count: ProjectBook.maximumNameLength - 1) + "\($0)" }
            for (index, name) in long.enumerated() {
                let desktop = try #require(app.desktop)
                _ = try SettingsProjects.apply(.rename(desktop.book.projects[index].id, name), to: desktop,
                                               revision: desktop.revision, visit: desktop.visit)
            }
            model.refresh()
            #expect(height(model) <= FirstRunView.stepHeight, "welcome \(height(model)) of \(FirstRunView.stepHeight)")

            go(model, to: .access)
            #expect(height(model) <= FirstRunView.stepHeight, "access \(height(model)) of \(FirstRunView.stepHeight)")
            model.requestAccess()
            #expect(height(model) <= FirstRunView.stepHeight, "access, asked \(height(model)) of \(FirstRunView.stepHeight)")

            go(model, to: .workspaces)
            model.setName(String(repeating: "a", count: ProjectBook.maximumNameLength + 1), of: model.workspaces[0])
            #expect(!model.saveNames())
            #expect(height(model) <= FirstRunView.stepHeight, "workspaces, refused \(height(model)) of \(FirstRunView.stepHeight)")
            model.setName(long[0], of: model.workspaces[0])

            go(model, to: .shortcuts)
            model.choose(.controlShiftCommand)
            rig.current.failures = [7]
            model.applyModifiers()
            #expect(height(model) <= FirstRunView.stepHeight, "shortcuts, warned \(height(model)) of \(FirstRunView.stepHeight)")

            // Without window control the last step also says so, and automatic linking adds two sentences.
            app.desktop.linksAutomatically = true
            go(model, to: .tryIt)
            #expect(!model.granted && model.linksAutomatically)
            #expect(height(model) <= FirstRunView.stepHeight, "try \(height(model)) of \(FirstRunView.stepHeight)")
        }
    }

    @Test func theShortcutTabStillFitsTheSmallestSettingsPanel() throws {
        try withGuide { _, _, app, root in
            // The panel is at least 740 by 560. The tab has what is left inside the margins, below the row of
            // tabs and above the line with the Close button.
            let width: CGFloat = 740 - 32, room: CGFloat = 440
            let quiet = SavedFileRepair(confirm: { _, _, _ in false }, tell: { _, _ in }, show: { _ in })
            let tab = SettingsShortcutTab(owner: app, store: ShortcutStore(directory: root), repair: quiet,
                                          unreadable: false)
            let host = NSHostingController(rootView: tab)
            // The list of shortcuts scrolls, so this is the least the tab needs.
            let least = host.sizeThatFits(in: NSSize(width: width, height: 1)).height
            #expect(least <= room, "\(least)")

            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: room),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            host.sizingOptions = []
            window.contentViewController = host
            window.setContentSize(NSSize(width: width, height: room))
            try keep(try draw(window), as: "settings-shortcut-tab")
        }
    }

    @Test func everyStepIsDrawnInLightAndDark() throws {
        try withGuide { model, rig, app, _ in
            @MainActor func check(_ name: String) throws {
                for dark in [false, true] {
                    let bitmap = try draw(model, dark: dark)
                    #expect(bitmap.pixelsWide >= Int(FirstRunView.size.width))
                    try keep(bitmap, as: name + (dark ? "-dark" : ""))
                    // Text was drawn: the picture holds both light and dark points.
                    var low = CGFloat(1), high = CGFloat(0)
                    for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
                            guard let value = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.brightnessComponent
                            else { continue }
                            low = min(low, value)
                            high = max(high, value)
                        }
                    }
                    #expect(high - low > 0.5, "\(name) dark \(dark)")
                }
            }
            try check("1-welcome")
            go(model, to: .access)
            try check("2-access")
            model.requestAccess()
            try check("2-access-asked")
            rig.trusted = true
            model.refresh()
            try check("2-access-granted")
            go(model, to: .workspaces)
            model.setName("Budget 2027", of: model.workspaces[0])
            model.setName("Studio", of: model.workspaces[2])
            _ = model.saveNames()
            try check("3-workspaces-refused")
            model.setName("Kursen", of: model.workspaces[2])
            go(model, to: .shortcuts)
            try check("4-shortcuts")
            model.choose(.controlOption)
            model.applyModifiers()
            try check("4-shortcuts-applied")
            app.desktop.linksAutomatically = true
            rig.trusted = false
            go(model, to: .tryIt)
            try check("5-try")
        }
    }
}
#endif

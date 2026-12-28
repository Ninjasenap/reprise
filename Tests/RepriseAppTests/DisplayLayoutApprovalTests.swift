import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct DisplayLayoutApprovalTests {
    @Test(arguments: [false, true], [false, true])
    func alertDisclosesDisplayScopeWithoutImplicitSave(replacing: Bool, hasOverride: Bool) throws {
        _ = NSApplication.shared
        let book = try ProjectBook(names: ["Verkstad", "Granne"])
        let template = try ZoneTemplate(name: "Planering", widths: [26, 37, 37], rows: 2)
        let old = try ZoneTemplate(name: "Planering", widths: [40, 60], rows: 1)
        let override = try ZoneTemplate(name: "Tidigare", widths: [65, 35], rows: 1)
        let alert = AppDelegate.layoutAlert(template, project: book.projects[0],
                                            replaced: replacing ? old : nil, override: hasOverride ? override : nil,
                                            area: CGSize(width: 5120, height: 1415),
                                            displayName: "Testskärm 2")

        #expect(!alert.window.isVisible)
        #expect(alert.window.defaultButtonCell == nil)
        try #require(alert.buttons.count == 2)
        #expect(alert.buttons[0].keyEquivalent.isEmpty)
        #expect(alert.buttons[0].title.contains("skärmen"))
        #expect(alert.buttons[0].hasDestructiveAction == replacing)
        #expect(alert.buttons[1].keyEquivalent == "\u{1b}")
        #expect(alert.buttons[1].title == "Avbryt")
        #expect(alert.accessoryView is LayoutDiagram)

        let disclosure = alert.messageText + "\n" + alert.informativeText
        #expect(disclosure.contains("Testskärm 2"))
        #expect(disclosure.contains("Verkstad"))
        #expect(!disclosure.contains("Granne"))
        #expect(disclosure.contains("26/37/37"))
        #expect(disclosure.contains(hasOverride ? "65/35" : "30/40/30"))
        #expect(disclosure.contains("2 rader"))
        #expect(disclosure.contains("Planering"))
        #expect(disclosure.contains("40/60") == replacing)
        #expect(disclosure.contains("gemensamma lista"))
        #expect(disclosure.contains("samma namn") == replacing)
        #expect(disclosure.contains("inte sparad separat") == hasOverride)
        #expect(disclosure.contains("Arbetsytans standard och andra skärmars layouter ändras inte"))
        #expect(disclosure.contains("Inga fönster flyttas"))
    }

    @Test func typedCommandSavesOnlyToMatchingDisplayAndUndoes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DisplayLayoutApprovalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }

        let desktop = try Desktop(directory: root)
        let projectID = desktop.active.id
        let screen = UUID()
        let otherScreen = UUID()
        let standard = try ZoneTemplate(name: "Standard", widths: [30, 70], rows: 1)
        let chosenBefore = try ZoneTemplate(name: "Tidigare", widths: [65, 35], rows: 1)
        let otherDisplay = try ZoneTemplate(name: "Sidoskärm", widths: [55, 45], rows: 1)
        let savedBefore = try ZoneTemplate(name: "Planering", widths: [40, 60], rows: 1)
        let unrelated = try ZoneTemplate(name: "Kod", widths: [28, 72], rows: 2)
        let planned = try ZoneTemplate(name: "Planering", widths: [26, 37, 37], rows: 2)

        try desktop.configure(projectID) { options in
            options.custom = standard
            options.byDisplay = [screen.uuidString: chosenBefore, otherScreen.uuidString: otherDisplay]
            options.saved = [unrelated, savedBefore]
        }
        let original = desktop.book
        let originalRevision = desktop.revision
        var expected = original
        var options = desktop.active.options
        options.byDisplay[screen.uuidString] = planned
        options.saved = [planned, unrelated]
        try expected.setOptions(options, for: projectID)

        // Compare the entire catalogue, including other projects, defaults and displays.
        func verifyStore(_ book: ProjectBook, revision: Int64) throws {
            for current in [desktop, try Desktop(directory: root)] {
                #expect(current.book == book)
                #expect(current.revision == revision)
            }
        }

        let command = "Spara layout här 26/37/37 i två rader som Planering"
        let request = try #require(LayoutCommand.request(command))
        #expect(request.currentDisplay)
        #expect(request.template == planned)

        let preview = try #require(LayoutPreview(project: projectID, revision: originalRevision,
                                                 template: request.template, width: 5120, height: 1415,
                                                 currentDisplay: request.currentDisplay))
        let proposal = try preview.proposalData()

        // A display-targeted proposal must never fall back to the workspace default.
        #expect(throws: Desktop.Problem.invalidProposal) {
            try desktop.previewConfiguration(proposal, only: projectID)
        }
        try verifyStore(original, revision: originalRevision)

        let plan = try desktop.previewConfiguration(proposal, only: projectID, currentDisplay: screen)
        #expect(plan.boundDisplay == screen)
        #expect(plan.before == original)
        #expect(plan.after == expected)
        try verifyStore(original, revision: originalRevision)

        #expect(throws: Desktop.Problem.displayChanged) {
            try desktop.applyConfiguration(plan)
        }
        try verifyStore(original, revision: originalRevision)
        #expect(throws: Desktop.Problem.displayChanged) {
            try desktop.applyConfiguration(plan, verifiedDisplay: otherScreen)
        }
        try verifyStore(original, revision: originalRevision)
        #expect(!desktop.canUndoConfiguration)

        try desktop.applyConfiguration(plan, verifiedDisplay: screen)
        let savedRevision = originalRevision + 1
        try verifyStore(expected, revision: savedRevision)
        #expect(desktop.active.template(for: screen.uuidString) == planned)
        #expect(desktop.active.template(for: otherScreen.uuidString) == otherDisplay)
        #expect(desktop.active.template(for: nil) == standard)
        #expect(desktop.canUndoConfiguration)
        #expect(try desktop.previewUndo() == original)
        try desktop.undoConfiguration(expected: savedRevision)
        try verifyStore(original, revision: savedRevision + 1)
        #expect(!desktop.canUndoConfiguration)
    }
}

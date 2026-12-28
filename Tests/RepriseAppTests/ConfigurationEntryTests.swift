import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@Suite struct ConfigurationEntryTests {
    private func proposal(_ text: String) -> ConfigurationEntry {
        .proposal(Data(text.utf8))
    }

    @Test(arguments: [
        "Spara layout 26/37/37",
        "Skapa layout 26/37/37 i två rader som Planering",
        "Spara layout här 26/37/37",
    ])
    func savesUseExistingParser(_ text: String) throws {
        let request = try #require(LayoutCommand.request(text))
        #expect(ConfigurationEntry.classify(text, activeOnly: true) == .layout(request))
    }

    @Test(arguments: ["26/37/37", "  26/37/37  ", "26, 37, 37 i två rader som Planering",
                      "26 % / 37 % / 37 %", "26%, 37%, 37% i två rader"])
    func bareRatiosMatchSaveCommand(_ text: String) throws {
        let request = try #require(LayoutCommand.request("Spara layout " + text))
        #expect(!request.currentDisplay)
        #expect(ConfigurationEntry.classify(text, activeOnly: true) == .layout(request))
    }

    @Test(arguments: ["Spara layout 26/37/37 som ", "26/37/37 som "])
    func commandInsideNameIsData(_ prefix: String) throws {
        let name = "Spara layout här"
        let entry = ConfigurationEntry.classify(prefix + name, activeOnly: true)
        guard case .layout(let request) = entry else {
            Issue.record("Expected a layout")
            return
        }
        #expect(request.template.name == name)
        #expect(!request.currentDisplay)
    }

    @Test(arguments: [
        "Spara layout",
        "Spara layout abc",
        "Spara layout 26/37/37 och mer",
        "26/", "26/37/38", "26,37/37",
        "26/37/37 här",
        "26/37/37\nSpara layout 26/37/37",
    ])
    func malformedClaimsAreRejected(_ text: String) {
        #expect(ConfigurationEntry.classify(text, activeOnly: true) == .invalidLayout)
    }

    @Test(arguments: [
        "Spara\u{200B}layout 26/37/37",
        "Spara\u{00A0}layout 26/37/37",
        "Spara layout 26/37/37\u{200B}",
        "26/37/37\u{200B}",
        "26/37/37\n",
    ])
    func invisibleCharactersInClaimsAreRejected(_ text: String) {
        #expect(ConfigurationEntry.classify(text, activeOnly: true) == .invalidLayout)
    }

    @Test(arguments: ["\u{00A0}26/37/37", "\u{200B}26/37/37", "\t26/37/37", "\n26/37/37"])
    func onlyOrdinarySpacesMayPrecedeBareRatio(_ text: String) {
        #expect(ConfigurationEntry.classify(text, activeOnly: true) == proposal(text))
    }

    @Test(arguments: [
        "Spara layout 26/37/37",
        "Spara layout här 26/37/37",
        "Spara layout abc",
        "26/37/37",
        "26/",
    ])
    func catalogueReviewHasNoShortcuts(_ text: String) {
        #expect(ConfigurationEntry.classify(text, activeOnly: false) == proposal(text))
    }

    @Test(arguments: [
        "",
        " \n{ \"version\": 1, \"name\": \"Spara layout 26/37/37\" }\n",
        "{ broken",
        "```json\n{}\n```",
        "\"26/37/37\"",
        "Ny layout 26/37/37", "２６/37/37",
        #"{"command":"50/50","command":"26/37/37"}"#,
    ], [true, false])
    func unclaimedTextIsUnchanged(_ text: String, activeOnly: Bool) {
        #expect(ConfigurationEntry.classify(text, activeOnly: activeOnly) == proposal(text))
    }

    @Test(arguments: [true, false])
    func sizeLimitCountsBytes(activeOnly: Bool) {
        let max = ConfigurationSchema.maxBytes
        let full = String(repeating: "x", count: max)
        let multibyte = String(repeating: "å", count: max / 2 + 1)
        let command = "Spara layout 26/37/37 som " + full

        #expect(ConfigurationEntry.classify(full, activeOnly: activeOnly) == proposal(full))
        for text in [full + "x", multibyte, command] {
            #expect(ConfigurationEntry.classify(text, activeOnly: activeOnly) == .invalidProposal)
        }
    }

    @Test func longClaimWithinProposalLimitIsInvalidLayout() {
        let text = String(repeating: " ", count: 512) + "26/37/37"
        #expect(ConfigurationEntry.classify(text, activeOnly: true) == .invalidLayout)
    }
}

@MainActor
@Suite struct ActiveLayoutEntryTests {
    @Test(arguments: ["26/37/37", "Spara layout här 26/37/37 i två rader som Planering"])
    func layoutCannotChangeTheCatalogueBeforeApproval(_ text: String) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let before = desktop.book
        let screen = UUID()
        let revision = desktop.revision
        let project = desktop.active.id

        // Plain text is only a local editor shortcut, never part of the JSON contract.
        #expect(throws: Desktop.Problem.invalidProposal) {
            _ = try desktop.previewConfiguration(Data(text.utf8), only: project, currentDisplay: screen)
        }
        let scroll = try #require(AppDelegate.documentPreview(text, title: "Test", editable: true))
        let editor = try #require(scroll.documentView as? NSTextView)
        #expect(editor.isEditable)
        guard case let .layout(request) = ConfigurationEntry.classify(editor.string, activeOnly: true) else {
            Issue.record("Expected an editable layout request")
            return
        }
        let preview = try #require(LayoutPreview(project: project, revision: revision,
            template: request.template, width: 5120, height: 1415, currentDisplay: request.currentDisplay))
        let proposal = try desktop.previewConfiguration(preview.proposalData(), only: project, currentDisplay: screen)
        #expect(try Desktop(directory: root).book == before)
        #expect(desktop.revision == revision)
        #expect(!desktop.canUndoConfiguration)
        let scoped = text.contains("här")
        #expect(proposal.boundDisplay == (scoped ? screen : nil))
        #expect(request.template.widths == [26, 37, 37])
        #expect(request.template.rows == (scoped ? 2 : 1))

        try desktop.applyConfiguration(proposal, verifiedDisplay: proposal.boundDisplay)
        let saved = try Desktop(directory: root)
        #expect(saved.active.template(for: screen.uuidString) == request.template)
        #expect(saved.active.options.saved.contains(request.template))
        #expect(saved.book.projects.filter { $0.id != project } == before.projects.filter { $0.id != project })
        #expect(saved.revision == revision + 1)
        try desktop.undoConfiguration(expected: desktop.revision)
        #expect(try Desktop(directory: root).book == before)
    }
}

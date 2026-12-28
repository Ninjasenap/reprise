import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite struct SavedTemplateEntryTests {
    private let command = "Spara mall 26/37/37 i två rader som Skrivrum"
    private let screen = ConfigurationDisplay(
        id: UUID(), name: "Test", frame: CGRect(x: 0, y: 0, width: 5120, height: 1440),
        area: CGRect(x: 0, y: 0, width: 5120, height: 1415), generation: 1)

    private func withDesktop(saved names: [String], _ body: (Desktop, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let shared = try ZoneTemplate(name: "Fokus", widths: [50, 50], rows: 1)
        let saved = try names.map { try ZoneTemplate(name: $0, widths: [50, 50], rows: 1) }
        let key = screen.id.uuidString
        try desktop.configure(desktop.active.id) {
            $0.custom = shared
            $0.byDisplay[key] = shared
            $0.saved = saved
        }
        try body(desktop, root)
    }

    private func request() throws -> LayoutCommand.Request {
        try #require(LayoutCommand.request(command))
    }

    private func document(_ desktop: Desktop) throws -> Data {
        let request = try request()
        let preview = try #require(LayoutPreview(
            project: desktop.active.id, revision: desktop.revision, template: request.template,
            width: 5120, height: 1415, currentDisplay: request.currentDisplay, saveOnly: request.saveOnly))
        return try preview.encoded()
    }

    @Test func commandIsTypedOnlyInActiveEditor() throws {
        let request = try request()
        #expect(request.target == .saved)
        #expect(request.saveOnly && !request.currentDisplay)
        #expect(request.template == (try ZoneTemplate(name: "Skrivrum", widths: [26, 37, 37], rows: 2)))
        #expect(ConfigurationEntry.classify(command, activeOnly: true) == .layout(request))
        #expect(ConfigurationEntry.classify(command, activeOnly: false) == .proposal(Data(command.utf8)))
    }

    @Test(arguments: [["Fokus", "Läsning"], ["Fokus", "Skrivrum", "Läsning"]])
    func previewChangesOnlySavedListAndUndoes(_ names: [String]) throws {
        try withDesktop(saved: names) { desktop, root in
            let template = try request().template, before = desktop.book, options = desktop.active.options
            let project = desktop.active.id, revision = desktop.revision
            let entry = try desktop.previewEditorInput(document(desktop), only: project, display: screen)
            #expect(entry.geometry == nil && entry.plan.boundDisplay == nil)
            #expect(entry.reviewDisplay == screen)
            #expect(try Desktop(directory: root).book == before)

            try desktop.applyConfiguration(entry.plan, verifiedDisplay: entry.reviewDisplay?.id)
            let reloaded = try Desktop(directory: root), saved = reloaded.active.options.saved
            #expect(reloaded.book == desktop.book && reloaded.revision == revision + 1)
            #expect(saved.first == template)
            let remaining = options.saved.filter { $0.name != template.name }
            #expect(Array(saved.dropFirst()) == remaining)
            var expected = options
            expected.saved = saved
            #expect(reloaded.active.options == expected)
            let neighbours = before.projects.filter { $0.id != project }
            #expect(reloaded.book.projects.filter { $0.id != project } == neighbours)

            try desktop.undoConfiguration(expected: desktop.revision)
            let undone = try Desktop(directory: root)
            #expect(undone.book == before && undone.active.options.saved == options.saved)
        }
    }

    @Test func staleOrCatalogueWidePreviewIsRejected() throws {
        try withDesktop(saved: ["Fokus"]) { desktop, root in
            let input = try document(desktop), project = desktop.active.id
            let entry = try desktop.previewEditorInput(input, only: project, display: screen)
            #expect(throws: Desktop.Problem.self) { _ = try desktop.previewEditorInput(input, only: nil, display: screen) }
            try desktop.configure(project) { $0.previewDelay = 600 }
            let current = desktop.book, revision = desktop.revision
            #expect(throws: Desktop.Problem.self) { _ = try desktop.previewEditorInput(input, only: project, display: screen) }
            #expect(throws: Desktop.Problem.self) { try desktop.applyConfiguration(entry.plan, verifiedDisplay: nil) }
            let reloaded = try Desktop(directory: root)
            #expect(reloaded.book == current && reloaded.revision == revision)
        }
    }
}

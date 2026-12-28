import Foundation
@testable import RepriseApp
import RepriseCore
import Testing

/// Synthetic projects only. No window is linked, so the active desktop is never inspected.
@MainActor
struct DesktopOptionsTests {
    private func isolated(_ test: (Desktop, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(Desktop(directory: root), root)
    }

    private func request(_ changes: String, revision: Int64) -> Data {
        Data(#"{"version":1,"revision":\#(revision),"changes":[\#(changes)]}"#.utf8)
    }

    private func learn(in desktop: Desktop) throws {
        try desktop.configure(desktop.active.id) { options in
            options.learning = true
            try options.history.record(display: UUID(), roles: [UUID(), UUID()], visit: UUID(), widths: [60, 40])
        }
        #expect(desktop.active.options.history.observationCount == 1)
    }

    @Test func previousWorkspaceAlternatesAndRefusesStaleTargets() throws {
        try isolated { desktop, directory in
            let a = desktop.active.id, b = desktop.book.projects[1].id
            #expect(try desktop.returnTarget(expected: nil) == nil)
            _ = try desktop.select(b)
            for expected in [a, b, a, b] {
                let current = desktop.active.id
                #expect(throws: Desktop.Problem.changed) { try desktop.returnTarget(expected: current) }
                let destination = try desktop.returnTarget(expected: nil)
                let target = try #require(destination)
                #expect(target == expected)
                #expect(try desktop.returnTarget(expected: expected) == target)
                _ = try desktop.select(target)
                #expect(desktop.active.id == expected)
            }
            let second = try Desktop(directory: directory)
            #expect(try second.returnTarget(expected: nil) == nil)
            try second.configure(b) { $0.highContrast.toggle() }
            #expect(throws: Desktop.Problem.changed) { try desktop.returnTarget(expected: a) }
            #expect(desktop.active.id == b)
        }
    }

    @Test func approvedNamedGridSurvivesRestartAndResolvesFromSearch() throws {
        try isolated { desktop, directory in
            let before = desktop.book
            let target = try #require(before.projects.first { $0.name == "Studio" })
            let change = #"{"op":"zones","id":"\#(target.id)","name":"Fördelning","widths":"26/37/37","rows":"1"}"#
            let proposal = try desktop.previewConfiguration(request(change, revision: desktop.revision))
            #expect(desktop.book == before)
            #expect(ConfigurationReview.summary(proposal).contains("26/37/37"))
            try desktop.applyConfiguration(proposal)
            let restored = try Desktop(directory: directory)
            let book = restored.book
            #expect(book.active == before.active)
            #expect(book.projects.filter { $0.id != target.id } == before.projects.filter { $0.id != target.id })
            let command = try #require(LocalRecall.parse("Studio layout Fördelning", in: book))
            let named = try #require(command.template)
            #expect(command.target == target.id)
            let project = try #require(book.projects.first { $0.id == target.id })
            #expect(project.template(for: nil) == named)
            let frames = named.frames(in: CGRect(x: 0, y: 0, width: 5120, height: 1440))
            #expect(frames.map(\.width) == [1331, 1895, 1894])
            let temporary = try #require(LocalRecall.parse("Studio halvor", in: book))
            #expect(temporary.layout == .halves)
            #expect(try Desktop(directory: directory).book == book)
        }
    }

    @Test func optionsSurviveRestartWithDefaultAndDisplayOverrides() throws {
        try isolated { desktop, directory in
            let id = desktop.active.id
            let display = UUID().uuidString
            let other = UUID().uuidString
            #expect(desktop.active.template(for: display) == .preset(desktop.active.layout))
            let general = try ZoneTemplate(name: "Bred", widths: [70, 30], rows: 1)
            let external = try ZoneTemplate(name: "Rutnät", widths: [50, 50], rows: 2)
            let resources = try ProjectResources(tabs: ["https://example.com/docs"], chat: nil, document: nil)
            try learn(in: desktop)
            try desktop.configure(id) { options in
                try options.setTemplate(general)
                try options.setTemplate(external, display: display)
                options.resources = resources
                options.highContrast = true
                options.previewDelay = 600
            }

            let restarted = try Desktop(directory: directory)
            #expect(restarted.book == desktop.book && restarted.revision == desktop.revision)
            let options = restarted.active.options
            #expect(options.learning && options.history.observationCount == 1)
            #expect(options.highContrast && options.previewDelay == 600)
            #expect(options.resources == resources && options.saved == [external, general])
            #expect(restarted.active.template(for: nil) == general)
            #expect(restarted.active.template(for: other) == general)
            #expect(restarted.active.template(for: display) == external)

            let clear = request(#"{"op":"clearZones","id":"\#(id)","display":"\#(display)"}"#,
                                revision: restarted.revision)
            try restarted.applyConfiguration(restarted.previewConfiguration(clear))
            #expect(restarted.active.template(for: display) == general)
        }
    }

    @Test func editsApplyOnlyToTheActiveProject() throws {
        try isolated { desktop, directory in
            let before = desktop.book
            let first = before.projects[0].id
            let second = before.projects[1].id
            #expect(throws: Desktop.Problem.changed) {
                try desktop.configure(second) { $0.highContrast = true }
            }
            #expect(desktop.book == before && desktop.revision == 1)
            _ = try desktop.select(second)
            #expect(throws: Desktop.Problem.changed) {
                try desktop.configure(first) { $0.highContrast = true }
            }
            try desktop.configure(second) { $0.highContrast = true }
            let changed = desktop.book.projects.filter { $0.options != .empty }
            #expect(changed.map(\.id) == [second])
            #expect(try Desktop(directory: directory).book == desktop.book)
        }
    }

    @Test func historyAndVisitChangeOnlyOnARealSwitch() throws {
        try isolated { desktop, _ in
            let ids = desktop.book.projects.map(\.id)
            let initial = desktop.visit
            _ = try desktop.select(ids[0])
            #expect(desktop.visit == initial && desktop.previousProject == nil)

            _ = try desktop.select(ids[1])
            let visit = desktop.visit
            #expect(visit != initial && desktop.previousProject == ids[0])
            try desktop.configure(ids[1]) { $0.previewDelay = 500 }
            #expect(throws: ProjectBook.Failure.unknownProject) { _ = try desktop.select(UUID()) }
            #expect(desktop.visit == visit && desktop.previousProject == ids[0])

            _ = try desktop.select(ids[2])
            #expect(desktop.previousProject == ids[1])
            _ = try desktop.select(ids[1])
            #expect(desktop.visit != visit && desktop.previousProject == ids[2])
            _ = try desktop.removeActive(expected: ids[1])
            #expect(desktop.active.id == ids[0] && desktop.previousProject == ids[2])
        }
    }

    @Test func aDocumentCannotBelongToTwoProjects() throws {
        try isolated { desktop, directory in
            let file = URL(fileURLWithPath: "/synthetic/report.docx", isDirectory: false)
            let resources = try ProjectResources(tabs: [], chat: nil, document: file)
            try desktop.configure(desktop.active.id) { $0.resources = resources }
            _ = try desktop.select(desktop.book.projects[1].id)
            let before = desktop.book
            #expect(throws: ProjectBook.Failure.invalidCatalog) {
                try desktop.configure(before.active) { $0.resources = resources }
            }
            #expect(desktop.book == before && desktop.active.options == .empty)
            #expect(try Desktop(directory: directory).book == before)
        }
    }

    @Test func disablingOnlyLearningOffersNoUndo() throws {
        try isolated { desktop, directory in
            try learn(in: desktop)
            let off = request(#"{"op":"preferences","id":"\#(desktop.active.id)","learning":"false"}"#,
                              revision: desktop.revision)
            try desktop.applyConfiguration(desktop.previewConfiguration(off))
            #expect(!desktop.canUndoConfiguration)
            #expect(desktop.active.options == .empty)
            #expect(try Desktop(directory: directory).book == desktop.book)
        }
    }

    @Test func mixedUndoRestoresPreferencesButNeverLearningHistory() throws {
        try isolated { desktop, directory in
            try learn(in: desktop)
            let name = desktop.active.name
            let mixed = request(#"""
            {"op":"rename","id":"\#(desktop.active.id)","name":"Experiment"},
            {"op":"preferences","id":"\#(desktop.active.id)","learning":"false","highContrast":"true","previewDelay":"600"}
            """#, revision: desktop.revision)
            try desktop.applyConfiguration(desktop.previewConfiguration(mixed))
            #expect(desktop.canUndoConfiguration && desktop.active.name == "Experiment")
            #expect(desktop.active.options.highContrast && desktop.active.options.previewDelay == 600)

            let restored = try desktop.previewUndo()
            try desktop.undoConfiguration(expected: desktop.revision)
            #expect(desktop.book == restored && desktop.active.name == name)
            #expect(!desktop.active.options.learning && desktop.active.options.history == .empty)
            #expect(desktop.active.options == .empty && !desktop.canUndoConfiguration)
            #expect(try Desktop(directory: directory).book == restored)
        }
    }
}

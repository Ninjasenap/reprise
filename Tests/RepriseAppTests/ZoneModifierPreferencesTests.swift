import Foundation
import RepriseCore
@testable import RepriseApp
import Testing

/// Synthetic projects only. No window is linked, so the active desktop is never inspected.
@MainActor
struct ZoneModifierPreferencesTests {
    // The pre-modifier SQLite encoder produced these exact bytes with previewDelay set to 561.
    private static let legacy = #"{"byDisplay":{},"highContrast":false,"history":{"scopes":[]},"learning":false,"previewDelay":561,"resources":{"tabs":[]},"saved":[]}"#

    private func isolated(_ test: (Desktop, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(Desktop(directory: root), root)
    }

    private func request(_ project: UUID, _ fields: String, revision: Int64) -> Data {
        let change = #"{"op":"preferences","id":"\#(project)",\#(fields)}"#
        return Data(#"{"version":1,"revision":\#(revision),"changes":[\#(change)]}"#.utf8)
    }

    @Test func shiftKeepsLegacyBytes() throws {
        var options = try JSONDecoder().decode(ProjectOptions.self, from: Data(Self.legacy.utf8))
        #expect(options.dragModifier == .shift && options.previewDelay == 561)
        try options.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        #expect(try encoder.encode(options) == Data(Self.legacy.utf8))

        for modifier in ZoneModifier.allCases {
            options.dragModifier = modifier
            let restored = try JSONDecoder().decode(ProjectOptions.self, from: encoder.encode(options))
            #expect(restored == options && restored.dragModifier == modifier)
        }
        options.dragModifier = .shift
        #expect(try encoder.encode(options) == Data(Self.legacy.utf8))
    }

    @Test func manualAndProposedChangesPersistAndUndo() throws {
        try isolated { original, root in
            let id = original.active.id
            #expect(original.active.options.dragModifier == .shift)
            let others = original.book.projects.filter { $0.id != id }
            try #require(!others.isEmpty)
            try original.configure(id) { $0.dragModifier = .option }

            let desktop = try Desktop(directory: root)
            #expect(desktop.active.options.dragModifier == .option)
            let before = desktop.book
            #expect(desktop.revision == 2)
            #expect(before.projects.filter { $0.id != id } == others)

            let data = request(id, #""dragModifier":"controlOption""#, revision: desktop.revision)
            let proposal = try desktop.previewConfiguration(data, only: id)
            #expect(desktop.book == before)
            #expect(try Desktop(directory: root).book == before)
            try desktop.applyConfiguration(proposal)

            let reloaded = try Desktop(directory: root)
            #expect(reloaded.active.options.dragModifier == .controlOption)
            #expect(reloaded.book == proposal.after && reloaded.revision == 3)
            #expect(reloaded.book.projects.filter { $0.id != id } == others)
            #expect(reloaded.book.projects.allSatisfy { !$0.options.learning })

            let applied = desktop.revision
            #expect(try desktop.previewUndo() == before)
            try desktop.undoConfiguration(expected: applied)
            #expect(desktop.book == before)
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.undoConfiguration(expected: applied) }
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.applyConfiguration(proposal) }
            let restored = try Desktop(directory: root)
            #expect(restored.book == before && restored.revision == 4)
        }
    }

    @Test func summaryNamesModifiersInOrder() throws {
        let labels: [(ZoneModifier, String)] = [
            (.shift, "Skift"), (.option, "Alternativ"), (.shiftOption, "Skift + Alternativ"),
            (.controlOption, "Kontroll + Alternativ"), (.disabled, "Av"),
        ]
        #expect(Set(labels.map(\.0)) == Set(ZoneModifier.allCases))
        try isolated { desktop, _ in
            let id = desktop.active.id
            for (index, before) in labels.enumerated() {
                let after = labels[(index + 1) % labels.count]
                #expect(desktop.active.options.dragModifier == before.0)
                let data = request(id, #""dragModifier":"\#(after.0.rawValue)""#, revision: desktop.revision)
                let proposal = try desktop.previewConfiguration(data, only: id)
                let lines = ConfigurationReview.summary(proposal)
                    .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                let start = try #require(lines.firstIndex { $0.hasPrefix("Tidigare ") })
                // Compare whole values, because "Skift" is a substring of "Skift + Alternativ".
                let values = lines[start...].prefix(2).map { $0.components(separatedBy: "  ").last ?? "" }
                #expect(values == [before.1, after.1])
                try desktop.configure(id) { $0.dragModifier = after.0 }
                #expect(desktop.book == proposal.after)
            }
        }
    }

    @Test func invalidRequestsLeaveTheBookUnchanged() throws {
        try isolated { desktop, _ in
            let id = desktop.active.id
            let other = try #require(desktop.book.projects.first { $0.id != id }).id
            let before = desktop.book
            let valid = #""dragModifier":"option""#
            // First verify the valid request shape to isolate the rejected fields.
            _ = try desktop.previewConfiguration(request(id, valid, revision: desktop.revision), only: id)

            let denied = [(id, valid + #","learning":"true""#), (id, #""dragModifier":"command""#), (other, valid)]
            for (target, fields) in denied {
                let data = request(target, fields, revision: desktop.revision)
                #expect(throws: Desktop.Problem.invalidProposal) { try desktop.previewConfiguration(data, only: id) }
            }
            #expect(desktop.book == before)
        }
    }
}

import Foundation
@testable import RepriseApp
import RepriseCore
import Testing

/// Synthetic projects only. No window is linked, so Accessibility is never used.
@MainActor
struct ScopedReviewTests {
    @Test func scopedSchemaListsOnlySupportedOperations() throws {
        let data = try ConfigurationSchema.encoded(singleProject: true)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let operations = try #require(root["operations"] as? [[String: Any]])
        let keys = operations.compactMap { $0["op"] as? String }
        let expected = ["rename", "layout", "zones", "clearZones", "saveTemplate", "forgetTemplate",
                        "preferences", "resources"]
        #expect(keys == expected)
        #expect(root["approvalRequired"] as? Bool == true)
    }

    private func withDesktop(_ test: (Desktop, URL) throws -> Void) throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let store = root.appendingPathComponent("store", isDirectory: true)
        try test(Desktop(directory: store), store)
    }

    private func request(_ changes: [String], revision: Int64) -> Data {
        Data(#"{"version":1,"revision":\#(revision),"changes":[\#(changes.joined(separator: ","))]}"#.utf8)
    }

    private func rename(_ id: UUID, _ name: String) -> String {
        #"{"op":"rename","id":"\#(id)","name":"\#(name)"}"#
    }

    @Test func activePromptIsIndependentOfEveryOtherProject() throws {
        try withDesktop { desktop, _ in
            let active = desktop.active.id
            let others = desktop.book.projects.map(\.id).filter { $0 != active }
            let original = try ConfigurationReview.activePrompt(desktop.book, revision: 7)
            #expect(original.contains(active.uuidString))
            let unrelated = request([
                #"{"op":"remove","id":"\#(others[0])"}"#,
                rename(others[1], "Hidden-Rename"),
                #"{"op":"zones","id":"\#(others[2])","name":"Hidden-Grid","widths":"70/30","rows":"2"}"#,
                #"{"op":"preferences","id":"\#(others[3])","highContrast":"true","previewDelay":"600"}"#,
                #"{"op":"create","name":"Hidden-New","layout":"halves"}"#
            ], revision: desktop.revision)
            try desktop.applyConfiguration(desktop.previewConfiguration(unrelated))
            let redacted = try ConfigurationReview.activePrompt(desktop.book, revision: 7)
            #expect(Data(redacted.utf8) == Data(original.utf8))
            #expect(!redacted.contains("Hidden-"))
            for id in Set(others + desktop.book.projects.map(\.id)) where id != active {
                #expect(!redacted.contains(id.uuidString))
            }
            try desktop.applyConfiguration(desktop.previewConfiguration(
                request([rename(active, "Visible-Active")], revision: desktop.revision), only: active))
            #expect(try ConfigurationReview.activePrompt(desktop.book, revision: 7).contains("Visible-Active"))
        }
    }

    @Test func aConcurrentCatalogueChangeBlocksReviewedEffectsWithoutReplacingLiveState() throws {
        try withDesktop { desktop, directory in
            let original = desktop.book
            try desktop.confirmCatalogue()
            let other = try Desktop(directory: directory)
            try other.edit { _ = try $0.create("Concurrent") }
            #expect(throws: Desktop.Problem.changed) { try desktop.confirmCatalogue() }
            #expect(desktop.book == original)
            #expect(try Desktop(directory: directory).book == other.book)
        }
    }

    @Test func scopeRejectsOperationsThatAreValidWithoutIt() throws {
        try withDesktop { desktop, _ in
            let before = desktop.book, revision = desktop.revision
            let active = desktop.active
            let other = try #require(before.projects.first { $0.id != active.id })
            let batches = [
                [#"{"op":"create","name":"Extra"}"#],
                [#"{"op":"remove","id":"\#(other.id)"}"#],
                [#"{"op":"layout","id":"\#(other.id)","layout":"26/37/37"}"#],
                [rename(active.id, "Allowed"), rename(other.id, "Outside")],
                // A net change limited to the active project must not hide outside operations.
                [rename(other.id, "Detour"), rename(other.id, other.name), rename(active.id, "Allowed")]
            ]
            for batch in batches {
                let data = request(batch, revision: revision)
                _ = try desktop.previewConfiguration(data)
                #expect(throws: Desktop.Problem.self) { _ = try desktop.previewConfiguration(data, only: active.id) }
            }
            let outside = request([rename(other.id, "Outside")], revision: revision)
            #expect(throws: Desktop.Problem.self) { _ = try desktop.previewConfiguration(outside, only: other.id) }
            #expect(desktop.book == before && desktop.revision == revision)
        }
    }

    @Test func scopedApplyAndUndoPersistAndRejectStaleRevisions() throws {
        try withDesktop { desktop, directory in
            let before = desktop.book, first = desktop.revision, active = desktop.active.id
            let data = request([rename(active, "Scoped")], revision: first)
            let proposal = try desktop.previewConfiguration(data, only: active)
            #expect(desktop.book == before)
            try desktop.applyConfiguration(proposal)
            #expect(desktop.active.name == "Scoped")
            #expect(desktop.book.projects.filter { $0.id != active } == before.projects.filter { $0.id != active })
            #expect(try Desktop(directory: directory).book == desktop.book)
            #expect(throws: Desktop.Problem.staleProposal) { _ = try desktop.previewConfiguration(data, only: active) }
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.applyConfiguration(proposal) }
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.undoConfiguration(expected: first) }
            try desktop.undoConfiguration(expected: desktop.revision)
            #expect(try desktop.book == before && Desktop(directory: directory).book == before)

            let pending = request([rename(active, "Late")], revision: desktop.revision)
            let late = try desktop.previewConfiguration(pending, only: active)
            _ = try desktop.select(try #require(before.projects.first { $0.id != active }).id)
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.applyConfiguration(late) }
            let fresh = request([rename(active, "Late")], revision: desktop.revision)
            #expect(throws: Desktop.Problem.self) { _ = try desktop.previewConfiguration(fresh, only: active) }
        }
    }
}

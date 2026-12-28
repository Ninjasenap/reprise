import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Synthetic end-to-end checks of the read-only layout preview and its local approval.
@MainActor
@Suite struct LayoutPreviewPipelineTests {
    private struct Response: Decodable {
        struct Zone: Decodable {
            let index: Int
            let x: Double
            let y: Double
            let width: Double
            let height: Double
        }

        let status: String
        let approvalRequired: Bool
        let zones: [Zone]
    }

    private func makePreview(for project: UUID) throws -> LayoutPreview {
        let json = #"{"version":1,"project":"\#(project.uuidString)","revision":1,"width":5120,"height":1415,"command":"Spara layout 26/37/37 i två rader som Planering"}"#
        let request = try #require(LayoutPreviewRequest(Data(json.utf8)))
        return try #require(LayoutPreview(request))
    }

    /// Extracts the proposal from the response the way an external client would.
    private func extractProposal(from stdout: Data) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: stdout)
        let root = try #require(object as? [String: Any])
        #expect(Set(root.keys) == ["version", "status", "approvalRequired", "proposal", "zones"])
        let proposal = try #require(root["proposal"] as? [String: Any])
        #expect(Set(proposal.keys) == ["version", "revision", "changes"])
        let changes = try #require(proposal["changes"] as? [[String: String]])
        #expect(changes.count == 1)
        #expect(changes.allSatisfy { Set($0.keys) == ["op", "id", "name", "widths", "rows"] })
        return try JSONSerialization.data(withJSONObject: proposal, options: [.sortedKeys])
    }

    private func withDesktop(_ body: (Desktop, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("reprise-layout-preview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let desktop = try Desktop(directory: directory)
        try #require(desktop.revision == 1)
        try body(desktop, directory)
    }

    @Test func geometryIsDeterministicFromTheTopLeft() throws {
        let preview = try makePreview(for: UUID())
        let stdout = try preview.encoded()
        #expect(try preview.encoded() == stdout)

        let response = try JSONDecoder().decode(Response.self, from: stdout)
        #expect(response.status == "preview")
        #expect(response.approvalRequired)
        #expect(response.zones.map(\.index) == Array(1...6))

        let frames = response.zones
            .map { [$0.x, $0.y, $0.width, $0.height] }
        let expected: [[Double]] = [
            [0, 0, 1331, 707.5], [1331, 0, 1895, 707.5], [3226, 0, 1894, 707.5],
            [0, 707.5, 1331, 707.5], [1331, 707.5, 1895, 707.5], [3226, 707.5, 1894, 707.5]
        ]
        #expect(frames == expected)
    }

    @Test func approvedPreviewSurvivesRestartAndCanBeUndone() throws {
        try withDesktop { desktop, directory in
            let original = desktop.book
            let project = original.active
            let preview = try makePreview(for: project)
            let stdout = try preview.encoded()

            let text = try #require(String(data: stdout, encoding: .utf8))
            for item in original.projects {
                #expect(!text.contains(item.name))
                if item.id != project { #expect(!text.contains(item.id.uuidString)) }
            }
            for privateKey in ["tabs", "chat", "document", "display", "://"] {
                #expect(!text.contains(privateKey))
            }

            let data = try extractProposal(from: stdout)
            let proposal = try desktop.previewConfiguration(data, only: project)
            #expect(desktop.book == original)
            #expect(desktop.revision == 1)

            try desktop.applyConfiguration(proposal)
            let applied = desktop.active.template(for: nil)
            #expect(applied == preview.template)
            #expect(applied.name == "Planering")
            #expect(applied.widths == [26, 37, 37])
            #expect(applied.rows == 2)
            let neighbours = original.projects.filter { $0.id != project }
            #expect(desktop.book.projects.filter { $0.id != project } == neighbours)

            let restarted = try Desktop(directory: directory)
            #expect(restarted.book == desktop.book)
            #expect(restarted.revision == desktop.revision)

            #expect(throws: Desktop.Problem.staleProposal) {
                _ = try desktop.previewConfiguration(data, only: project)
            }
            #expect(throws: Desktop.Problem.staleProposal) { try desktop.applyConfiguration(proposal) }

            try desktop.undoConfiguration(expected: desktop.revision)
            #expect(desktop.book == original)
            #expect(try Desktop(directory: directory).book == original)
        }
    }

    @Test func proposalForAnotherProjectIsRefused() throws {
        try withDesktop { desktop, directory in
            let original = desktop.book
            let other = try #require(original.projects.first { $0.id != original.active }).id
            let forged = try extractProposal(from: makePreview(for: other).encoded())

            #expect(throws: Desktop.Problem.invalidProposal) {
                _ = try desktop.previewConfiguration(forged, only: original.active)
            }
            #expect(throws: Desktop.Problem.changed) {
                _ = try desktop.previewConfiguration(forged, only: other)
            }
            #expect(desktop.book == original)
            #expect(desktop.revision == 1)
            #expect(try Desktop(directory: directory).book == original)
        }
    }
}

import Foundation
import RepriseCore
@testable import RepriseMac
@testable import RepriseApp
import Testing

@MainActor
struct CreatedDocumentIdentityTests {
    @Test func stalePathNeverBindsAnEarlierWindow() async throws {
        let manager = FileManager.default
        let path = manager.temporaryDirectory.path
        let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        let root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        let file = root.appendingPathComponent("Synthetic.docx", isDirectory: false)
        try Data("fixture".utf8).write(to: file)
        let earlier = try WordDocument.LocalFile(file)
        let earlierWindow = file.absoluteString
        try manager.moveItem(at: file, to: root.appendingPathComponent("Moved.docx", isDirectory: false))
        let created = try WordDocument.createBlank(at: file)
        try created.validate()
        #expect(throws: WordDocument.Failure.changed) { try earlier.validate() }
        let book = try ProjectBook(names: ["Fixture"])
        let plan = try #require(NewDocumentReference(file: file, book: book, revision: 1, visit: UUID(), generation: 1))
        var requests = 0, binds = 0, saves = 0
        let result = await NewDocumentFlow.finish(reference: plan, validate: { try created.validate() }, open: {
            try await WordDocument.resolve(fresh: { _ in true }, validate: { try created.validate() }, lookup: {
                ManagedWindow.documentMatches(earlierWindow, file) ? earlierWindow : nil
            }, request: { requests += 1 })
        }, verify: { window in
            guard ManagedWindow.documentMatches(window, file) else { throw WordDocument.Failure.uncertain }
        }, bind: { _, check in
            try check()
            binds += 1
        }, save: { _ in saves += 1 })
        #expect(result == .unconfirmed)
        #expect(requests == 0 && binds == 0 && saves == 0)
    }
}

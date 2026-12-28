import Foundation
import RepriseCore

/// Identify a project's saved document by its exact URL without inspecting the filesystem.
struct DocumentVisit: Equatable {
    let destination: UUID
    let name: String

    private let source: UUID
    private let revision: Int64
    private let visit: UUID
    private let display: UInt64
    /// Detached resources holding only the document, so its path stays redacted.
    private let resources: ProjectResources

    init?(file: URL, book: ProjectBook, revision: Int64, visit: UUID, display: UInt64) {
        guard revision > 0,
              let resources = try? ProjectResources(tabs: [], chat: nil, document: file)
        else { return nil }

        // Include the active project in the search so shared ownership is rejected.
        let owners = book.projects.filter { project in
            guard let saved = project.options.resources.document else { return false }
            return saved == file && saved.absoluteString == file.absoluteString
        }
        guard owners.count == 1, let owner = owners.first, owner.id != book.active else { return nil }

        self.destination = owner.id
        self.name = owner.name
        self.source = book.active
        self.revision = revision
        self.visit = visit
        self.display = display
        self.resources = resources
    }

    /// Resolves the document again and requires an identical snapshot.
    func matches(book: ProjectBook, revision: Int64, visit: UUID, display: UInt64) -> Bool {
        guard let file = resources.document else { return false }
        return Self(file: file, book: book, revision: revision, visit: visit, display: display) == self
    }
}

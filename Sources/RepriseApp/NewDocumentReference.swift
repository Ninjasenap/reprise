import Foundation
import RepriseCore

/// Proposes a newly created Word document as the active project's saved document.
/// The caller owns consent, live launch and binding checks, cross-project policy and saving.
struct NewDocumentReference: Equatable {
    let project: UUID
    var replacesExisting: Bool { options.resources.document != nil }

    private let options: ProjectOptions
    private let revision: Int64
    private let visit: UUID
    private let generation: UInt64
    private let proposed: ProjectResources

    init?(file: URL, book: ProjectBook, revision: Int64, visit: UUID, generation: UInt64) {
        guard revision > 0,
              let active = book.projects.first(where: { $0.id == book.active })
        else { return nil }

        let current = active.options.resources
        guard let proposed = try? ProjectResources(tabs: current.tabs, chat: current.chat, document: file)
        else { return nil }

        guard !Self.alreadySaved(file, in: book) else { return nil }

        self.project = active.id
        self.options = active.options
        self.revision = revision
        self.visit = visit
        self.generation = generation
        self.proposed = proposed
    }

    /// Avoid creating a missing saved file under a case or Unicode spelling variant.
    /// This deliberately errs on the side of caution on case-sensitive volumes too.
    static func alreadySaved(_ file: URL, in book: ProjectBook) -> Bool {
        book.projects.contains {
            guard let saved = $0.options.resources.document else { return false }
            return saved.path.caseInsensitiveCompare(file.path) == .orderedSame
        }
    }

    /// Returns the resources to save only if the reviewed snapshot is still identical.
    func resources(in book: ProjectBook, revision: Int64, visit: UUID, generation: UInt64) -> ProjectResources? {
        guard let file = proposed.document,
              Self(file: file, book: book, revision: revision, visit: visit, generation: generation) == self
        else { return nil }
        return proposed
    }
}

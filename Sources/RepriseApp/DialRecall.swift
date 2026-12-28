import Foundation
import RepriseCore

/// Captures only workspace identities and context markers. The dial consumes the selection once.
struct DialRecall: Equatable, Sendable {
    private let allowed: Set<UUID>
    private let active: UUID
    private let revision: Int64
    private let visit: UUID
    private let generation: UInt64

    init(book: ProjectBook, revision: Int64, visit: UUID, generation: UInt64) {
        allowed = Set(book.projects.map(\.id))
        active = book.active
        self.revision = revision
        self.visit = visit
        self.generation = generation
    }

    /// A visit change also invalidates a dial opened before switching away and back.
    func resolve(_ id: UUID, in book: ProjectBook, revision: Int64, visit: UUID,
                 generation: UInt64, busy: Bool) -> LocalRecall? {
        guard !busy, revision > 0, allowed.contains(id),
              self == Self(book: book, revision: revision, visit: visit, generation: generation)
        else { return nil }
        return LocalRecall.forProject(id, in: book)
    }
}

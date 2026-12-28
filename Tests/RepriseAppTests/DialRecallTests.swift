import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@Suite struct DialRecallTests {
    private let visit = UUID()

    private func makeBook() throws -> ProjectBook {
        try ProjectBook(names: ["Studio", "Studio 26/37/37", "Notes"])
    }

    private func capture(_ book: ProjectBook) -> DialRecall {
        DialRecall(book: book, revision: 7, visit: visit, generation: 3)
    }

    @Test func resolvesExactIDsEvenWhenTheNameHasTwoTextReadings() throws {
        let book = try makeBook()
        let gate = capture(book)
        let literal = "Studio 26/37/37"
        #expect(LocalRecall.candidates(literal, in: book).count == 2)
        #expect(LocalRecall.parse(literal, in: book) == nil)

        // Includes the active workspace and the literal project named like a grid request.
        for project in book.projects {
            let recall = try #require(gate.resolve(project.id, in: book, revision: 7, visit: visit,
                                                   generation: 3, busy: false))
            #expect(recall.target == project.id)
            #expect(recall.template == nil)
            #expect(recall == LocalRecall.forProject(project.id, in: book))
        }
    }

    @Test func refusesBusyOrStaleContextEvenAfterReturning() throws {
        var book = try makeBook()
        let gate = capture(book)
        let original = book.active
        let target = book.projects[1].id
        func resolve(revision: Int64 = 7, visit: UUID? = nil, generation: UInt64 = 3,
                     busy: Bool = false) -> LocalRecall? {
            gate.resolve(target, in: book, revision: revision, visit: visit ?? self.visit,
                         generation: generation, busy: busy)
        }
        #expect(resolve(busy: true) == nil)
        #expect(resolve(revision: 8) == nil)
        #expect(resolve(generation: 4) == nil)
        #expect(resolve()?.target == target)

        try book.select(target)
        #expect(resolve() == nil)
        try book.select(original)
        #expect(resolve(visit: UUID()) == nil)
    }

    @Test(arguments: [Int64.min, -1, 0])
    func refusesNonPositiveRevisionEvenWhenItMatches(_ invalid: Int64) throws {
        let book = try makeBook()
        let gate = DialRecall(book: book, revision: invalid, visit: visit, generation: 3)
        #expect(gate.resolve(book.active, in: book, revision: invalid, visit: visit,
                             generation: 3, busy: false) == nil)
    }

    @Test func rejectsUnknownIDsAndSameNameReplacementAtTheSameRevision() throws {
        var book = try makeBook()
        let gate = capture(book)
        let target = book.projects[1]
        func resolve(_ id: UUID) -> LocalRecall? {
            gate.resolve(id, in: book, revision: 7, visit: visit, generation: 3, busy: false)
        }
        let unknown = UUID()
        #expect(resolve(unknown) == nil)
        #expect(LocalRecall.forProject(unknown, in: book) == nil)

        try book.remove(target.id)
        #expect(resolve(target.id) == nil)
        #expect(LocalRecall.forProject(target.id, in: book) == nil)
        let replacement = try book.create(target.name)
        #expect(LocalRecall.forProject(replacement, in: book)?.target == replacement)
        #expect(resolve(replacement) == nil)
        // The authorized set changed, so even a surviving selection needs a new dial.
        #expect(resolve(book.active) == nil)
    }
}

import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct DocumentVisitTests {
    private let file = URL(fileURLWithPath: "/synthetic/A/Sample.docx", isDirectory: false)
    private let sibling = URL(fileURLWithPath: "/synthetic/B/Sample.docx", isDirectory: false)
    private let token = UUID()
    private let revision: Int64 = 9_007_199_254_740_992
    private let display: UInt64 = 0

    private func assign(_ document: URL?, to id: UUID, in book: inout ProjectBook) throws {
        var options = ProjectOptions.empty
        options.resources = try ProjectResources(tabs: [], chat: nil, document: document)
        try book.setOptions(options, for: id)
    }

    private func fixture() throws -> ProjectBook {
        var book = try ProjectBook(names: ["Origin", "Owner", "Third"])
        try assign(file, to: book.projects[1].id, in: &book)
        return book
    }

    private func make(_ file: URL, in book: ProjectBook) -> DocumentVisit? {
        DocumentVisit(file: file, book: book, revision: revision, visit: token, display: display)
    }

    private func matches(_ visit: DocumentVisit, in book: ProjectBook) -> Bool {
        visit.matches(book: book, revision: revision, visit: token, display: display)
    }

    @Test func resolvesOnlyTheExactSavedURLInAnotherWorkspace() throws {
        var book = try fixture()
        let visit = try #require(make(file, in: book))
        #expect(visit.destination == book.projects[1].id)
        #expect(visit.name == "Owner")
        #expect(matches(visit, in: book))
        #expect(!String(reflecting: visit).contains(file.lastPathComponent))
        #expect(make(sibling, in: book) == nil)

        let third = book.projects[2].id
        try assign(sibling, to: third, in: &book)
        #expect(make(sibling, in: book)?.destination == third)
        #expect(make(file, in: book) == visit)
        try book.select(visit.destination)
        #expect(make(file, in: book) == nil)
    }

    @Test(arguments: [Int64(0), -1, .min])
    func rejectsNonpositiveRevision(_ invalid: Int64) throws {
        let book = try fixture()
        #expect(DocumentVisit(file: file, book: book, revision: invalid, visit: token, display: display) == nil)
    }

    @Test func revalidatesRevisionVisitAndDisplayIndependently() throws {
        let book = try fixture()
        let visit = try #require(make(file, in: book))
        #expect(!visit.matches(book: book, revision: revision + 1, visit: token, display: display))
        #expect(!visit.matches(book: book, revision: revision, visit: UUID(), display: display))
        #expect(!visit.matches(book: book, revision: revision, visit: token, display: display + 1))
    }

    @Test func rejectsChangedOriginEvenWhenDestinationIsStillValid() throws {
        var book = try fixture()
        let visit = try #require(make(file, in: book))
        try book.select(book.projects[2].id)
        #expect(make(file, in: book)?.destination == visit.destination)
        #expect(!matches(visit, in: book))
        try book.select(visit.destination)
        #expect(!matches(visit, in: book))
    }

    @Test func rechecksOwnerNameAndExactPathEvenAtTheSameRevision() throws {
        var book = try fixture()
        let visit = try #require(make(file, in: book))
        try book.rename(visit.destination, to: "Renamed")
        #expect(!matches(visit, in: book))
        let renamed = try #require(make(file, in: book))
        #expect(renamed.name == "Renamed")
        try assign(sibling, to: visit.destination, in: &book)
        #expect(!matches(renamed, in: book))
        #expect(make(file, in: book) == nil)
        #expect(make(sibling, in: book)?.destination == visit.destination)
    }

    @Test func rejectsClearedAndReassignedDocument() throws {
        var book = try fixture()
        let visit = try #require(make(file, in: book))
        try assign(nil, to: visit.destination, in: &book)
        #expect(make(file, in: book) == nil)
        #expect(!matches(visit, in: book))
        let third = book.projects[2].id
        try assign(file, to: third, in: &book)
        #expect(make(file, in: book)?.destination == third)
        #expect(!matches(visit, in: book))
    }

    @Test func rejectsRemovedOwnerAndSameNameReplacement() throws {
        var book = try fixture()
        let stale = try #require(make(file, in: book))
        try book.remove(stale.destination)
        #expect(!matches(stale, in: book))
        let replacement = try book.create(stale.name)
        try assign(file, to: replacement, in: &book)
        #expect(replacement != stale.destination)
        #expect(make(file, in: book)?.destination == replacement)
        #expect(!matches(stale, in: book))
    }

    @Test func catalogueRejectsDuplicateOwnershipBeforeReview() throws {
        var book = try fixture()
        let original = book
        #expect(throws: ProjectBook.Failure.invalidCatalog) {
            try assign(file, to: original.active, in: &book)
        }
        #expect(book == original)
    }
}

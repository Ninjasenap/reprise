import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct NewDocumentReferenceTests {
    private let file = URL(fileURLWithPath: "/Synthetic/New Draft.docx", isDirectory: false)
    private let old = URL(fileURLWithPath: "/Synthetic/Old Draft.docx", isDirectory: false)
    private let tabs = ["https://example.com/one", "https://example.com/two", "https://example.com/one"]
    private let chat = "https://chatgpt.com/c/11111111-2222-3333-4444-555555555555"
    private let visit = UUID()

    private func makeBook(document: URL? = nil) throws -> ProjectBook {
        var book = try ProjectBook(names: ["Alpha", "Beta"])
        var options = ProjectOptions.empty
        options.resources = try ProjectResources(tabs: tabs, chat: chat, document: document)
        try book.setOptions(options, for: book.active)
        return book
    }

    private func save(_ document: URL, at index: Int, in book: inout ProjectBook) throws {
        var options = book.projects[index].options
        options.resources = try ProjectResources(
            tabs: options.resources.tabs, chat: options.resources.chat, document: document)
        try book.setOptions(options, for: book.projects[index].id)
    }

    private func make(_ url: URL, _ book: ProjectBook, revision: Int64 = 3) -> NewDocumentReference? {
        NewDocumentReference(file: url, book: book, revision: revision, visit: visit, generation: 7)
    }

    @Test func addsDocumentAndPreservesTabsAndChat() throws {
        let book = try makeBook()
        let reference = try #require(make(file, book))
        #expect(reference.project == book.active)
        #expect(!reference.replacesExisting)

        let result = try #require(reference.resources(in: book, revision: 3, visit: visit, generation: 7))
        #expect(result.tabs == tabs)
        #expect(result.chat == chat)
        #expect(result.document == file)
    }

    @Test func reportsReplacement() throws {
        let book = try makeBook(document: old)
        let reference = try #require(make(file, book))
        #expect(reference.replacesExisting)
        let result = try #require(reference.resources(in: book, revision: 3, visit: visit, generation: 7))
        #expect(result.document == file)
        #expect(result.tabs == tabs)
        #expect(result.chat == chat)
        #expect(book.projects[0].options.resources.document == old)
    }

    @Test func rejectsInvalidInput() throws {
        let book = try makeBook()
        #expect(make(file, book, revision: 0) == nil)
        #expect(make(file, book, revision: -1) == nil)
        #expect(make(URL(fileURLWithPath: "/Synthetic/Draft.txt", isDirectory: false), book) == nil)
        let remote = try #require(URL(string: "https://example.com/Draft.docx"))
        let query = try #require(URL(string: "file:///Synthetic/Draft.docx?token=example"))
        #expect(make(remote, book) == nil)
        #expect(make(query, book) == nil)
    }

    @Test(arguments: [0, 1])
    func rejectsDocumentAlreadySaved(index: Int) throws {
        var book = try makeBook()
        try save(file, at: index, in: &book)
        #expect(make(file, book) == nil)
    }

    @Test func rejectsEquivalentSpellingOfAnExistingPath() throws {
        let saved = URL(fileURLWithPath: "/Synthetic/Råd.docx", isDirectory: false)
        let decomposed = URL(fileURLWithPath: "/Synthetic/Ra\u{30A}d.docx", isDirectory: false)
        let book = try makeBook(document: saved)
        #expect(make(decomposed, book) == nil)
    }

    @Test func rejectsCaseAndCanonicalVariantsWithoutConsultingTheVolume() throws {
        var book = try makeBook()
        let saved = URL(fileURLWithPath: "/Synthetic/Råd.docx", isDirectory: false)
        try save(saved, at: 1, in: &book)
        let other = URL(fileURLWithPath: "/synthetic/RA\u{30A}D.docx", isDirectory: false)
        #expect(NewDocumentReference.alreadySaved(other, in: book))
        #expect(make(other, book) == nil)
        #expect(make(file, book) != nil)
    }

    @Test func rejectsStaleContext() throws {
        let book = try makeBook()
        let reference = try #require(make(file, book))
        #expect(reference.resources(in: book, revision: 4, visit: visit, generation: 7) == nil)
        #expect(reference.resources(in: book, revision: 3, visit: UUID(), generation: 7) == nil)
        #expect(reference.resources(in: book, revision: 3, visit: visit, generation: 8) == nil)
    }

    @Test func rejectsChangedActiveProject() throws {
        var book = try makeBook()
        try book.setOptions(book.projects[0].options, for: book.projects[1].id)
        let reference = try #require(make(file, book))
        try book.select(book.projects[1].id)
        #expect(reference.resources(in: book, revision: 3, visit: visit, generation: 7) == nil)
    }

    @Test func rejectsOptionsChangedAtSameRevision() throws {
        var book = try makeBook()
        let reference = try #require(make(file, book))
        var options = book.projects[0].options
        options.highContrast.toggle()
        try book.setOptions(options, for: book.active)
        #expect(reference.resources(in: book, revision: 3, visit: visit, generation: 7) == nil)
    }

    @Test(arguments: [0, 1])
    func rejectsTargetSavedDuringReview(index: Int) throws {
        var book = try makeBook()
        let reference = try #require(make(file, book))
        try save(file, at: index, in: &book)
        #expect(reference.resources(in: book, revision: 3, visit: visit, generation: 7) == nil)
    }

    @Test func descriptionsRedactPaths() throws {
        let book = try makeBook(document: old)
        let reference = try #require(make(file, book))
        var details = ""
        dump(reference, to: &details)
        for text in [String(describing: reference), String(reflecting: reference), details] {
            #expect(!text.contains(tabs[0]))
            #expect(!text.contains(chat))
            #expect(!text.contains("Synthetic"))
            #expect(!text.contains("Draft"))
        }
    }
}

import Foundation
import RepriseCore
import Testing

@Suite struct CurrentDisplayProposalTests {
    private typealias Failure = ConfigurationProposal.Failure
    private let screen = UUID()
    private let side = UUID()

    private func grid(_ name: String = "Grid") throws -> ZoneTemplate {
        try ZoneTemplate(name: name, widths: [26, 37, 37], rows: 1)
    }

    private func editing(
        _ book: ProjectBook, _ edit: (inout ProjectOptions) throws -> Void
    ) throws -> ProjectBook {
        var book = book
        var options = book.projects[0].options
        try edit(&options)
        try book.setOptions(options, for: book.active)
        return book
    }

    /// Alpha has a project-wide default and an override on another screen.
    private func makeBook() throws -> ProjectBook {
        try editing(ProjectBook(names: ["Alpha", "Beta"])) {
            try $0.setTemplate(ZoneTemplate(name: "Default", widths: [50, 50], rows: 1))
            try $0.setTemplate(
                ZoneTemplate(name: "Side", widths: [30, 70], rows: 2), display: side.uuidString)
        }
    }

    private func request(_ changes: String...) -> Data {
        Data(#"{"version":1,"revision":7,"changes":[\#(changes.joined(separator: ","))]}"#.utf8)
    }

    private func field(_ display: String?) -> String {
        display.map { #","display":"\#($0)""# } ?? ""
    }

    private func zones(_ id: UUID, name: String = "Grid", display: String? = "current") -> String {
        #"{"op":"zones","id":"\#(id)","name":"\#(name)","widths":"26/37/37","rows":"1"\#(field(display))}"#
    }

    private func clear(_ id: UUID, display: String? = "current") -> String {
        #"{"op":"clearZones","id":"\#(id)"\#(field(display))}"#
    }

    /// Runs the unscoped and scoped overloads.
    private func previews(_ data: Data, _ book: ProjectBook) throws -> [ConfigurationProposal] {
        [
            try .preview(data, in: book, revision: 7, currentDisplay: screen),
            try .preview(data, in: book, revision: 7, only: book.active, currentDisplay: screen),
        ]
    }

    private func expectInvalid(_ data: Data, _ book: ProjectBook, display: UUID?) {
        #expect(throws: Failure.invalid) {
            try ConfigurationProposal.preview(data, in: book, revision: 7, currentDisplay: display)
        }
        #expect(throws: Failure.invalid) {
            try ConfigurationProposal.preview(
                data, in: book, revision: 7, only: book.active, currentDisplay: display)
        }
    }

    @Test func setMatchesExplicitUUIDAndManualEdit() throws {
        let book = try makeBook(), id = book.active
        let expected = try editing(book) { try $0.setTemplate(grid(), display: screen.uuidString) }
        for proposal in try previews(request(zones(id)), book) {
            #expect(proposal.before == book)
            #expect(proposal.after == expected)
            #expect(proposal.boundDisplay == screen)
        }
        let explicit = request(zones(id, display: screen.uuidString))
        for proposal in try previews(explicit, book) {
            #expect(proposal.after == expected)
            #expect(proposal.boundDisplay == nil)
        }
        let alternate = try ConfigurationProposal.preview(request(zones(id)), in: book, revision: 7, currentDisplay: side)
        let changedSide = try editing(book) { try $0.setTemplate(grid(), display: side.uuidString) }
        #expect(alternate.after == changedSide)
        #expect(alternate.boundDisplay == side)
        let elsewhere = try ConfigurationProposal.preview(explicit, in: book, revision: 7, currentDisplay: side)
        #expect(elsewhere.after == expected)
        #expect(elsewhere.boundDisplay == nil)
    }

    @Test func clearRemovesOnlyCurrentScreen() throws {
        let book = try editing(makeBook()) { try $0.setTemplate(grid(), display: screen.uuidString) }
        let expected = try editing(book) { $0.byDisplay[screen.uuidString] = nil }
        for proposal in try previews(request(clear(book.active)), book) {
            #expect(proposal.after == expected)
            #expect(proposal.boundDisplay == screen)
        }
        for proposal in try previews(request(clear(book.active, display: screen.uuidString)), book) {
            #expect(proposal.after == expected)
            #expect(proposal.boundDisplay == nil)
        }
    }

    @Test func omittedDisplayStaysProjectWideAndUnbound() throws {
        let book = try makeBook(), id = book.active
        for name in ["Grid", "current"] {
            let manual = try editing(book) { try $0.setTemplate(grid(name)) }
            for proposal in try previews(request(zones(id, name: name, display: nil)), book) {
                #expect(proposal.after == manual)
                #expect(proposal.boundDisplay == nil)
            }
        }
        for proposal in try previews(request(clear(id, display: nil)), book) {
            let options = proposal.after.projects[0].options
            #expect(options.custom == nil)
            #expect(options.byDisplay == book.projects[0].options.byDisplay)
            #expect(proposal.boundDisplay == nil)
        }
    }

    @Test func missingBindingIsInvalid() throws {
        let book = try makeBook(), id = book.active
        expectInvalid(request(zones(id)), book, display: nil)
        expectInvalid(request(clear(id)), book, display: nil)
    }

    @Test(arguments: ["Current", "CURRENT", " current", "current ", #"current\n"#, ""])
    func inexactAliasIsInvalid(_ alias: String) throws {
        let book = try makeBook(), id = book.active
        expectInvalid(request(zones(id, display: alias)), book, display: screen)
        expectInvalid(request(clear(id, display: alias)), book, display: screen)
    }

    @Test func aliasOutsideZoneDisplayIsInvalid() throws {
        let book = try makeBook(), id = book.active
        let rename = #"{"op":"rename","id":"\#(id)","name":"Gamma","display":"current"}"#
        expectInvalid(request(rename), book, display: screen)
        expectInvalid(request(#"{"op":"clearZones","id":"current"}"#), book, display: screen)
    }

    @Test(arguments: ["display", #"\u0064isplay"#])
    func duplicateDisplayKeyIsInvalid(_ key: String) throws {
        let book = try makeBook(), id = book.active
        let change = #"{"op":"clearZones","id":"\#(id)","display":"current","\#(key)":"\#(side)"}"#
        expectInvalid(request(zones(id), change), book, display: screen)
    }

    @Test func scopedBatchRejectsAliasForOtherProject() throws {
        let book = try makeBook(), id = book.active, beta = book.projects[1].id
        for foreign in [zones(beta), clear(beta)] {
            #expect(throws: Failure.invalid) {
                try ConfigurationProposal.preview(
                    request(zones(id), foreign), in: book, revision: 7, only: id, currentDisplay: screen)
            }
        }
    }

    @Test func cancelledAliasEffectKeepsBinding() throws {
        // Grid already heads saved, so set then clear leaves the options unchanged.
        let book = try editing(makeBook()) { try $0.setTemplate(grid()) }
        let id = book.active
        let rename = #"{"op":"rename","id":"\#(id)","name":"Gamma"}"#
        var expected = book
        try expected.rename(id, to: "Gamma")
        for proposal in try previews(request(zones(id), clear(id), rename), book) {
            #expect(proposal.after == expected)
            #expect(proposal.boundDisplay == screen)
        }
    }
}

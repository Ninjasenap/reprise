import Foundation
import RepriseCore
import Testing

struct ScopedProposalTests {
    private typealias Failure = ConfigurationProposal.Failure

    private func request(_ changes: String, version: Int = 1, revision: Int64 = 7) -> Data {
        Data(#"{"version":\#(version),"revision":\#(revision),"changes":[\#(changes)]}"#.utf8)
    }

    private func rename(_ id: UUID, _ name: String) -> String {
        #"{"op":"rename","id":"\#(id)","name":"\#(name)"}"#
    }

    @Test func snapshotIgnoresUnrelatedProjects() throws {
        var book = try ProjectBook(names: ["Alpha", "Beta", "Gamma"])
        let own = book.projects[1].id, other = book.projects[0].id, removed = book.projects[2].id
        var options = ProjectOptions.empty
        let display = UUID().uuidString
        try options.setTemplate(ZoneTemplate(name: "HiddenGrid", widths: [60, 40], rows: 1), display: display)
        options.resources = try ProjectResources(tabs: ["https://example.test/hidden"], chat: nil, document: nil)
        try book.setOptions(options, for: own)
        let before = try ConfigurationProposal.snapshot(book, revision: 7, only: own)
        let root = try #require(JSONSerialization.jsonObject(with: before) as? [String: Any])
        let items = try #require(root["projects"] as? [[String: String]])
        #expect(items.map { $0["id"] } == [own.uuidString])
        #expect(items.first?["hasResources"] == "true")
        let text = String(decoding: before, as: UTF8.self)
        for hidden in ["Alpha", "Gamma", other.uuidString, removed.uuidString, "HiddenGrid", display, "example.test"] {
            #expect(!text.contains(hidden))
        }
        #expect(root["revision"] as? Int == 7)

        try book.rename(other, to: "Private")
        try book.setLayout(.thirds, for: other)
        try book.select(own)
        try book.remove(removed)
        _ = try book.create("Delta")
        #expect(try ConfigurationProposal.snapshot(book, revision: 7, only: own) == before)

        let single = try ProjectBook(names: ["Solo"])
        #expect(try ConfigurationProposal.snapshot(single, revision: 7, only: single.active)
            == ConfigurationProposal.snapshot(single, revision: 7))
    }

    @Test func previewsEverySupportedEditWithFullBooks() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let own = book.projects[1].id
        let plan = try ConfigurationProposal.preview(request(#"""
        \#(rename(own, "Gamma")),
        {"op":"layout","id":"\#(own)","layout":"thirds"},
        {"op":"clearZones","id":"\#(own)"},
        {"op":"zones","id":"\#(own)","name":"Wide","widths":"60/40","rows":"1"},
        {"op":"preferences","id":"\#(own)","highContrast":"true","previewDelay":"500"},
        {"op":"resources","id":"\#(own)","tabs":"","chat":"https://chatgpt.com/c/\#(UUID())"}
        """#), in: book, revision: 7, only: own)
        #expect(plan.before == book && plan.revision == 7)
        #expect(plan.after.projects.map(\.name) == ["Alpha", "Gamma"])
        #expect(plan.after.active == book.active)
        #expect(plan.after.projects[0] == book.projects[0])
        let edited = plan.after.projects[1]
        #expect(edited.layout == .thirds && edited.options.custom?.name == "Wide")
        #expect(edited.options.highContrast && edited.options.previewDelay == 500)
        #expect(edited.options.resources.hasContent)
    }

    @Test func rejectsAnyOperationOutsideTheScope() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let own = book.projects[0].id, other = book.projects[1].id
        let valid = rename(own, "Gamma")
        let rejected = [
            #"{"op":"create","name":"News"}"#,
            #"{"op":"remove","id":"\#(own)"}"#,
            #"{"op":"select","id":"\#(own)"}"#,
            #"{"op":"rename","name":"Gamma"}"#,
            #"{"op":"rename","id":"invalid","name":"Gamma"}"#,
            #"{"op":"rename","id":"\#(own)","id":"\#(other)","name":"Gamma"}"#,
            #"{"op":"rename","id":"\#(other)","id":"\#(own)","name":"Gamma"}"#,
            #"{"op":"rename","id":"\#(own)","name":"Gamma","extra":"x"}"#,
            rename(UUID(), "Gamma"),
            rename(other, "Delta"),
            "\(valid),\(rename(other, "Delta"))",
            "\(valid),\(rename(other, "Delta")),\(rename(other, "Beta"))",
            // An empty name fails during apply with a book error, so this also proves the preflight.
            "\(rename(own, "")),\(rename(other, "Delta"))"
        ]
        for changes in rejected {
            #expect(throws: Failure.invalid, "\(changes)") {
                try ConfigurationProposal.preview(request(changes), in: book, revision: 7, only: own)
            }
        }
        let unscoped = try ConfigurationProposal.preview(request(rename(other, "Delta")), in: book, revision: 7)
        #expect(unscoped.after.projects.map(\.name) == ["Alpha", "Delta"])
    }

    @Test func keepsStrictEnvelopeRevisionAndSelection() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let own = book.projects[0].id, valid = rename(own, "Gamma")
        let duplicate = Data(#"{"version":1,"version":1,"revision":7,"changes":[\#(valid)]}"#.utf8)
        let reversed = "\(valid),\(rename(own, "Alpha"))"
        let cases: [(Data, Failure)] = [
            (request(valid, version: 2), .invalid), (request(""), .invalid), (duplicate, .invalid),
            (request(valid, revision: 6), .stale), (request(reversed), .unchanged)
        ]
        for (data, failure) in cases {
            #expect(throws: failure) {
                try ConfigurationProposal.preview(data, in: book, revision: 7, only: own)
            }
        }
        let missing = UUID()
        #expect(throws: (any Error).self) {
            try ConfigurationProposal.snapshot(book, revision: 7, only: missing)
        }
        #expect(throws: (any Error).self) {
            try ConfigurationProposal.preview(request(rename(missing, "Gamma")), in: book, revision: 7, only: missing)
        }
        #expect(throws: Failure.invalid) {
            try ConfigurationProposal.snapshot(book, revision: 0, only: own)
        }
    }
}

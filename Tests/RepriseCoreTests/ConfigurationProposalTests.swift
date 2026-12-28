import Foundation
import RepriseCore
import Testing

struct ConfigurationProposalTests {
    private func request(_ changes: String, revision: Int64 = 1) -> Data {
        Data(#"{"version":1,"revision":\#(revision),"changes":[\#(changes)]}"#.utf8)
    }

    private func reject(_ data: Data, in book: ProjectBook, revision: Int64 = 1) {
        #expect(throws: (any Error).self) {
            try ConfigurationProposal.preview(data, in: book, revision: revision)
        }
    }

    @Test func snapshotContainsOnlyOrderedPublicFields() throws {
        var book = try ProjectBook(names: ["Zulu", "Alpha"])
        try book.setLayout(.thirds, for: book.projects[1].id)
        let data = try ConfigurationProposal.snapshot(book, revision: 42)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(root.keys) == ["version", "revision", "projects"])
        #expect(root["version"] as? Int == 1)
        #expect(root["revision"] as? Int == 42)
        let items = try #require(root["projects"] as? [[String: String]])
        #expect(items == book.projects.map { ["id": $0.id.uuidString, "name": $0.name, "layout": $0.layout.rawValue] })
        try book.select(book.projects[1].id)
        #expect(try ConfigurationProposal.snapshot(book, revision: 42) == data)
        reject(data, in: book, revision: 42)
    }

    @Test func previewsAllOperationsWithoutApplyingOrSwitching() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let before = try ConfigurationProposal.snapshot(book, revision: 1)
        let data = request(#"""
        {"op":"create","name":"News","layout":"halves"},
        {"op":"rename","id":"\#(book.active)","name":"A: \"B\" \\ C"},
        {"op":"layout","id":"\#(book.active)","layout":"thirds"},
        {"op":"remove","id":"\#(book.projects[1].id)"},
        {"op":"create","name":"Default"}
        """#)
        let plan = try ConfigurationProposal.preview(data, in: book, revision: 1)
        #expect(plan.before == book && plan.revision == 1)
        #expect(plan.after.active == book.active)
        #expect(plan.after.projects.map(\.name) == [#"A: "B" \ C"#, "News", "Default"])
        #expect(plan.after.projects.map(\.layout) == [.thirds, .halves, .focus])
        #expect(try ConfigurationProposal.snapshot(book, revision: 1) == before)
    }

    @Test func removalOfActiveProjectStaysInThePreview() throws {
        let book = try ProjectBook(names: ["A", "B"])
        let data = request(#"{"op":"remove","id":"\#(book.active)"}"#)
        let plan = try ConfigurationProposal.preview(data, in: book, revision: 1)
        #expect(plan.before.active == book.projects[0].id)
        #expect(plan.after.active == book.projects[1].id)
        #expect(plan.after.projects.count == 1)
    }

    @Test func rejectsInvalidEnvelopesAndAmbiguousJSON() throws {
        let book = try ProjectBook(names: ["A"])
        let change = #"{"op":"create","name":"B"}"#
        for json in [
            "", "{", "[]",
            #"{"version":2,"revision":1,"changes":[\#(change)]}"#,
            #"{"version":true,"revision":1,"changes":[\#(change)]}"#,
            #"{"version":1,"changes":[\#(change)]}"#,
            #"{"version":1,"revision":1,"changes":[\#(change)],"active":null}"#,
            #"{"version":1,"revision":1,"changes":[\#(change)],}"#,
            #"{"version":1,"revision":1,"changes":[\#(change), ]}"#,
            #"{"version":1,"revision":1,"revision":1,"changes":[\#(change)]}"#,
            #"{"version":1,"revision":1.000000000000000001,"changes":[\#(change)]}"#
        ] { reject(Data(json.utf8), in: book) }
        reject(Data([0xff, 0x00]), in: book)
        reject(request(#"{"op":"create","name":"One","\u006eame":"Two"}"#), in: book)
        reject(request(change), in: book, revision: 2)
        reject(request(change, revision: 0), in: book, revision: 0)
        let large: Int64 = 9_007_199_254_740_993
        let valid = try ConfigurationProposal.preview(request(change, revision: large), in: book, revision: large)
        #expect(valid.revision == large)
        reject(request(change, revision: large), in: book, revision: large - 1)
    }

    @Test func rejectsInvalidOperationsWithoutPartialChanges() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let id = book.active
        let valid = #"{"op":"create","name":"Gamma"}"#
        for change in [
            #"{"op":"select","id":"\#(id)"}"#,
            #"{"op":"script","id":"\#(id)"}"#,
            #"{"op":"create","name":"Delta","id":"\#(id)"}"#,
            #"{"op":"create","name":"Delta","layout":null}"#,
            #"{"op":"create","name":"Delta","layout":"grid"}"#,
            #"{"op":"create","name":"alpha"}"#,
            #"{"op":"create","name":"bad\nname"}"#,
            #"{"op":"rename","id":"\#(id)","name":"New","layout":"thirds"}"#,
            #"{"op":"rename","id":"\#(id)","name":" "}"#,
            #"{"op":"rename","id":"\#(UUID())","name":"New"}"#,
            #"{"op":"layout","id":"\#(id)"}"#,
            #"{"op":"layout","id":"\#(id)","layout":"grid"}"#,
            #"{"op":"layout","id":"\#(id)","layout":"focus","name":"New"}"#,
            #"{"op":"layout","id":"\#(UUID())","layout":"focus"}"#,
            #"{"op":"remove","id":"\#(id)","name":"Alpha"}"#,
            #"{"op":"remove","id":"invalid"}"#,
            #"{"op":"remove","id":"\#(UUID())"}"#,
            #"{"op":"remove","id":"\#(id)"},{"op":"rename","id":"\#(id)","name":"New"}"#
        ] { reject(request(valid + "," + change), in: book) }
        #expect(book.projects.map(\.name) == ["Alpha", "Beta"])
        #expect(book.active == id)
    }

    @Test func rejectsEmptyUnchangedAndInvalidCatalogs() throws {
        let book = try ProjectBook(names: ["A"])
        let id = book.active
        reject(request(""), in: book)
        reject(request(#"{"op":"layout","id":"\#(id)","layout":"focus"}"#), in: book)
        reject(request(#"{"op":"rename","id":"\#(id)","name":"B"},{"op":"rename","id":"\#(id)","name":"A"}"#), in: book)
        reject(request(#"{"op":"remove","id":"\#(id)"}"#), in: book)
        let full = try ProjectBook(names: (1...12).map(String.init))
        reject(request(#"{"op":"create","name":"Extra"}"#), in: full)
    }

    @Test func acceptsOnlyBoundedProposals() throws {
        let book = try ProjectBook(names: ["A"])
        let changes = (1...25).map { #"{"op":"rename","id":"\#(book.active)","name":"A\#($0)"}"# }
        var data = request(changes.prefix(24).joined(separator: ","))
        data.append(Data(repeating: 32, count: 16 * 1024 - data.count))
        let plan = try ConfigurationProposal.preview(data, in: book, revision: 1)
        #expect(plan.after.projects[0].name == "A24")
        data.append(32)
        reject(data, in: book)
        reject(request(changes.joined(separator: ",")), in: book)
    }
}

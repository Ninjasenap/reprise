import Foundation
import RepriseCore
import Testing

struct ConfigurationSplitTests {
    private let display = UUID()

    private func preview(_ change: [String: String], in book: ProjectBook) throws -> ProjectBook {
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 1, "revision": 3, "changes": [change]
        ])
        return try ConfigurationProposal.preview(
            data, in: book, revision: 3, only: book.active, currentDisplay: display).after
    }

    private func change(_ op: String, _ book: ProjectBook, _ fields: [String: String]) -> [String: String] {
        ["op": op, "id": book.active.uuidString, "name": "Split", "widths": "26/37/37"]
            .merging(fields) { $1 }
    }

    @Test func scopedOperationsKeepEveryColumnSplit() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let heights = [[100], [60, 40], [25, 25, 50]]
        let raw = "100|60/40|25/25/50"

        let wide = try preview(change("zones", book, ["heights": raw]), in: book).projects[0].options
        let custom = try #require(wide.custom)
        #expect(custom.widths == [26, 37, 37])
        #expect(custom.heights == heights)
        #expect(custom.zoneCount == 6)
        #expect(custom.hasIndependentSplits)
        #expect(wide.saved.first?.heights == heights)

        let screen = try preview(
            change("zones", book, ["heights": raw, "display": "current"]), in: book).projects[0].options
        #expect(screen.custom == nil)
        #expect(screen.byDisplay[display.uuidString]?.heights == heights)

        let saved = try preview(change("saveTemplate", book, ["heights": raw]), in: book).projects[0].options
        #expect(saved.custom == nil && saved.byDisplay.isEmpty)
        #expect(saved.saved.map(\.heights) == [heights])
    }

    @Test(arguments: ["zones", "saveTemplate"])
    func rowsAndHeightsAreMutuallyExclusive(op: String) throws {
        let book = try ProjectBook(names: ["Alpha"])
        let rows = change(op, book, ["rows": "2"])
        let heights = change(op, book, ["heights": "100|60/40|25/25/50"])
        let both = change(op, book, ["rows": "2", "heights": "50/50|50/50|50/50"])
        let neither = change(op, book, [:])
        #expect(ConfigurationSchema.acceptsFields(rows))
        #expect(ConfigurationSchema.acceptsFields(heights))
        #expect(try preview(rows, in: book).projects[0].options.saved.first?.rows == 2)
        for invalid in [both, neither] {
            #expect(!ConfigurationSchema.acceptsFields(invalid))
            #expect(throws: (any Error).self) { try preview(invalid, in: book) }
        }
    }

    @Test func otherOperationsRejectHeights() {
        for operation in ConfigurationSchema.operations where !["zones", "saveTemplate"].contains(operation.op) {
            var fields = Dictionary(uniqueKeysWithValues: operation.required.map { ($0, "x") })
            fields["op"] = operation.op
            fields["heights"] = "100|100"
            #expect(operation.alternatives == nil)
            #expect(!ConfigurationSchema.acceptsFields(fields))
        }
    }

    @Test(arguments: [
        "100;60/40;100", "100|60/40;100",
        "", "100", "100|60/40", "100|60/40|100|100", "100|60/40|", "|60/40|100", "100||100",
        "100|60/30|100", "100|60/50|100", "100|60//40|100", "100|/100|100", "100|100/0|100",
        "100|060/40|100", "100|+60/40|100", "100|-10/110|100", "100|60 / 40|100", "100 |60/40|100",
        "100|60,40|100", "100|60%/40%|100", "100|60.0/40|100", "100|1000|100", "100|６０/40|100",
        "100|60/40|100\n", "100|99999999999999999999|100"
    ])
    func malformedHeightsAreRejected(raw: String) throws {
        let book = try ProjectBook(names: ["Alpha"])
        #expect(ConfigurationProposal.parseHeights(raw, columns: 3) == nil)
        #expect(throws: (any Error).self) {
            try preview(change("zones", book, ["heights": raw]), in: book)
        }
    }

    /// Below the minimum height, seven cells in one column, and thirteen cells in total.
    @Test(arguments: [
        "100|9/91|100", "100|10/10/10/10/10/10/40|100",
        "20/20/20/20/20|25/25/25/25|25/25/25/25"
    ])
    func heightsOutsideLimitsAreRejected(raw: String) throws {
        let book = try ProjectBook(names: ["Alpha"])
        #expect(throws: (any Error).self) {
            try preview(change("zones", book, ["heights": raw]), in: book)
        }
    }

    @Test func canonicalTextRoundTrips() {
        for raw in ["100|100", "100|60/40|25/25/50", "50/50|50/50"] {
            let columns = raw.split(separator: "|").count
            #expect(ConfigurationProposal.parseHeights(raw, columns: columns)
                .map(ConfigurationProposal.heightsText) == raw)
        }
    }

    @Test(arguments: [false, true])
    func discoveryAdvertisesTheAlternativeWithoutChangingLegacyFields(singleProject: Bool) throws {
        let data = try ConfigurationSchema.encoded(singleProject: singleProject)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let settings = try #require(root["alternativeSettings"] as? [[String: Any]])
        #expect(settings.compactMap { $0["field"] as? String } == ["heights"])
        let operations = try #require(root["operations"] as? [[String: Any]])
        let splits = operations.filter { $0["alternatives"] as? [String: String] == ["rows": "heights"] }
        #expect(splits.compactMap { $0["op"] as? String } == ["zones", "saveTemplate"])
        #expect(splits.allSatisfy { ($0["required"] as? [String])?.contains("rows") == true })
    }
}

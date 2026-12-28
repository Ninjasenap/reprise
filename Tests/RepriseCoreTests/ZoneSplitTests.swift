import CoreGraphics
import Foundation
import RepriseCore
import Testing

@Suite struct ZoneSplitTests {
    private static let sampleHeights = [[30, 70], [100], [20, 30, 50]]

    private func sample() throws -> ZoneTemplate {
        try ZoneTemplate(name: "Arbete", widths: [26, 37, 37], heights: Self.sampleHeights)
    }

    private func storedObject(_ template: ZoneTemplate) throws -> [String: Any] {
        let data = try JSONEncoder().encode(template)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func decode(_ object: [String: Any]) throws -> ZoneTemplate {
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(ZoneTemplate.self, from: data)
    }

    // MARK: - Preview import

    @Test func fullPreviewImportsCanonicalProposalAndRejectsTampering() throws {
        let project = UUID()
        let template = try sample()
        let heights = ConfigurationProposal.heightsText(Self.sampleHeights)
        let otherHeights = ConfigurationProposal.heightsText([[40, 60], [100], [20, 30, 50]])
        let missingColumn = ConfigurationProposal.heightsText([[30, 70], [100]])
        let field = #""heights":"\#(heights)""#

        func extract(_ data: Data, id: UUID? = nil, revision: Int64 = 9,
                     width: CGFloat = 5120, height: CGFloat = 1440) -> Data? {
            LayoutPreview.proposal(from: data, project: id ?? project, revision: revision,
                                   width: width, height: height)
        }

        let modes = [(current: false, save: false), (current: true, save: false), (current: false, save: true)]
        for mode in modes {
            let preview = try #require(LayoutPreview(project: project, revision: 9, template: template,
                                                     width: 5120, height: 1440,
                                                     currentDisplay: mode.current, saveOnly: mode.save))
            let data = try preview.encoded()
            let expected = try preview.proposalData()
            #expect(extract(data) == expected)

            // Wrong scope or dimensions.
            #expect(extract(data, id: UUID()) == nil)
            #expect(extract(data, revision: 10) == nil)
            #expect(extract(data, width: 5119) == nil)
            #expect(extract(data, height: 1439) == nil)

            let text = String(decoding: data, as: UTF8.self)
            let edits: [(old: String, new: String)] = [
                // Geometry.
                (#""x":0,"#, #""x":1,"#),
                (#""index":1,"#, #""index":9,"#),
                // Other valid heights, both fields, rows only, neither field.
                (field, #""heights":"\#(otherHeights)""#),
                (field, field + #","rows":"1""#),
                (field, #""rows":"1""#),
                (field + ",", ""),
                // Malformed proposals.
                (field, #""heights":"""#),
                (field, #""heights":"\#(missingColumn)""#),
                (field, #""heights":[[30,70],[100],[20,30,50]]"#),
                (#""changes":["#, #""changes":[{},"#)
            ]
            for edit in edits {
                // Ensure that each case really alters the envelope.
                try #require(text.contains(edit.old))
                let tampered = text.replacingOccurrences(of: edit.old, with: edit.new)
                #expect(extract(Data(tampered.utf8)) == nil, "\(edit.old) -> \(edit.new)")
            }
        }
    }

    // MARK: - Shape and geometry

    @Test func sampleHasLevelOrderAndExactNegativeOriginFrames() throws {
        let template = try sample()
        #expect(template.heights == Self.sampleHeights)
        #expect(template.rows == 3)
        #expect(template.zoneCount == 6)
        #expect(template.columnIndices == [0, 1, 2, 0, 2, 2])
        #expect(template.hasIndependentSplits)
        #expect(template.heightText == "30/70;100;20/30/50")

        let screen = CGRect(x: -1000, y: -500, width: 1000, height: 1000)
        #expect(template.frames(in: screen) == [
            CGRect(x: -1000, y: 200, width: 260, height: 300),
            CGRect(x: -740, y: -500, width: 370, height: 1000),
            CGRect(x: -370, y: 300, width: 370, height: 200),
            CGRect(x: -1000, y: -500, width: 260, height: 700),
            CGRect(x: -370, y: 0, width: 370, height: 300),
            CGRect(x: -370, y: -500, width: 370, height: 500),
        ])
    }

    @Test func rightAndUpperZonesOwnSharedEdges() throws {
        let template = try sample()
        let screen = CGRect(x: -1000, y: -500, width: 1000, height: 1000)
        let frames = template.frames(in: screen)
        try #require(frames.count == 6)

        #expect(template.target(at: CGPoint(x: -1000, y: 200), in: screen) == frames[0])
        #expect(template.target(at: CGPoint(x: -740, y: 200), in: screen) == frames[1])
        #expect(template.target(at: CGPoint(x: -370, y: 300), in: screen) == frames[2])
        #expect(template.target(at: CGPoint(x: -1000, y: -500), in: screen) == frames[3])
        #expect(template.target(at: CGPoint(x: -370, y: 0), in: screen) == frames[4])
        #expect(template.target(at: CGPoint(x: -370, y: -1), in: screen) == frames[5])
        #expect(template.target(at: CGPoint(x: 0, y: 0), in: screen) == nil)
        #expect(template.target(at: CGPoint(x: -500, y: 500), in: screen) == nil)
    }

    @Test func fractionalFrameIsCoveredWithoutGapsOrOverlaps() throws {
        let template = try sample()
        // Binary fractions keep the edge comparisons exact.
        let screen = CGRect(x: -1511.5, y: 33.25, width: 1511.5, height: 948.75)
        let zones = Array(zip(template.columnIndices, template.frames(in: screen)))
        try #require(zones.count == template.zoneCount)

        var left = screen.minX
        for column in template.widths.indices {
            let cells = zones.filter { $0.0 == column }.map { $0.1 }
            let first = try #require(cells.first)
            var top = screen.maxY
            for cell in cells {
                #expect(cell.minX == left)
                #expect(cell.maxX == first.maxX)
                #expect(cell.maxY == top)
                #expect(cell.height > 0)
                top = cell.minY
            }
            #expect(top == screen.minY)
            left = first.maxX
        }
        #expect(left == screen.maxX)
    }

    @Test func uniformHalvesUseExactFractionalMidpoint() throws {
        let template = try ZoneTemplate(name: "Halvor", widths: [50, 50], rows: 2)
        let screen = CGRect(x: 0.5, y: 10.25, width: 1001, height: 701.25)
        let frames = template.frames(in: screen)
        try #require(frames.count == 4)
        #expect(frames[0].minY == screen.midY)
        #expect(frames[1].minY == screen.midY)
        #expect(frames[2].maxY == screen.midY)
        #expect(frames[3].maxY == screen.midY)
    }

    // MARK: - Limits

    @Test func twelveZoneExtremesAreAccepted() throws {
        let six = [10, 10, 20, 20, 20, 20]
        let tall = [20, 16, 16, 16, 16, 16]
        let wideGrid = try ZoneTemplate(
            name: "Bred", widths: six, heights: Array(repeating: [50, 50], count: 6))
        let tallGrid = try ZoneTemplate(name: "Hög", widths: [50, 50], heights: [tall, tall])
        let uneven = try ZoneTemplate(
            name: "Ojämn", widths: six,
            heights: [[10, 10, 10, 10, 10, 50], [30, 70], [100], [100], [100], [100]])

        #expect(!wideGrid.hasIndependentSplits)
        #expect(tallGrid.hasIndependentSplits)
        #expect(tallGrid.columnIndices == [0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1])
        #expect(uneven.rows == ZoneTemplate.maximumSplits)
        #expect(uneven.columnIndices == [0, 1, 2, 3, 4, 5, 0, 1, 0, 0, 0, 0])

        let screen = CGRect(x: 0, y: 0, width: 1200, height: 1000)
        for template in [wideGrid, tallGrid, uneven] {
            #expect(template.zoneCount == ZoneTemplate.maximumZones)
            #expect(template.frames(in: screen).count == ZoneTemplate.maximumZones)
            #expect(ZoneTemplate.parseHeights(
                template.heightText, columns: template.widths.count) == template.heights)
        }
    }

    @Test(arguments: [
        [],
        [[100]],
        [[100], [100], [100]],
        [[], [100]],
        [[9, 91], [100]],
        [[50, 49], [100]],
        [[50, 51], [100]],
        [[0, 100], [100]],
        [[-10, 110], [100]],
        [[Int.max, 1], [100]],
        [[Int.max, Int.max], [100]],
        [[Int.min, 100], [100]],
        [[10, 10, 10, 10, 10, 10, 40], [100]],
    ] as [[[Int]]])
    func invalidHeightsAreRejected(_ heights: [[Int]]) {
        #expect(throws: ZoneTemplate.Failure.invalidHeights) {
            _ = try ZoneTemplate(name: "Fel", widths: [50, 50], heights: heights)
        }
    }

    @Test func thirteenZonesAreRejected() {
        let tall = [20, 16, 16, 16, 16, 16]
        #expect(throws: ZoneTemplate.Failure.invalidHeights) {
            _ = try ZoneTemplate(name: "Fel", widths: [30, 40, 30], heights: [tall, tall, [100]])
        }
    }

    // MARK: - Compact text

    @Test(arguments: [
        "30/70;100;20/30/50",
        "30/70|100|20/30/50",
        "30,70;100;20,30,50",
        "30 / 70 ; 100 ; 20 / 30 / 50",
        "30 , 70 | 100 | 20 , 30 , 50",
    ])
    func validHeightTextIsParsed(_ text: String) {
        #expect(ZoneTemplate.parseHeights(text, columns: 3) == Self.sampleHeights)
    }

    @Test(arguments: [
        "", "30/70", "30/70;", ";30/70", "30/70;100;", "30/70;100;100",
        "30//70;100", "/30/70;100", "3 0/70;100", "030/70;100", "+30/70;100",
        "-30/130;100", "30.0/70;100", "30/60;100", "5/95;100", "100/0;100",
        "20/30,50;100", "10/10/10/10/10/10/40;100",
        "9223372036854775808/70;100",
        "30/70;\t100", "30/70;100\n", "30/70\u{0};100",
        "30\u{A0}/70;100", "30\u{301}/70;100", "\u{663}\u{660}/70;100",
        "\u{FF13}\u{FF10}/70;100", "30/70\u{37E}100",
    ])
    func unsafeHeightTextIsRejected(_ text: String) {
        #expect(ZoneTemplate.parseHeights(text, columns: 2) == nil)
    }

    @Test func mixedSeparatorsAndInvalidColumnCountsAreRejected() {
        #expect(ZoneTemplate.parseHeights("30/70;100|100", columns: 3) == nil)
        #expect(ZoneTemplate.parseHeights("30/70|100;100", columns: 3) == nil)
        for columns in [Int.min, -1, 0, 1, 7, Int.max] {
            #expect(ZoneTemplate.parseHeights("100", columns: columns) == nil)
        }
    }

    // MARK: - Storage

    @Test func legacyJSONRoundTripsWithoutHeights() throws {
        let json = Data(#"{"name":"Arbete","widths":[60,40],"rows":2}"#.utf8)
        let template = try JSONDecoder().decode(ZoneTemplate.self, from: json)
        #expect(try template == ZoneTemplate(name: "Arbete", widths: [60, 40], rows: 2))
        #expect(template.heights == [[50, 50], [50, 50]])

        let object = try storedObject(template)
        #expect(Set(object.keys) == ["name", "widths", "rows"])
        #expect(try decode(object) == template)
    }

    @Test func equivalentHeightsCanonicalizeToUniform() throws {
        for (rows, column) in [(1, [100]), (2, [50, 50])] {
            let explicit = try ZoneTemplate(
                name: "Lika", widths: [60, 40], heights: [column, column])
            let uniform = try ZoneTemplate(name: "Lika", widths: [60, 40], rows: rows)
            #expect(explicit == uniform)
            #expect(!explicit.hasIndependentSplits)
            #expect(try storedObject(explicit)["heights"] == nil)
        }
    }

    @Test func independentHeightsStoreMaximumRows() throws {
        let template = try sample()
        var object = try storedObject(template)
        #expect(object["rows"] as? Int == 3)
        #expect(object["heights"] as? [[Int]] == Self.sampleHeights)
        #expect(try decode(object) == template)

        object["rows"] = 2
        #expect(throws: ZoneTemplate.Failure.invalidRows) { _ = try decode(object) }
        object["rows"] = 3
        object["heights"] = NSNull()
        #expect(throws: DecodingError.self) { _ = try decode(object) }
    }

    @Test func presetsRoundTripAndRejectConflictingStorage() throws {
        let preset = ZoneTemplate.preset(.focus)
        #expect(preset.heights == [[100], [100], [100]])
        #expect(!preset.hasIndependentSplits)
        let stored = try storedObject(preset)
        #expect(stored["heights"] == nil)
        #expect(try decode(stored) == preset)

        var wrongRows = stored
        wrongRows["rows"] = 2
        #expect(throws: ZoneTemplate.Failure.invalidPreset) { _ = try decode(wrongRows) }

        var withHeights = stored
        withHeights["heights"] = [[100], [100], [100]]
        #expect(throws: ZoneTemplate.Failure.invalidPreset) { _ = try decode(withHeights) }

        // Conflicting rows must not make a preset with heights acceptable.
        withHeights["rows"] = 2
        #expect(throws: (any Error).self) { _ = try decode(withHeights) }

        var withNull = stored
        withNull["heights"] = NSNull()
        #expect(throws: DecodingError.self) { _ = try decode(withNull) }
    }
}

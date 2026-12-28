import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@Suite struct ZoneOrderTests {
    private static let usable = CGRect(x: 40, y: 60, width: 1200, height: 800)
    private static let layoutName = "Hemlig layout"

    private func grid(columns: Int, rows: Int) throws -> ZoneTemplate {
        var widths = Array(repeating: 100 / columns, count: columns)
        widths[columns - 1] += 100 % columns
        return try ZoneTemplate(name: Self.layoutName, widths: widths, rows: rows)
    }

    /// Compare with Desktop's previous frame-based order and truncated zip.
    private func expectLegacyOrder(_ template: ZoneTemplate) throws {
        let zones = template.frames(in: Self.usable)
        let order = ZoneOrder(template: template)
        let legacy = zones.count == 3 ? [1, 0, 2] : Array(zones.indices)
        try #require(order.indices == legacy)
        for eligible in 0...(zones.count + 2) {
            let previous = zip(0..<eligible, legacy).map { zones[$1] }
            let assigned = order.assignedCount(eligible: eligible)
            #expect(assigned == previous.count)
            #expect(order.indices.prefix(assigned).map { zones[$0] } == previous)
        }
    }

    @Test(arguments: ZoneTemplate.columnRange, ZoneTemplate.rowRange)
    func everySupportedGrid(columns: Int, rows: Int) throws {
        let template = try grid(columns: columns, rows: rows)
        try expectLegacyOrder(template)
        let order = ZoneOrder(template: template)
        #expect(order.indices.count == columns * rows)
        #expect(!order.guidance.contains(Self.layoutName))
        #expect(order.assignedCount(eligible: .min) == 0)
        #expect(order.assignedCount(eligible: .max) == columns * rows)
    }

    @Test(arguments: ZoneLayout.allCases)
    func everyPreset(_ preset: ZoneLayout) throws {
        try expectLegacyOrder(.preset(preset))
    }

    @Test func threeZonesStartInTheMiddle() throws {
        let custom = try ZoneTemplate(name: Self.layoutName, widths: [20, 50, 30], rows: 1)
        for template in [custom, ZoneTemplate.preset(.thirds)] {
            let zones = template.frames(in: Self.usable)
            try #require(zones.count == 3)
            let order = ZoneOrder(template: template)
            #expect(order.indices == [1, 0, 2])

            let leftToRight = zones.sorted { $0.minX < $1.minX }
            let arranged = order.indices.map { zones[$0] }
            #expect(arranged == [leftToRight[1], leftToRight[0], leftToRight[2]])
        }
    }

    @Test func twoRowsOfThreeStayRowMajor() throws {
        let template = try grid(columns: 3, rows: 2)
        let zones = template.frames(in: Self.usable)
        let order = ZoneOrder(template: template)
        try #require(zones.count == 6)
        try #require(order.indices == [0, 1, 2, 3, 4, 5])

        #expect(zones[0].minY > zones[3].minY)
        #expect(zones.prefix(3).map(\.minX) == zones.suffix(3).map(\.minX))
        #expect(zones.prefix(3).map(\.minX) == zones.prefix(3).map(\.minX).sorted())
    }

    @Test func guidanceUsesOneBasedZones() throws {
        #expect(
            ZoneOrder(template: try grid(columns: 2, rows: 1)).guidance
                == "Fönstren placeras i zon 1 och 2, senast använda först. Övriga fönster ligger kvar."
        )
        #expect(
            ZoneOrder(template: try grid(columns: 3, rows: 1)).guidance
                == "Fönstren placeras i zon 2, 1 och 3, senast använda först. Övriga fönster ligger kvar."
        )
        #expect(
            ZoneOrder(template: try grid(columns: 6, rows: 2)).guidance
                == "Zon 1 till 12, rad för rad. Senast använda fönster först. Övriga fönster ligger kvar."
        )
    }

    @Test func resultReportsAssignedAndSurplus() throws {
        let order = ZoneOrder(template: try grid(columns: 3, rows: 1))
        #expect(order.result(eligible: 0) == "Inga fönster placerades.")
        #expect(order.result(eligible: 1) == "1 fönster placerades.")
        #expect(order.result(eligible: 3) == "3 fönster placerades.")
        #expect(order.result(eligible: 4) == "3 fönster placerades. 1 fönster ligger kvar.")
        #expect(order.result(eligible: 8) == "3 fönster placerades. 5 fönster ligger kvar.")
    }

    @Test func maximumGridSurplus() throws {
        let order = ZoneOrder(template: try grid(columns: 6, rows: 2))
        #expect(order.result(eligible: .min) == "Inga fönster placerades.")
        #expect(order.result(eligible: .max) == "12 fönster placerades. \(Int.max - 12) fönster ligger kvar.")
    }
}

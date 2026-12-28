import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct KompassZoneTests {
    @Test func displayOverrideUsesTopRowFirstAndAvoidsWindowData() throws {
        var book = try ProjectBook(names: ["Studio"])
        let screen = "00000000-0000-0000-0000-000000000001"
        var options = ProjectOptions.empty
        options.custom = try ZoneTemplate(name: "Plan", widths: [26, 37, 37], rows: 1)
        options.byDisplay[screen] = try ZoneTemplate(name: "Grid", widths: [50, 10, 10, 10, 10, 10], rows: 2)
        try book.setOptions(options, for: book.active)
        var item = DialItem(project: book.projects[0], apps: ["Example"], snapshot: true)
        let normal = KompassView(item: item)
        #expect(normal.zoneDescription == "Plan. 1 rad med zon 1 till 3. 26 procent, 37 procent, 37 procent.")
        item.display = screen
        let grid = KompassView(item: item)
        let shares = "50 procent, 10 procent, 10 procent, 10 procent, 10 procent, 10 procent."
        let expected = "Grid. 2 rader. Överst zon 1 till 6, nederst zon 7 till 12. " + shares
        #expect(grid.zoneDescription == expected)
    }

    @Test func thirdsAreExactAndSnapshotCountsDescribeLinks() throws {
        var book = try ProjectBook(names: ["Studio"])
        try book.setLayout(.thirds, for: book.active)
        let project = book.projects[0]
        let counts = ["Inga kopplingar", "1 koppling", "2 kopplingar"]
        for (number, title) in counts.enumerated() {
            let item = DialItem(project: project, apps: Array(repeating: "Sample", count: number), snapshot: true)
            #expect(item.countLabel == title)
            let detail = KompassView(item: item).zoneDescription
            #expect(detail.contains("Tre lika breda kolumner"))
            #expect(!detail.contains("procent"))
        }
        #expect(DialItem(project: project, apps: ["Sample"]).countLabel == "1 fönster")
    }
}

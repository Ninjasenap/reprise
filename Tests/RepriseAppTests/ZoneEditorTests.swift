import CoreGraphics
@testable import RepriseApp
import RepriseCore
import Testing

@MainActor
struct ZoneEditorTests {
    private func draft(_ layout: ZoneLayout = .focus) -> ZoneEditor.Draft {
        ZoneEditor.Draft(initial: .preset(layout), displayName: "Skärm", displayOnly: true)
    }

    @Test func movingOneDividerOnlyRedistributesItsTwoColumns() {
        let model = draft()
        model.moveDivider(after: 0, x: 45, width: 100)
        #expect(model.widths == [45, 25, 30])
        model.moveDivider(after: 1, x: 406, width: 500.5)
        #expect(model.widths == [45, 36, 19])
        model.moveDivider(after: 1, x: -420, width: 500.5)
        #expect(model.widths == [45, 10, 45])
        model.moveDivider(after: 1, x: 1000, width: 500.5)
        #expect(model.widths == [45, 45, 10])
    }

    @Test func keyboardControlsMatchTheVisualBoundariesIncludingTheLastColumn() {
        let keyboard = draft()
        let drag = draft()
        keyboard.setWidth(44, at: 1)
        drag.moveDivider(after: 1, x: 74, width: 100)
        #expect(keyboard.widths == drag.widths)
        keyboard.setWidth(52, at: 2)
        drag.moveDivider(after: 1, x: 48, width: 100)
        #expect(keyboard.widths == drag.widths)
        #expect(keyboard.widths == [30, 18, 52])
        keyboard.setWidth(.max, at: 2)
        #expect(keyboard.widths == [30, 10, 60])
        keyboard.setWidth(.min, at: 0)
        #expect(keyboard.widths == [10, 30, 60])
    }

    @Test func evenDistributionKeepsEveryValidGridEditable() throws {
        let model = draft()
        for columns in 2...6 {
            model.distribute(columns)
            #expect(model.widths.count == columns)
            let highest = try #require(model.widths.max())
            let lowest = try #require(model.widths.min())
            #expect(highest - lowest <= 1)
            for column in 0..<columns {
                for percent in [10, 99, 40] {
                    model.setWidth(percent, at: column)
                    #expect(model.widths.min() ?? 0 >= ZoneTemplate.minimumWidth)
                    #expect(model.widths.reduce(0, +) == 100)
                    #expect(model.template != nil)
                }
            }
        }
        model.rows = 2
        #expect(model.template?.rows == 2)
    }

    @Test func ignoresInvalidOrObsoleteControlEvents() {
        let model = draft(.halves)
        model.distribute(1)
        model.distribute(7)
        model.setWidth(90, at: 2)
        for column in [-1, 1, 7] { model.moveDivider(after: column, x: 70, width: 100) }
        model.moveDivider(after: 0, x: 90, width: 0)
        model.moveDivider(after: 0, x: .nan, width: 100)
        model.moveDivider(after: 0, x: 20, width: .infinity)
        #expect(model.template == .preset(.halves))
    }

    @Test func saveRequiresAValidTemplateAndDisplayScope() {
        let model = draft(.thirds)
        #expect(model.template == .preset(.thirds))
        #expect(model.displayOnly)
        model.name = " "
        #expect(model.template == nil)
        model.name = String(repeating: "a\u{301}\u{301}", count: 26)
        #expect(model.template == nil)
        model.name = "  Fokusgruppen  "
        #expect(model.template?.name == "Fokusgruppen")
        #expect(model.template?.presetLayout == nil)
        for missing in [nil, "", "  "] as [String?] {
            let shared = ZoneEditor.Draft(initial: .preset(.focus), displayName: missing, displayOnly: true)
            #expect(!shared.displayOnly)
            #expect(shared.displayName == nil)
        }
    }
}

extension ZoneEditorTests {
    @Test func acceptsCompletePercentageListsAndKeepsPartialEditsUnsaved() {
        let model = draft()
        model.percentages = "26 %, 37 %, 37 %"
        #expect(model.widths == [26, 37, 37])
        #expect(model.template?.widths == model.widths)
        model.percentages = "26%, 37%, 37"
        #expect(model.template == nil)
        #expect(model.widths == [26, 37, 37])
        model.restorePercentages()
        #expect(model.percentages == "26/37/37")
    }

    @Test func typedPercentagesRequireCompleteValidInput() throws {
        let model = draft(.halves)
        model.percentages = "26/37/37"
        let chosen = try #require(model.template)
        #expect(chosen.widths == [26,37,37])
        #expect(chosen.name == "26/37/37")
        #expect(chosen.frames(in: CGRect(x: 0, y: 0, width: 5120, height: 1440)).map(\.width) == [1331,1895,1894])
        model.name = "Läsning"
        model.percentages = "26/37/38"
        #expect(model.template == nil)
        #expect(model.widths == chosen.widths)
        model.restorePercentages()
        #expect(model.percentages == "26/37/37")
        model.percentages = "35, 65"
        #expect(model.template?.widths == [35, 65])
        #expect(model.template?.name == "Läsning")
    }
}

import AppKit
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite struct ZoneSplitWorkflowTests {
    private let split = [[30, 70], [100], [20, 30, 50]]
    /// Editor text uses semicolons between columns.
    private let text = "30/70;100;20/30/50"
    /// Configuration proposals always use pipes between columns.
    private let wireText = "30/70|100|20/30/50"

    private func template() throws -> ZoneTemplate {
        try ZoneTemplate(name: "ZoneSplit Synt", widths: [30, 30, 40], heights: split)
    }

    /// Twelve zones in the narrowest and shortest permitted shapes.
    private func extremes() throws -> [ZoneTemplate] {
        let tall = [10, 10, 10, 10, 10, 50]
        return [
            try ZoneTemplate(name: "ZoneSplit Hög", widths: [10, 90], heights: [tall, tall]),
            try ZoneTemplate(name: "ZoneSplit Bred", widths: tall,
                             heights: Array(repeating: [10, 90], count: 6))
        ]
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZoneSplit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: url) }
        try body(url)
    }

    @Test func zoneSplitLabelsFollowZoneOrder() throws {
        #expect(AppDelegate.zoneLabels(for: try template()) == [
            "Vänster · zon 1 av 2 uppifrån · 30 %",
            "Mitten · hela höjden · 100 %",
            "Höger · zon 1 av 3 uppifrån · 20 %",
            "Vänster · zon 2 av 2 uppifrån · 70 %",
            "Höger · zon 2 av 3 uppifrån · 30 %",
            "Höger · zon 3 av 3 uppifrån · 50 %"
        ])
    }

    @Test func zoneSplitOrderFollowsZoneNumbers() throws {
        // Three zones in two columns must not use the middle-first order of three full-height columns.
        let three = try ZoneTemplate(name: "ZoneSplit Tre", widths: [50, 50], heights: [[50, 50], [100]])
        #expect(ZoneOrder(template: three).indices == [0, 1, 2])
        #expect(ZoneOrder(template: try template()).indices == [0, 1, 2, 3, 4, 5])
    }

    @Test func zoneSplitRenameKeepsRowsAndHeights() throws {
        let cases: [(initial: ZoneTemplate, rows: Int)] = [
            (try ZoneTemplate(name: "ZoneSplit En rad", widths: [30, 30, 40], rows: 1), 1),
            (try ZoneTemplate(name: "ZoneSplit Två rader", widths: [30, 30, 40], rows: 2), 2),
            (try template(), 0)
        ]
        for (initial, rows) in cases {
            let draft = ZoneEditor.Draft(initial: initial, displayName: nil, displayOnly: false, saved: [initial])
            #expect(draft.rows == rows && draft.heightInput == initial.heightText)
            draft.name = "ZoneSplit Nytt namn"
            let renamed = try #require(draft.template)
            #expect(renamed.name == "ZoneSplit Nytt namn")
            #expect(renamed.widths == initial.widths && renamed.heights == initial.heights)
            #expect(renamed.hasIndependentSplits == initial.hasIndependentSplits)
            #expect(draft.rows == rows && draft.heightInput == initial.heightText)
        }
    }

    @Test func zoneSplitDraftPreservesAndValidates() {
        let model = ZoneEditor.Draft(initial: .preset(.focus), displayName: "Skärm", displayOnly: true)
        model.name = "ZoneSplit Ett"
        model.rows = 0
        model.heightText = text
        #expect(model.template?.heights == split)
        model.name = "ZoneSplit Två"
        model.moveDivider(after: 0, x: 45, width: 100)
        #expect(model.widths == [45, 25, 30])
        #expect(model.rows == 0 && model.heightText == text && model.template?.heights == split)
        for bad in ["", "30/70;100", "30/60;100;100", "5/95;100;100", "a;100;100"] {
            model.heightText = bad
            #expect(model.template == nil)
        }
    }

    @Test func zoneSplitHorizontalDividerIsProportionalAndReversible() throws {
        let model = ZoneEditor.Draft(initial: try template(), displayName: nil, displayOnly: false)
        // The pointer is measured from the top, so 60 of 200 points puts the cut at 30 %.
        model.moveHorizontalDivider(column: 2, after: 0, y: 60, height: 200)
        #expect(model.template?.heights == [[30, 70], [100], [30, 20, 50]])
        // A lower divider includes the rows above it in its position.
        model.moveHorizontalDivider(column: 2, after: 1, y: 140, height: 200)
        #expect(model.template?.heights == [[30, 70], [100], [30, 40, 30]])
        #expect(model.template?.widths == [30, 30, 40])

        model.moveHorizontalDivider(column: 2, after: 1, y: 100, height: 200)
        model.moveHorizontalDivider(column: 2, after: 0, y: 40, height: 200)
        #expect(model.template?.heights == split)
        #expect(model.template?.widths == [30, 30, 40])
        #expect(model.rows == 0)
    }

    @Test func zoneSplitHorizontalDividerPreviewLeavesTypedTextUntilRelease() throws {
        let model = ZoneEditor.Draft(initial: try template(), displayName: nil, displayOnly: false)
        let typed = "30 / 70 | 100 | 20 / 30 / 50"
        model.heightText = typed

        // The same relative position gives the same preview at any height.
        let preview = try #require(model.movingHorizontalDivider(column: 2, after: 0, y: 60, height: 200))
        let scaled = try #require(model.movingHorizontalDivider(column: 2, after: 0, y: 30, height: 100))
        #expect(preview.heights == [[30, 70], [100], [30, 20, 50]])
        #expect(scaled.heights == preview.heights)
        // A cancelled drag only previews, so the typed text stays exact.
        #expect(model.heightText == typed)

        // Releasing at the original position keeps the typed text.
        model.moveHorizontalDivider(column: 2, after: 0, y: 40, height: 200)
        #expect(model.heightText == typed)

        // Releasing at a new position commits exactly what was previewed.
        model.moveHorizontalDivider(column: 2, after: 0, y: 60, height: 200)
        #expect(model.heightText == preview.heightText)
        #expect(model.template?.heights == preview.heights)
    }

    @Test func zoneSplitHorizontalDividerClampsAdjacentRows() throws {
        let model = ZoneEditor.Draft(initial: try template(), displayName: nil, displayOnly: false)
        let minimum = ZoneTemplate.minimumHeight
        #expect(minimum == 10)
        model.moveHorizontalDivider(column: 0, after: 0, y: -50, height: 100)
        #expect(model.template?.heights == [[minimum, 90], [100], [20, 30, 50]])
        model.moveHorizontalDivider(column: 0, after: 0, y: 500, height: 100)
        #expect(model.template?.heights == [[90, minimum], [100], [20, 30, 50]])
        // The first row stays at 20 % while the divider below it reaches both limits.
        model.moveHorizontalDivider(column: 2, after: 1, y: 0, height: 100)
        #expect(model.template?.heights == [[90, minimum], [100], [20, minimum, 70]])
        model.moveHorizontalDivider(column: 2, after: 1, y: 100, height: 100)
        #expect(model.template?.heights == [[90, minimum], [100], [20, 70, minimum]])
        #expect(model.template?.widths == [30, 30, 40])
    }

    @Test func zoneSplitHorizontalDividerIgnoresInvalidInput() throws {
        let model = ZoneEditor.Draft(initial: try template(), displayName: nil, displayOnly: false)
        model.heightText = text

        let geometry: [(y: CGFloat, height: CGFloat)] = [
            (.nan, 100), (.infinity, 100), (-.infinity, 100),
            (50, .nan), (50, .infinity), (50, 0), (50, -100)
        ]
        for item in geometry {
            model.moveHorizontalDivider(column: 0, after: 0, y: item.y, height: item.height)
            #expect(model.heightText == text && model.template?.heights == split)
        }

        // Column 1 has a single row, and the last row has no divider below it.
        let indexes: [(column: Int, row: Int)] = [
            (-1, 0), (3, 0), (Int.min, 0), (Int.max, 0),
            (0, -1), (0, 1), (0, Int.min), (0, Int.max),
            (1, 0), (2, 2), (Int.max, Int.max)
        ]
        for item in indexes {
            model.moveHorizontalDivider(column: item.column, after: item.row, y: 50, height: 100)
            #expect(model.heightText == text && model.template?.heights == split)
        }

        // Equal rows do not use the custom heights.
        model.rows = 2
        let equalHeights = model.template?.heights
        model.moveHorizontalDivider(column: 0, after: 0, y: 50, height: 100)
        #expect(model.rows == 2 && model.heightText == text)
        #expect(model.template?.heights == equalHeights)
        model.rows = 0

        // Invalid text and a stale column count both stay as typed.
        for bad in ["", "30/70;100", "30/60;100;100", "a;100;100"] {
            model.heightText = bad
            model.moveHorizontalDivider(column: 0, after: 0, y: 50, height: 100)
            #expect(model.heightText == bad && model.template == nil)
        }
        model.heightText = text

        model.percentages = "30/30"
        #expect(!model.percentagesAreValid)
        model.moveHorizontalDivider(column: 0, after: 0, y: 50, height: 100)
        #expect(model.percentages == "30/30" && !model.percentagesAreValid)
        #expect(model.heightText == text && model.template == nil)
        model.restorePercentages()
        #expect(model.template?.heights == split && model.template?.widths == [30, 30, 40])
    }

    @Test func zoneSplitModeRoundTripKeepsDraft() throws {
        let model = ZoneEditor.Draft(initial: .preset(.focus), displayName: nil, displayOnly: false)
        model.name = "ZoneSplit Synt"
        model.rows = 2
        model.rows = 0
        #expect(model.heightText == "50/50;50/50;50/50")

        for draft in [text, "30/60;100;100", "30/70|100;100", ""] {
            model.heightText = draft
            for rows in ZoneTemplate.rowRange {
                model.rows = rows
                #expect(model.template != nil)
                model.rows = 0
                #expect(model.heightText == draft)
                #expect(model.heightsAreValid == (draft == text))
                #expect((model.template != nil) == (draft == text))
            }
        }

        let initial = try template()
        let opened = ZoneEditor.Draft(initial: initial, displayName: nil, displayOnly: false)
        opened.rows = 1
        opened.rows = 0
        #expect(opened.heightText == initial.heightText)
        #expect(opened.template?.heights == split)
    }

    @Test func zoneSplitWarningsMatchInput() {
        let model = ZoneEditor.Draft(initial: .preset(.focus), displayName: nil, displayOnly: false)
        model.rows = 0
        for (draft, prefix) in [
            ("30/60|100|100", "Minst"), ("30/60;100;100", "Minst"),
            ("30/70|100;100", "Ange"), ("100;100", "Ange"),
            (String(repeating: ";", count: 257), "För många tecken")
        ] {
            model.heightText = draft
            #expect(model.heightWarning?.hasPrefix(prefix) == true)
        }
    }

    @Test func zoneSplitKeysSkipGapsAndWrap() throws {
        let value = try template()
        func press(_ codes: [UInt16], _ layout: ZoneTemplate) throws -> [ZonePickerKeys.Result] {
            var keys = try #require(ZonePickerKeys(template: layout))
            return codes.map { keys.key($0, modifiers: [], isRepeat: false) }
        }
        // 4, right, left: the full middle column, then back to the 70% bottom-left zone.
        #expect(try press([21, 124, 123], value) == [.preview(3), .preview(1), .preview(3)])
        // 4, left, right: wraps to the 50% bottom-right zone and back.
        #expect(try press([21, 123, 124], value) == [.preview(3), .preview(5), .preview(3)])
        // 3, left, right: the full column, then the uppermost of two equal halves.
        let halves = try ZoneTemplate(name: "ZoneSplit Halva", widths: [50, 50], heights: [[100], [50, 50]])
        #expect(try press([20, 123, 124], halves) == [.preview(2), .preview(0), .preview(1)])
        // 3, right, left: overlap wins although the same row holds another zone.
        let uneven = try ZoneTemplate(name: "ZoneSplit Ojämn", widths: [50, 50], heights: [[20, 80], [70, 30]])
        #expect(try press([20, 124, 123], uneven) == [.preview(2), .preview(1), .preview(2)])
        // 3, right: equal overlaps, so the closest center wins over the uppermost zone.
        let centered = try ZoneTemplate(name: "ZoneSplit Mitt", widths: [50, 50], heights: [[40, 40, 20], [60, 40]])
        #expect(try press([20, 124], centered) == [.preview(2), .preview(3)])
        // 3, down three times, up: the last column wraps.
        #expect(try press([20, 125, 125, 125, 126], value)
            == [.preview(2), .preview(4), .preview(5), .preview(2), .preview(5)])
        for layout in try extremes() {
            #expect(try press([18, 19], layout) == [.preview(0), .preview(11)])
        }
    }

    @Test func zoneSplitDiagramFitsEveryNumber() throws {
        for value in try extremes() + [template()] {
            let view = LayoutDiagram(template: value, width: 5120, height: 1400)
            view.layoutSubtreeIfNeeded()
            let boxes = view.subviews.compactMap { $0 as? NSBox }.map(\.frame)
            let labels = view.subviews.compactMap { $0 as? NSTextField }.filter { Int($0.stringValue) != nil }
            #expect(boxes.count == value.zoneCount && labels.count == value.zoneCount)
            for (index, box) in boxes.enumerated() {
                #expect(box.width > 0 && box.height > 0)
                let inner = box.insetBy(dx: 0.01, dy: 0.01)
                #expect(!boxes.dropFirst(index + 1).contains { inner.intersects($0) })
            }
            for (index, pair) in zip(boxes, labels).enumerated() {
                let (box, label) = pair
                let size = label.intrinsicContentSize
                // The label frame spans the whole cell, so measure the centered number itself.
                let number = NSRect(x: label.frame.midX - size.width / 2,
                                    y: label.frame.midY - size.height / 2,
                                    width: size.width, height: size.height)
                #expect(label.stringValue == "\(index + 1)" && label.alignment == .center)
                #expect(abs(number.midX - box.midX) < 0.5 && abs(number.midY - box.midY) < 0.5)
                #expect(box.insetBy(dx: -0.01, dy: -0.01).contains(number))
                #expect(size.height <= label.frame.height + 0.01)
            }
        }
    }

    @Test func zoneSplitSavesReloadsAndProposes() throws {
        try withDirectory { url in
            let value = try template()
            do {
                let desktop = try Desktop(directory: url)
                let project = desktop.book.active
                let preview = try #require(LayoutPreview(project: project, revision: desktop.revision,
                    template: value, width: 1600, height: 900, saveOnly: true))
                let data = try preview.proposalData()
                let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let change = try #require((json["changes"] as? [[String: String]])?.first)
                #expect(value.heightText == text)
                #expect(change["heights"] == wireText && change["rows"] == nil)
                let after = try desktop.previewConfiguration(data, only: project).after
                #expect(after.projects.first { $0.id == project }?.options.saved.contains(value) == true)
                #expect(try desktop.editSavedTemplate(.save(value), project: project,
                    revision: desktop.revision, visit: desktop.visit, approve: { _ in true }))
            }
            let saved = try Desktop(directory: url).active.options.saved
            #expect(saved.first { $0.name == value.name }?.heights == split)
        }
    }
}

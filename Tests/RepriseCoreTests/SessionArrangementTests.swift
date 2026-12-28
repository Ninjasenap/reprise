import CoreGraphics
import Foundation
import RepriseCore
import Testing

struct SessionArrangementTests {
    private let project = UUID(), editor = UUID(), terminal = UUID()
    private let wide = UUID(), laptop = UUID()
    private let wideFrame = CGRect(x: 0, y: 0, width: 5120, height: 1440)
    private let laptopFrame = CGRect(x: -1512, y: 200, width: 1512, height: 944)
    private let editorFrame = CGRect(x: 1536, y: 0, width: 2048, height: 1440)
    private let terminalFrame = CGRect(x: -1500, y: 250, width: 800, height: 600)

    private var displays: [UUID: CGRect] { [wide: wideFrame, laptop: laptopFrame] }
    private var windows: [UUID: CGRect] { [editor: editorFrame, terminal: terminalFrame] }

    private func capture() throws -> SessionArrangement {
        try #require(SessionArrangement(project: project, windows: windows, displays: displays))
    }

    private func captures(_ frame: CGRect, on displays: [UUID: CGRect]) -> Bool {
        SessionArrangement(project: project, windows: [editor: frame], displays: displays) != nil
    }

    @Test func restoresAfterTheWideDisplayReconnectsInANewPosition() throws {
        let arrangement = try capture()
        #expect(arrangement.project == project)
        #expect(arrangement.count == 2)
        #expect(arrangement.displayCount == 2)
        #expect(arrangement.targets(for: project, displays: displays) == windows)
        #expect(arrangement.targets(for: project, displays: [laptop: laptopFrame]) == nil)
        let left = wideFrame.offsetBy(dx: -5120, dy: -480)
        let right = laptopFrame.offsetBy(dx: 1512, dy: -200)
        let reconnected = [wide: left, laptop: right]
        let restored = try #require(arrangement.targets(for: project, displays: reconnected))
        #expect(restored[editor] == CGRect(x: -3584, y: -480, width: 2048, height: 1440))
        #expect(restored[terminal] == CGRect(x: 12, y: 50, width: 800, height: 600))
        #expect(arrangement.targets(for: project, displays: displays) == windows)
    }

    @Test func laptopMovesIndependently() throws {
        let arrangement = try capture()
        #expect(arrangement.targets(for: project, displays: [wide: wideFrame]) == nil)
        let moved = CGRect(x: 5120, y: -100, width: 1512, height: 944)
        let targets = arrangement.targets(for: project, displays: [wide: wideFrame, laptop: moved])
        #expect(targets == [
            editor: editorFrame,
            terminal: CGRect(x: 5132, y: -50, width: 800, height: 600),
        ])
    }

    @Test func unrelatedDisplaysMayChange() throws {
        let arrangement = try #require(SessionArrangement(
            project: project, windows: [editor: editorFrame], displays: displays))
        #expect(arrangement.displayCount == 1)

        let resized = CGRect(x: 5120, y: 0, width: 1920, height: 1080)
        let layouts: [[UUID: CGRect]] = [
            [wide: wideFrame],
            [wide: wideFrame, laptop: resized],
            [wide: wideFrame, UUID(): resized],
        ]
        for layout in layouts {
            #expect(arrangement.targets(for: project, displays: layout) == [editor: editorFrame])
        }
    }

    @Test func rejectsWrongProjectAndUnsafeTargetLayouts() throws {
        let arrangement = try capture()
        #expect(arrangement.targets(for: UUID(), displays: displays) == nil)
        #expect(arrangement.targets(for: project, displays: [:]) == nil)

        // A replacement display with identical geometry is still a different display.
        #expect(arrangement.targets(
            for: project, displays: [wide: wideFrame, UUID(): laptopFrame]) == nil)

        let unsafeLaptops = [
            CGRect(x: -1512, y: 200, width: 1512, height: 943),
            CGRect(x: -1920, y: 200, width: 1920, height: 1080),
            CGRect(x: -1511, y: 200, width: 1512, height: 944),
            CGRect.null,
        ]
        for frame in unsafeLaptops {
            #expect(arrangement.targets(
                for: project, displays: [wide: wideFrame, laptop: frame]) == nil)
        }

        var invalidExtra = displays
        invalidExtra[UUID()] = .infinite
        #expect(arrangement.targets(for: project, displays: invalidExtra) == nil)
    }

    @Test func rejectsEmptyInput() {
        #expect(SessionArrangement(project: project, windows: [:], displays: displays) == nil)
        #expect(!captures(editorFrame, on: [:]))
    }

    @Test func allowsOverlappingWindows() {
        let arrangement = SessionArrangement(
            project: project,
            windows: [editor: editorFrame, terminal: editorFrame],
            displays: displays)
        #expect(arrangement?.count == 2)
        #expect(arrangement?.displayCount == 1)
    }

    @Test(arguments: [
        CGRect(x: -100, y: 300, width: 200, height: 200),
        CGRect(x: 5000, y: 0, width: 200, height: 200),
        CGRect(x: 9000, y: 0, width: 200, height: 200),
        CGRect(x: 0, y: -0.001, width: 200, height: 200),
        CGRect(x: 0, y: 1240.001, width: 200, height: 200),
    ])
    func rejectsStraddlingAndOffscreenWindows(_ window: CGRect) {
        #expect(!captures(window, on: displays))
    }

    @Test func acceptsSharedEdgesButNotOverlappingDisplays() {
        let window = CGRect(x: 10, y: 10, width: 100, height: 100)
        let touching = CGRect(x: 5120, y: 0, width: 1512, height: 944)
        let overlapping = CGRect(x: 5119, y: 0, width: 1512, height: 944)
        #expect(captures(window, on: [wide: wideFrame, laptop: touching]))
        #expect(!captures(window, on: [wide: wideFrame, laptop: overlapping]))
        #expect(!captures(window, on: [wide: wideFrame, laptop: wideFrame]))
    }

    @Test(arguments: [
        CGRect.null,
        CGRect.infinite,
        CGRect.zero,
        CGRect(x: 100, y: 100, width: -50, height: 50),
        CGRect(x: 100, y: 100, width: 50, height: -50),
        CGRect(x: 100, y: 100, width: 0, height: 50),
        CGRect(x: CGFloat.nan, y: 0, width: 50, height: 50),
        CGRect(x: 0, y: -CGFloat.infinity, width: 50, height: 50),
        CGRect(x: 0, y: 0, width: CGFloat.nan, height: 50),
        CGRect(x: 0, y: 0, width: 50, height: CGFloat.infinity),
        CGRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 50),
        CGRect(x: 1e300, y: 0, width: 50, height: 50),
        CGRect(x: 1e16, y: 0, width: 101, height: 50),
        CGRect(x: 0.1, y: 0, width: 1e17, height: 50),
        CGRect(x: 100, y: 0, width: CGFloat.leastNonzeroMagnitude, height: 50),
    ])
    func rejectsHostileRectangles(_ hostile: CGRect) {
        #expect(!captures(hostile, on: displays))
        // Isolate frame validation from containment.
        #expect(!captures(hostile, on: [wide: hostile]))
        #expect(!captures(editorFrame, on: [wide: wideFrame, laptop: hostile]))
    }

    @Test func rejectsTranslationThatLosesOffsets() throws {
        // A whole-point displacement is still representable here, but a fraction is lost.
        let distant = CGRect(x: 0x1p52, y: 0, width: 5120, height: 1440)
        #expect(captures(distant, on: [wide: distant]))
        for x: CGFloat in [0.25, 0.1] {
            let arrangement = try #require(SessionArrangement(
                project: project,
                windows: [editor: CGRect(x: x, y: 0, width: 100, height: 100)],
                displays: [wide: wideFrame]))
            #expect(arrangement.targets(for: project, displays: [wide: distant]) == nil)
        }
    }

    @Test func supportsExactSubpointCoordinates() throws {
        let original = CGRect(x: 0.25, y: 0.5, width: 1512.5, height: 900.75)
        let window = CGRect(x: 12.5, y: 33.25, width: 400.5, height: 300.75)
        let arrangement = try #require(SessionArrangement(
            project: project, windows: [editor: window], displays: [laptop: original]))
        let moved = original.offsetBy(dx: -1512.5, dy: 77.25)
        let targets = try #require(arrangement.targets(for: project, displays: [laptop: moved]))
        #expect(targets[editor] == window.offsetBy(dx: -1512.5, dy: 77.25))
    }

    @Test func rejectsEvenSmallOverlapAndOffscreenExtents() {
        let almost = CGRect(x: 5120.0.nextDown, y: 0, width: 100, height: 120)
        #expect(!captures(editorFrame, on: [wide: wideFrame, laptop: almost]))
        let offscreen = CGRect(x: -0.00000000001, y: 0, width: 200, height: 200)
        #expect(SessionArrangement(project: project, windows: [editor: editorFrame, terminal: offscreen],
                                   displays: [wide: wideFrame]) == nil)
    }
}

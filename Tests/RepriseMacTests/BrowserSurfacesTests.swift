import CoreGraphics
import Foundation
import Testing
@testable import RepriseMac

@MainActor
@Suite struct BrowserSurfacesTests {
    // Surfaces use a top-left origin. The expected frame uses AppKit coordinates.
    private let window = CGRect(x: 10, y: 20, width: 300, height: 200)
    private let elsewhere = CGRect(x: 600, y: 20, width: 300, height: 200)
    private let bar = CGRect(x: 0, y: 0, width: 1440, height: 25)
    private let expected = CGRect(x: 10, y: 780, width: 300, height: 200)

    private func surface(_ bounds: CGRect, pid: Int32 = 42, layer: Int = 0,
                         alpha: Double = 1, onScreen: Bool = true) -> [String: Any] {
        var result: [String: Any] = [
            "kCGWindowOwnerPID": NSNumber(value: pid), "kCGWindowLayer": layer, "kCGWindowAlpha": alpha,
            "kCGWindowBounds": bounds.dictionaryRepresentation as NSDictionary,
        ]
        if onScreen { result["kCGWindowIsOnscreen"] = true }
        return result
    }

    private func known(_ surfaces: [[String: Any]], menuBars: [CGRect]? = nil) -> Bool {
        (try? ManagedWindow.verifySurfaces(pid: 42, frames: [expected], primaryTop: 1000, surfaces: surfaces,
                                           menuBars: menuBars ?? [bar], statusLevel: 25)) != nil
    }

    private func unique(_ surfaces: [[String: Any]]) -> Bool {
        ManagedWindow.uniquelyVisible(pid: 42, frame: expected, primaryTop: 1000, surfaces: surfaces)
    }

    private func accepted(_ surfaces: [[String: Any]]) -> Bool { known(surfaces) && unique(surfaces) }

    @Test func acceptsSoleWindowAndIgnoresOtherProcesses() {
        #expect(accepted([surface(window)]))
        #expect(accepted([surface(window, pid: 7), surface(window), surface(elsewhere, pid: 7, onScreen: false)]))
    }

    @Test func refusesSiblingsThatUniquenessAloneMisses() {
        let siblings = [surface(elsewhere), surface(elsewhere, onScreen: false), surface(elsewhere, layer: 3)]
        for sibling in siblings {
            #expect(unique([surface(window), sibling]))
            #expect(!known([surface(window), sibling]))
            #expect(!known([sibling, surface(window)]))
        }
    }

    @Test func refusesOffscreenSquareEvenWhenItMatchesTheVisibleWindow() {
        let square = CGRect(x: 0, y: 0, width: 500, height: 500)
        let hidden = surface(square, onScreen: false)
        // The expected window matches exactly once, so only the auxiliary surface can cause refusal.
        #expect(unique([surface(window), hidden]))
        #expect(!known([surface(window), hidden]))

        // An identical offscreen frame could be a real window in another Space.
        func verified(_ surfaces: [[String: Any]]) -> Bool {
            (try? ManagedWindow.verifySurfaces(pid: 42, frames: [CGRect(x: 0, y: 500, width: 500, height: 500)],
                                               primaryTop: 1000, surfaces: surfaces,
                                               menuBars: [bar], statusLevel: 25)) != nil
        }
        #expect(verified([surface(square)]))
        #expect(!verified([surface(square), hidden]))
        #expect(!verified([hidden, surface(square)]))
    }

    @Test func allowsOnlyShortStatusItems() {
        let item = CGRect(x: 900, y: 0, width: 30, height: 24)
        #expect(accepted([surface(item, layer: 25), surface(window)]))
        #expect(!accepted([surface(item), surface(window)]))
        #expect(!accepted([surface(elsewhere, layer: 25), surface(window)]))
    }

    @Test func refusesAbsentInvisibleOrDuplicateWindow() {
        for surfaces in [[], [surface(window, pid: 7)], [surface(elsewhere)], [surface(window, onScreen: false)],
                         [surface(window), surface(window)], [surface(window), surface(window, onScreen: false)]] {
            #expect(!known(surfaces))
            #expect(!unique(surfaces))
        }
        // Only the uniqueness check rejects a transparent window at the right position.
        #expect(known([surface(window, alpha: 0)]))
        #expect(!accepted([surface(window, alpha: 0)]))
    }

    @Test(arguments: ["kCGWindowOwnerPID", "kCGWindowLayer", "kCGWindowAlpha", "kCGWindowBounds"])
    func refusesMissingOrMalformedMetadata(_ key: String) {
        // Intact, this backing surface is harmless, so only the damaged key can cause refusal.
        let backing = surface(bar, onScreen: false)
        #expect(accepted([surface(window), backing]))
        var missing = backing, malformed = backing, selected = surface(window)
        missing.removeValue(forKey: key)
        malformed[key] = "invalid"
        selected.removeValue(forKey: key)
        #expect(!accepted([surface(window), missing]))
        #expect(!accepted([surface(window), malformed]))
        #expect(!accepted([selected]))
    }

    @Test func allowsOnlyExactMenuBarBacking() {
        let shorter = CGRect(x: 0, y: 0, width: 1440, height: 24)
        let backing = surface(bar, onScreen: false)
        #expect(accepted([backing, surface(window), backing, surface(shorter, onScreen: false)]))
        #expect(!known([surface(window), backing], menuBars: []))
        #expect(!accepted([surface(window), surface(bar)]))
        for (x, y, width, height) in [(1, 0, 1440, 25), (0, 1, 1440, 25), (0, 0, 1439, 25),
                                      (0, 0, 1440, 23), (0, 0, 1440, 26)] {
            let near = CGRect(x: x, y: y, width: width, height: height)
            #expect(!accepted([surface(window), surface(near, onScreen: false)]))
        }
    }

    // MARK: - Text input backing surface

    /// AppKit creates this hidden 500 x 500 surface at the primary display's lower left corner when
    /// text input starts. Geometry alone cannot tell it from a real window on another Space.
    private let input = CGRect(x: 0, y: 500, width: 500, height: 500)

    private func numbered(_ bounds: CGRect, _ number: Int?, layer: Int = 0, onScreen: Bool = false) -> [String: Any] {
        var result = surface(bounds, layer: layer, onScreen: onScreen)
        if let number { result["kCGWindowNumber"] = number }
        return result
    }

    private func known(_ surfaces: [[String: Any]], ordered: Set<Int>?) -> Bool {
        (try? ManagedWindow.verifySurfaces(pid: 42, frames: [expected], primaryTop: 1000, surfaces: surfaces,
                                           menuBars: [bar], statusLevel: 25, ordered: { ordered })) != nil
    }

    @Test func acceptsTextInputSurfaceThatIsOnNoSpace() {
        #expect(known([surface(window), numbered(input, 7)], ordered: [1]))
        #expect(known([numbered(input, 7), surface(window)], ordered: []))
    }

    @Test func refusesRealWindowWithTextInputGeometryOnAnotherSpace() {
        #expect(!known([surface(window), numbered(input, 7)], ordered: [1, 7]))
        // The harmless surface does not excuse a real window beside it, in either order.
        #expect(!known([surface(window), numbered(input, 7), numbered(input, 8)], ordered: [1, 8]))
        #expect(!known([surface(window), numbered(input, 8), numbered(input, 7)], ordered: [1, 8]))
    }

    @Test func refusesTextInputSurfaceWithoutProof() {
        #expect(!known([surface(window), numbered(input, 7)], ordered: nil))
        #expect(!known([surface(window), numbered(input, nil)], ordered: [1]))
        // AppKit creates one per process. A second is unexplained even if it is on no Space.
        #expect(!known([surface(window), numbered(input, 7), numbered(input, 8)], ordered: [1]))
        #expect(!known([surface(window), numbered(input, 7, onScreen: true)], ordered: [1]))
    }

    @Test func refusesOtherHiddenSurfacesEvenWhenTheyAreOnNoSpace() {
        for (x, y, width, height) in [(1, 500, 500, 500), (0, 499, 500, 500), (0, 500, 499, 500), (0, 500, 500, 501)] {
            let near = CGRect(x: x, y: y, width: width, height: height)
            #expect(!known([surface(window), numbered(near, 7)], ordered: [1]))
        }
        #expect(!known([surface(window), numbered(elsewhere, 7)], ordered: [1]))
    }

    @Test func readsSpacesOnlyWhenTheTextInputSurfaceIsPresent() {
        var reads = 0
        try? ManagedWindow.verifySurfaces(pid: 42, frames: [expected], primaryTop: 1000,
                                          surfaces: [surface(window), surface(bar, onScreen: false)],
                                          menuBars: [bar], statusLevel: 25, ordered: { reads += 1; return [] })
        #expect(reads == 0)
    }

    // MARK: - The only open window

    private func only(_ surfaces: [[String: Any]], besides panels: [CGRect] = [], ordered: Set<Int>? = [1]) -> Bool {
        ManagedWindow.onlyOpen(pid: 42, frame: expected, besides: panels, primaryTop: 1000, surfaces: surfaces,
                               ordered: { ordered })
    }

    @Test func surfacesOfClosedWindowsAndBackgroundTabsAreNoWindows() {
        // The whole process is refused by the strict check, which also guards hiding an app.
        let closed = [numbered(elsewhere, 7), numbered(window, 8), numbered(CGRect(x: 0, y: 0, width: 1, height: 1), 9)]
        #expect(!known([surface(window)] + closed, ordered: [1]))
        #expect(only([surface(window)] + closed))
        #expect(only(closed + [surface(window)]))
    }

    @Test func anotherOpenWindowIsStillRefused() {
        #expect(!only([surface(window), surface(elsewhere)]))
        #expect(!only([surface(window), surface(window)]))
        // Ordered in on another Space.
        #expect(!only([surface(window), numbered(elsewhere, 7)], ordered: [1, 7]))
        #expect(!only([surface(elsewhere)]) && !only([numbered(window, 7)]) && !only([]))
    }

    @Test func withoutProofNothingIsAssumed() {
        #expect(!only([surface(window), numbered(elsewhere, 7)], ordered: nil))
        #expect(!only([surface(window), numbered(elsewhere, nil)]))
        #expect(only([surface(window)], ordered: nil))
    }

    @Test func panelsDoNotCountAsWindows() {
        let panel = CGRect(x: 600, y: 780, width: 300, height: 200)
        #expect(only([surface(window), surface(elsewhere)], besides: [panel]))
        #expect(!only([surface(window), surface(elsewhere), surface(elsewhere)], besides: [panel]))
        #expect(only([surface(elsewhere, layer: 3), surface(window)]))
        #expect(only([surface(window), surface(elsewhere, pid: 7)]))
    }

    @Test func aWindowAboveTheOrdinaryLevelIsAnOverlay() {
        func floating(_ surfaces: [[String: Any]]) -> Bool {
            ManagedWindow.floating(pid: 42, frame: expected, primaryTop: 1000, surfaces: surfaces)
        }
        #expect(floating([surface(window, layer: 3)]))
        #expect(!floating([surface(window)]) && !floating([]))
        #expect(!floating([surface(window, layer: 3), surface(window)]))
        #expect(!floating([surface(window, layer: 3, onScreen: false)]) && !floating([surface(window, pid: 7, layer: 3)]))
    }

    // MARK: - Menu bar geometry

    @Test func derivesMenuBarBackingFromScreenGeometry() {
        // Measured: an external display whose visible frame already includes the separator.
        let external = ManagedWindow.menuBarBacking(
            frame: CGRect(x: 0, y: 0, width: 5120, height: 1440),
            visible: CGRect(x: 0, y: 0, width: 5120, height: 1409), safeTop: 0, primaryTop: 1440)
        #expect(external == CGRect(x: 0, y: 0, width: 5120, height: 31))
        // Measured: a display with a camera housing, whose visible frame ends at the safe area.
        let notched = ManagedWindow.menuBarBacking(
            frame: CGRect(x: 5120, y: 271, width: 1800, height: 1169),
            visible: CGRect(x: 5120, y: 271, width: 1800, height: 1131), safeTop: 38, primaryTop: 1440)
        #expect(notched == CGRect(x: 5120, y: 0, width: 1800, height: 39))
    }

    @Test func handlesHiddenTallAndSeparatorInclusiveMenuBars() {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        func height(_ inset: CGFloat, safe: CGFloat) -> CGFloat? {
            ManagedWindow.menuBarBacking(frame: frame, visible: CGRect(x: 0, y: 0, width: 1512, height: 982 - inset),
                                         safeTop: safe, primaryTop: 982)?.height
        }
        #expect(height(0, safe: 0) == nil)
        #expect(height(0, safe: 32) == nil)
        #expect(height(33, safe: 32) == 33)
        #expect(height(24, safe: 0) == 24)
        #expect(height(65, safe: 0) == nil)
    }
}

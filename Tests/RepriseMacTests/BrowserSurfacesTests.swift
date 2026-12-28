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
}

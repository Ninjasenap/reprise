import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct LayoutPreviewExportTests {
    private let project = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!
    private let visit = UUID()
    private let screen = UUID()

    private func display(id: UUID? = nil, width: CGFloat = 1600, height: CGFloat = 900,
                         generation: UInt64 = 1) -> ConfigurationDisplay {
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        return ConfigurationDisplay(id: id ?? screen, name: "Synthetic Screen",
                                    frame: area, area: area, generation: generation)
    }

    private func export(revision: Int64 = 7,
                        _ display: ConfigurationDisplay) -> LayoutPreviewExport? {
        LayoutPreviewExport(project: project, revision: revision, visit: visit, display: display)
    }

    @Test func writesExactCompactSortedText() throws {
        let text = try #require(export(display())).text
        #expect(text == #"{"command":"Spara layout här 26/37/37","height":900,"project":"00000000-0000-4000-8000-00000000000A","revision":7,"version":1,"width":1600}"#)
    }

    @Test func roundTripsWithoutScreenIdentity() throws {
        let text = try #require(export(display())).text
        let request = try #require(LayoutPreviewRequest(Data(text.utf8)))
        #expect(request.project == project)
        #expect(request.revision == 7)
        #expect(request.width == 1600)
        #expect(request.height == 900)
        #expect(LayoutPreview(request) != nil)
        #expect(!text.contains("Synthetic Screen"))
        #expect(!text.contains(screen.uuidString))
        #expect(!text.contains(visit.uuidString))
    }

    @Test func exportsOnlyTheUsableArea() throws {
        let inset = ConfigurationDisplay(
            id: screen, name: "Synthetic Screen",
            frame: CGRect(x: -1600, y: 0, width: 1600, height: 900),
            area: CGRect(x: -1575, y: 50, width: 1500, height: 825), generation: 1)
        let text = try #require(export(inset)).text
        let request = try #require(LayoutPreviewRequest(Data(text.utf8)))
        #expect(request.height == 825)
        #expect(request.width == 1500)
    }

    @Test(arguments: [0, -1600, 1600.5, 1, 2, 65_537, .nan, .infinity] as [CGFloat])
    func rejectsUnsupportedWidth(_ width: CGFloat) {
        #expect(export(display(width: width)) == nil)
    }

    @Test(arguments: [0, -900, 900.5, 65_537, .nan, .infinity] as [CGFloat])
    func rejectsUnsupportedHeight(_ height: CGFloat) {
        #expect(export(display(height: height)) == nil)
    }

    @Test func rejectsAreaOutsideFrame() {
        let outside = ConfigurationDisplay(
            id: screen, name: "Synthetic Screen",
            frame: CGRect(x: 0, y: 0, width: 800, height: 600),
            area: CGRect(x: 0, y: 0, width: 1600, height: 900), generation: 1)
        #expect(export(outside) == nil)
    }

    @Test func rejectsInvalidScreenGeometryEvenWithIntegerArea() {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        let invalid: [CGRect] = [
            .infinite, .null,
            CGRect(x: 900, y: 0, width: -900, height: 600),
            CGRect(x: 0, y: 0, width: 900.5, height: 600),
            CGRect(x: CGFloat.nan, y: 0, width: 900, height: 600),
            CGRect(x: 0, y: 0, width: CGFloat.greatestFiniteMagnitude, height: 600),
        ]
        for frame in invalid {
            let target = ConfigurationDisplay(id: screen, name: "Synthetic Screen",
                                              frame: frame, area: area, generation: 1)
            #expect(export(target) == nil)
        }
    }

    @Test func limitsRevisionToSafeIntegers() {
        let limit: Int64 = 9_007_199_254_740_991
        #expect(export(revision: 1, display()) != nil)
        #expect(export(revision: limit, display()) != nil)
        for revision in [Int64.min, -1, 0, limit + 1, .max] {
            #expect(export(revision: revision, display()) == nil)
        }
    }

    @Test func matchesOnlyTheSameContext() throws {
        let current = display()
        let value = try #require(export(current))
        #expect(value.matches(project: project, revision: 7, visit: visit, connected: [current]))
        #expect(value.matches(project: project, revision: 7, visit: visit,
                              connected: [display(id: UUID()), current]))
        #expect(!value.matches(project: UUID(), revision: 7, visit: visit, connected: [current]))
        #expect(!value.matches(project: project, revision: 8, visit: visit, connected: [current]))
        #expect(!value.matches(project: project, revision: 7, visit: UUID(), connected: [current]))
    }

    @Test func rejectsMissingDuplicateOrStaleScreens() throws {
        let current = display()
        let value = try #require(export(current))
        let other = display(id: UUID())
        // CGRect compares normalized rectangles. Raw negative extents still invalidate review.
        let reversed = CGRect(x: 1600, y: 0, width: -1600, height: 900)
        let rejected: [[ConfigurationDisplay]] = [
            [current, other, other],
            [], [current, current], [current, display(generation: 2)],
            [display(generation: 2)], [display(width: 1500)], [display(id: UUID())],
            [ConfigurationDisplay(id: screen, name: current.name, frame: reversed,
                                  area: current.area, generation: current.generation)],
            [ConfigurationDisplay(id: screen, name: current.name, frame: current.frame,
                                  area: reversed, generation: current.generation)],
            [ConfigurationDisplay(id: screen, name: "Renamed", frame: current.frame,
                                  area: current.area, generation: current.generation)]
        ]
        for connected in rejected {
            #expect(!value.matches(project: project, revision: 7, visit: visit,
                                   connected: connected))
        }
    }

    @MainActor
    @Test(arguments: [0, 1, 2, 3, 4])
    func approvalBoundariesUseOneExactRequest(outcome: Int) throws {
        struct Stop: Error {}
        let request = try #require(export(display()))
        var checks = 0, approvals = 0
        var copies: [String] = []
        do {
            try request.review(verify: {
                checks += 1
                if checks == 1 && outcome == 0 || checks == 2 && outcome == 2 { throw Stop() }
            }, approve: { text in
                approvals += 1
                #expect(text == request.text)
                return outcome != 1
            }, copy: { text in
                copies.append(text)
                if outcome == 3 { throw Stop() }
            })
            #expect(outcome == 1 || outcome == 4)
        } catch is Stop {
            #expect(outcome == 0 || outcome == 2 || outcome == 3)
        }
        #expect(checks == (outcome < 2 ? 1 : 2))
        #expect(approvals == (outcome == 0 ? 0 : 1))
        #expect(copies == (outcome >= 3 ? [request.text] : []))
    }
}

import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct ZoneCommandTests {
    private final class Handle {}
    private final class Display {}

    @Test func delayedCommandNeverMovesAReplacementWindowOnTheSameDisplay() {
        let captured = Handle()
        let display = Display()
        let id = UUID()
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let visit = UUID(), frame = area.insetBy(dx: 20, dy: 20)
        let command = ZoneCommand(window: captured, display: display, generation: 1,
                                  frame: frame, visit: visit, revision: 1, area: area, project: id, template: .preset(.focus))
        func destination(focused: Handle) -> CGRect? {
            command.destination(1, on: display, generation: 1, area: area,
                                frame: frame, visit: visit, revision: 1, project: id,
                                template: .preset(.focus), eligible: { $0 === focused })
        }
        #expect(destination(focused: captured) == CGRect(x: 300, y: 0, width: 400, height: 800))
        #expect(destination(focused: Handle()) == nil)
    }

    @Test func staleTargetIsRejectedBeforeFocusLookup() {
        let display = Display()
        let id = UUID()
        let area = CGRect(x: 120, y: 40, width: 1000, height: 800)
        let visit = UUID(), frame = area.insetBy(dx: 20, dy: 20)
        let command = ZoneCommand(window: Handle(), display: display, generation: 2,
                                  frame: frame, visit: visit, revision: 1, area: area, project: id, template: .preset(.halves))
        var probes = 0
        func rejected(_ current: Display?, generation: UInt64 = 2, bounds: CGRect? = nil,
                      prior: CGRect? = nil, currentVisit: UUID? = nil, revision: Int64 = 1,
                      owner: UUID? = nil, grid: ZoneLayout = .halves, index: Int = 0) -> Bool {
            command.destination(index, on: current, generation: generation, area: bounds ?? area,
                                frame: prior ?? frame, visit: currentVisit ?? visit, revision: revision,
                                project: owner ?? id, template: .preset(grid)) { _ in
                probes += 1
                return true
            } == nil
        }
        #expect(rejected(nil))
        #expect(rejected(Display()))
        #expect(rejected(display, generation: 3))
        #expect(rejected(display, bounds: area.offsetBy(dx: 5, dy: 0)))
        #expect(rejected(display, prior: frame.offsetBy(dx: 1, dy: 0)))
        #expect(rejected(display, currentVisit: UUID()))
        #expect(rejected(display, revision: 2))
        #expect(rejected(display, owner: UUID()))
        #expect(rejected(display, grid: .thirds))
        #expect(rejected(display, index: 2))
        #expect(rejected(display, index: -1))
        #expect(probes == 0)
    }
}

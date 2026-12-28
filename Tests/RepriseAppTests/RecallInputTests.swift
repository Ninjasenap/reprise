import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
struct RecallInputTests {
    private let idle = RecallPlacement.Context(drag: 2, manual: 3, display: 4, monitoring: true, buttonDown: false)

    @MainActor private final class Pointer {
        var count: UInt32 = 7
        var down = false

        func consent(_ context: RecallPlacement.Context) -> RecallPlacement.Approval {
            .init(input: PlacementInput(press: count, leftDown: down), context: context)
        }

        func unchanged(_ input: PlacementInput) -> Bool {
            input.uninterrupted(leftDown: down, current: count)
        }
    }

    @MainActor private final class Window: PlacementWindow {
        let closed = false
        let pointer: Pointer
        var writes = 0

        init(_ pointer: Pointer) { self.pointer = pointer }
        func frame() -> CGRect {
            pointer.count += 1
            return CGRect(x: 0, y: 0, width: 400, height: 300)
        }
        func place(_ frame: CGRect, ifUnchanged expected: CGRect?) -> CGRect? {
            writes += 1
            return frame
        }
    }

    @Test(arguments: [false, true])
    func completedClickDuringSwitchSuppressesOnlyArrangement(delayed: Bool) async throws {
        let pointer = Pointer()
        let approval = pointer.consent(idle)
        pointer.count += 1
        if delayed {
            let resources = try ProjectResources(tabs: ["https://example.test/one"], chat: nil, document: nil)
            var delivered = 0
            let status = try await ResourceRecall.sequence(
                resources, mode: .send, check: {}, validateBrowser: {},
                showWord: { Issue.record("Unselected resource") }, showBrowser: { 1 },
                sendLinks: { _ in
                    delivered += 1
                    return true
                })
            #expect(delivered == 1 && !status.isEmpty)
        }
        let result = try approval.arrange(in: idle, delayed: delayed, unchanged: pointer.unchanged) { _ in
            Issue.record("The original click counter must survive the switch")
            return "arranged"
        }
        #expect(result == nil)
    }

    @Test func onlyDelayedPlacementRequiresMonitoring() throws {
        let pointer = Pointer()
        let paused = RecallPlacement.Context(drag: 2, manual: 3, display: 4, monitoring: false, buttonDown: false)
        let approval = pointer.consent(paused)
        for delayed in [false, true] {
            let result = try approval.arrange(in: paused, delayed: delayed, unchanged: pointer.unchanged) { _ in
                "arranged"
            }
            #expect(result == (delayed ? nil : "arranged"))
        }
    }

    @Test(arguments: [false, true])
    func clickDuringFrameReadStopsHistoryBeforeFirstWrite(delayed: Bool) throws {
        let pointer = Pointer()
        let approval = pointer.consent(idle)
        let history = PlacementHistory<Window>()
        let window = Window(pointer)
        var started = false
        let result = try approval.arrange(in: idle, delayed: delayed, unchanged: pointer.unchanged) { input in
            started = true
            let target = CGRect(x: 100, y: 0, width: 400, height: 300)
            try history.apply([(window, target)], allowed: { _ in true }, reachable: { _ in true },
                              canWrite: { pointer.unchanged(input) })
            return "arranged"
        }
        #expect(started && result == nil)
        #expect(window.writes == 0 && !history.canUndo)
    }

    @Test(arguments: [false, true])
    func changedContextOrHeldButtonNeverArranges(delayed: Bool) throws {
        let pointer = Pointer()
        let approval = pointer.consent(idle)
        let dragged = RecallPlacement.Context(drag: 3, manual: 3, display: 4, monitoring: true, buttonDown: false)
        #expect(try approval.arrange(in: dragged, delayed: delayed, unchanged: pointer.unchanged) { _ in "arranged" } == nil)
        pointer.down = true
        let held = pointer.consent(idle)
        #expect(try approval.arrange(in: idle, delayed: delayed, unchanged: pointer.unchanged) { _ in "arranged" } == nil)
        pointer.down = false
        #expect(try held.arrange(in: idle, delayed: delayed, unchanged: pointer.unchanged) { _ in "arranged" } == nil)
    }

    @Test func explicitOmissionStartsFreshAndUnexpectedErrorsRemainVisible() throws {
        let pointer = Pointer()
        var approval = pointer.consent(idle)
        let document = URL(fileURLWithPath: "/synthetic/Sample.docx", isDirectory: false)
        let resources = try ProjectResources(tabs: [], chat: nil, document: document)
        let remaining = try RecallDocumentCheck.confirmed(resources, validate: {}, inspect: { _ in .missing },
            approveOmission: { _, _ in
                pointer.count += 1
                approval = pointer.consent(idle)
                return true
            })
        #expect(remaining == .empty)
        let result = try approval.arrange(in: idle, delayed: false, unchanged: pointer.unchanged) { _ in "arranged" }
        #expect(result == "arranged")
        #expect(throws: Desktop.Problem.changed) {
            try approval.arrange(in: idle, delayed: false, unchanged: pointer.unchanged) { _ in
                throw Desktop.Problem.changed
            }
        }
        #expect(throws: Desktop.Problem.retryPlacement) {
            try approval.arrange(in: idle, delayed: true, unchanged: pointer.unchanged) { _ in
                pointer.count += 1
                throw Desktop.Problem.retryPlacement
            }
        }
    }
}

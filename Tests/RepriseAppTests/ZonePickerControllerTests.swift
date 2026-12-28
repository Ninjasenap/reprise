#if DEBUG
import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

private let validArea = CGRect(x: -5120, y: -800, width: 5120, height: 1440)
private let cellLabels = (1...12).map { "Zone \($0)" }

/// Keep validity and recorded callbacks independent of the picker session.
@MainActor
private final class Probe {
    var valid = true
    var commits: [Int] = []
    var activeAtCommit: [Bool] = []
    var onValid: (@MainActor () -> Void)?

    func isValid() -> Bool {
        let hook = onValid
        onValid = nil // One-shot, prevents recursion.
        hook?()
        return valid
    }
}

/// No live panels, timer or input sources. All sessions use prepareForTesting.
@MainActor
struct ZonePickerControllerTests {
    private let controller = ZonePickerController()
    private let template: ZoneTemplate

    init() throws {
        template = try ZoneTemplate(name: "Grid", widths: [15, 15, 20, 20, 15, 15], rows: 2)
    }

    private func prepare(
        _ probe: Probe, area: CGRect = validArea, labels: [String] = cellLabels
    ) -> Bool {
        controller.prepareForTesting(
            template: template, area: area, display: "Test", labels: labels,
            valid: { probe.isValid() },
            commit: { [weak controller] index in
                probe.activeAtCommit.append(controller?.active ?? true)
                probe.commits.append(index)
            }
        )
    }

    private func press(
        _ code: UInt16, modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false
    ) {
        controller.key(code, modifiers: modifiers, isRepeat: isRepeat)
    }

    @Test func twelveCommitsOnceAfterClosing() {
        let probe = Probe()
        let prepared = prepare(probe)
        #expect(prepared && controller.active)
        press(18) // 1
        press(19) // 2
        #expect(controller.active && probe.commits.isEmpty)
        press(36) // Return
        press(36)
        #expect(probe.commits == [11])
        #expect(probe.activeAtCommit == [false])
        #expect(!controller.active)
    }

    @Test func invalidPairClearsUntilAnotherSelection() {
        let probe = Probe()
        #expect(prepare(probe))
        press(18)
        press(20) // 13 exceeds the available zones.
        press(36)
        #expect(controller.active && probe.commits.isEmpty)
        press(19)
        press(36)
        #expect(probe.commits == [1])
    }

    @Test func staleSessionCancelsBeforeReturn() {
        let probe = Probe()
        #expect(prepare(probe))
        press(18)
        probe.valid = false
        press(36)
        #expect(!controller.active)
        probe.valid = true
        press(36) // Must not revive the cancelled session.
        #expect(probe.commits.isEmpty)
    }

    @Test(arguments: [true, false])
    func replacementInsideValidIgnoresOldReturn(oldResult: Bool) {
        let old = Probe(), replacement = Probe()
        #expect(prepare(old))
        press(18)
        old.valid = oldResult
        old.onValid = {
            let prepared = prepare(replacement)
            #expect(prepared)
            press(19) // Arm a different selection before the old Return resumes.
        }
        press(36)
        #expect(old.onValid == nil)
        #expect(controller.active)
        #expect(old.commits.isEmpty && replacement.commits.isEmpty)

        press(36) // A fresh Return confirms the surviving selection.
        #expect(replacement.commits == [1])
        #expect(old.commits.isEmpty && !controller.active)
    }

    @Test func explicitCancelDropsSelection() {
        let probe = Probe()
        #expect(prepare(probe))
        press(18)
        controller.cancel()
        controller.cancel()
        press(36)
        #expect(!controller.active && probe.commits.isEmpty)
    }

    @Test func repeatedModifiedEscapeCancels() {
        let probe = Probe()
        #expect(prepare(probe))
        press(18)
        press(53, modifiers: [.command, .shift], isRepeat: true)
        #expect(!controller.active)
        press(36)
        #expect(probe.commits.isEmpty)
    }

    @Test func invalidGeometryClosesOldSession() {
        let sizes: [(CGFloat, CGFloat)] = [
            (.nan, 1440), (5120, .infinity), (0, 1440), (5120, 0), (-5120, 1440),
            (5120, -1440), (65537, 1440), (5120, 65537), (299, 1440), (5120, 99),
        ]
        let areas = sizes.map { CGRect(x: 0, y: 0, width: $0.0, height: $0.1) }
            + [CGRect(x: CGFloat.nan, y: 0, width: 5120, height: 1440),
               CGRect(x: 0, y: -CGFloat.infinity, width: 5120, height: 1440)]
        for area in areas { expectRejected(area: area) }
    }

    @Test func wrongLabelCountsAreRejected() {
        for count in [0, 11, 13] {
            expectRejected(labels: Array(repeating: "Zone", count: count))
        }
    }

    @Test func initiallyInvalidSessionIsRejected() {
        expectRejected(valid: false)
    }

    private func expectRejected(
        area: CGRect = validArea, labels: [String] = cellLabels, valid: Bool = true
    ) {
        let old = Probe(), rejected = Probe()
        #expect(prepare(old))
        press(18)
        rejected.valid = valid
        let accepted = prepare(rejected, area: area, labels: labels)
        #expect(!accepted, "area: \(area), labels: \(labels.count), valid: \(valid)")
        #expect(!controller.active)
        for code: UInt16 in [18, 36] { press(code) }
        #expect(old.commits.isEmpty && rejected.commits.isEmpty)
    }
}
#endif

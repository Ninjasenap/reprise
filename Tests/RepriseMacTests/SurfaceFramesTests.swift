import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
struct SurfaceFramesTests {
    enum Fault: Error, CaseIterable {
        case ownerLostBefore, ownerLostAfter, missing, malformed
    }

    @MainActor private final class Probe {
        var copies: [Int] = []
        var scans = 0
        var rechecks = 0

        func preflight(_ count: Int, fault: Fault? = nil) throws -> [CGRect] {
            var frames: [CGRect] = []
            try VisibilityPreflight.application(
                hiding: true,
                candidate: { true },
                surfaces: {
                    frames = try ManagedWindow.surfaceFrames(Array(0..<count)) { index in
                        try self.read(index, fault: index == 1 ? fault : nil)
                    }
                    scans += 1
                    return true
                },
                recheck: { rechecks += 1 },
                verified: {}
            )
            return frames
        }

        private func read(_ index: Int, fault: Fault?) throws -> CGRect? {
            var position = CGPoint(x: -100 + index, y: 460)
            var size = CGSize(width: 400, height: 300)
            let point = try #require(AXValueCreate(.cgPoint, &position))
            let extent = try #require(AXValueCreate(.cgSize, &size))
            var slots: [AnyObject] = [kAXWindowRole as NSString, point, extent]
            if fault == .missing { slots[1] = NSNull() }
            if fault == .malformed { slots[2] = point }
            var copied = false
            return try DragFrameRead.read(
                verify: {
                    if let fault, fault == (copied ? .ownerLostAfter : .ownerLostBefore) {
                        throw fault
                    }
                },
                copy: {
                    copied = true
                    copies.append(index)
                    return (.success, slots as CFArray)
                },
                legacy: { _ in
                    Issue.record("Unexpected legacy read")
                    return (.failure, nil)
                },
                primaryTop: { 900 }
            )
        }
    }

    @Test(arguments: [1, 4, 16])
    func oneFreshBatchPerMemberBeforeEachScan(count: Int) throws {
        let probe = Probe()
        let members = Array(0..<count)
        let expected = members.map { CGRect(x: -100 + $0, y: 140, width: 400, height: 300) }
        #expect(try probe.preflight(count) == expected)
        #expect(try probe.preflight(count) == expected)
        #expect(probe.copies == members + members)
        #expect(probe.scans == 2)
        #expect(probe.rechecks == 2)
    }

    @Test(arguments: Fault.allCases)
    func uncertainMemberStopsBeforeScanOrFallback(fault: Fault) {
        let probe = Probe()
        #expect(throws: VisibilityFailure.notAttempted) { try probe.preflight(3, fault: fault) }
        #expect(probe.copies == (fault == .ownerLostBefore ? [0] : [0, 1]))
        #expect(probe.scans == 0)
        #expect(probe.rechecks == 1)
    }
}

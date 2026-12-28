import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
private final class InitialVisibility {
    enum Failure: Error { case changed, missing }
    var reply: (AXError, CFArray?) = (
        .success, [kAXWindowRole, kAXStandardWindowSubrole, false, false] as CFArray
    )
    var events: [String] = []
    var verifyCount = 0
    var lostAt = 0
    var cancelDuringBatch = false
    var scalars: [Any] = [kAXWindowRole, kAXStandardWindowSubrole, false, kAXWindowRole, false]

    func read() throws {
        try DragFocus.requireVisible(
            verify: {
                events.append("owner")
                verifyCount += 1
                if verifyCount == lostAt { throw Failure.changed }
            },
            copy: {
                events.append("batch")
                if cancelDuringBatch { withUnsafeCurrentTask { $0?.cancel() } }
                return reply
            },
            legacy: { key in
                events.append(key)
                guard !scalars.isEmpty else { throw Failure.missing }
                return scalars.removeFirst() as AnyObject
            },
            observe: { events.append("dock \($0)") }
        )
    }
}

@MainActor
struct InitialFocusTests {
    private let batch = ["owner", "batch", "owner"]
    private let fallback = [kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen",
                            kAXRoleAttribute, kAXMinimizedAttribute].flatMap { ["owner", $0, "owner"] }

    @Test func oneBatchWithoutAnotherFocusLookup() throws {
        let probe = InitialVisibility()
        try probe.read()
        #expect(probe.events == batch + ["dock false"])
        probe.reply = (.notImplemented, nil)
        probe.events = []
        try probe.read()
        #expect(probe.events == batch + fallback + ["dock false"])
    }

    @Test func missingOrMalformedDoesNotFallBack() {
        let fields: [Any] = [kAXWindowRole, kAXStandardWindowSubrole, false, NSNumber(value: 0)]
        let invalid: [(AXError, CFArray?)] = [
            (.success, nil), (.success, fields as CFArray), (.success, [kAXWindowRole] as CFArray),
            (.cannotComplete, nil), (.noValue, nil), (.notImplemented, [] as CFArray)
        ]
        for reply in invalid {
            let probe = InitialVisibility()
            probe.reply = reply
            #expect(throws: (any Error).self) { try probe.read() }
            #expect(probe.events == batch)
        }
    }

    @Test func unsupportedStatesOnlyRecordEligibleDockObservations() {
        for (subrole, fullScreen, minimized) in [
            (kAXDialogSubrole, false, false), (kAXStandardWindowSubrole, true, false),
            (kAXStandardWindowSubrole, false, true)
        ] {
            let probe = InitialVisibility()
            probe.reply = (.success, [kAXWindowRole, subrole, fullScreen, minimized] as CFArray)
            #expect(throws: DragFocus.Rejection.unsupported) { try probe.read() }
            #expect(probe.events == batch + (minimized ? ["dock true"] : []))
        }
    }

    @Test func ownershipOutranksMissingValue() {
        for loss in [1, 2, 4] {
            let probe = InitialVisibility()
            probe.reply = (.notImplemented, nil)
            probe.scalars = []
            probe.lostAt = loss
            #expect(throws: InitialVisibility.Failure.changed) { try probe.read() }
            #expect(probe.verifyCount == loss && probe.events.last == "owner")
        }
    }

    @Test(arguments: [false, true])
    func cancellationStopsBeforeObservation(duringBatch: Bool) async {
        let probe = InitialVisibility()
        let task = Task { @MainActor in
            probe.cancelDuringBatch = duringBatch
            try probe.read()
        }
        if !duringBatch { task.cancel() }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(probe.events == (duringBatch ? batch : []))
    }
}

import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
private final class DockTrace {
    struct VerifyFailed: Error {}

    var slots: [AnyObject]
    var batch: (AXError, CFArray?)?
    var legacyErrors: [String: AXError] = [:]
    var fresh: (AXError, CFTypeRef?)?
    var isWritable = true
    var policy = DockPolicy()
    var failingEvent: Int?
    private(set) var events: [String] = []

    init(minimized: Bool, subrole: String = kAXStandardWindowSubrole, legacy: Bool = false) {
        slots = [kAXWindowRole as NSString, cfBool(minimized), subrole as NSString, cfBool(false)]
        if legacy { batch = (.notImplemented, nil) }
    }

    var requests: [String] { events.filter { $0 != "verify" } }

    var isBracketed: Bool {
        events == requests.flatMap { ["verify", $0, "verify"] }
    }

    func run(_ target: Bool) throws -> Bool {
        try DockPreflight.needsWrite(
            target,
            policy: policy,
            verify: { try self.verify() },
            copy: {
                self.events.append("copy")
                return self.batch ?? (.success, self.slots as CFArray)
            },
            legacy: { self.read($0) },
            writable: {
                self.events.append("writable")
                return self.isWritable
            }
        )
    }

    private func verify() throws {
        events.append("verify")
        if failingEvent == events.count - 1 { throw VerifyFailed() }
    }

    private func read(_ attribute: String) -> (AXError, CFTypeRef?) {
        let isFinalRead = attribute == kAXMinimizedAttribute && events.contains("writable")
        events.append(attribute)
        if isFinalRead, let fresh { return fresh }
        if let error = legacyErrors[attribute] { return (error, nil) }
        guard let index = DockPreflight.attributes.firstIndex(of: attribute) else {
            Issue.record("Unexpected attribute \(attribute)")
            return (.attributeUnsupported, nil)
        }
        return (.success, slots[index])
    }
}

@MainActor private func cfBool(_ value: Bool) -> AnyObject {
    value ? kCFBooleanTrue : kCFBooleanFalse
}

private func embeddedError(_ error: AXError = .noValue) throws -> AXValue {
    var code = error
    let value = AXValueCreate(.axError, &code)
    return try #require(value)
}

@MainActor
@Suite struct DockPreflightTests {
    private let batchOrder = ["copy", "writable", kAXMinimizedAttribute]
    private let legacyOrder = ["copy", kAXRoleAttribute, kAXMinimizedAttribute, "AXFullScreen", "writable",
                               kAXSubroleAttribute, kAXMinimizedAttribute]

    private func expectRejected(
        _ trace: DockTrace, _ target: Bool, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(throws: (any Error).self, sourceLocation: sourceLocation) { _ = try trace.run(target) }
        #expect(trace.isBracketed, sourceLocation: sourceLocation)
    }

    @Test func attributeOrder() {
        #expect(DockPreflight.attributes
            == [kAXRoleAttribute, kAXMinimizedAttribute, kAXSubroleAttribute, "AXFullScreen"])
    }

    @Test(arguments: [true, false], [true, false])
    func writeRequestsAreOrderedAndVerified(target: Bool, legacy: Bool) throws {
        let trace = DockTrace(minimized: !target, legacy: legacy)
        #expect(try trace.run(target))
        #expect(trace.requests == (legacy ? legacyOrder : batchOrder))
        #expect(trace.isBracketed)
    }

    @Test(arguments: [true, false], [true, false])
    func matchingStateIgnoresIrrelevantSlotErrors(target: Bool, legacy: Bool) throws {
        let trace = DockTrace(minimized: target, legacy: legacy)
        // The caller handles an unchanged state while an earlier timed-out hide may still land.
        if !target { trace.policy.recordWrite(minimizing: true, status: .cannotComplete) }
        trace.slots[2] = try embeddedError()
        trace.slots[3] = try embeddedError(.attributeUnsupported)
        #expect(try !trace.run(target))
        #expect(trace.requests == (legacy ? Array(legacyOrder.prefix(3)) : ["copy"]))
        #expect(trace.isBracketed)
    }

    @Test(arguments: [true, false], [true, false])
    func failedVerifyStopsImmediately(target: Bool, legacy: Bool) throws {
        for minimized in [target, !target] {
            let baseline = DockTrace(minimized: minimized, legacy: legacy)
            #expect(try baseline.run(target) == (minimized != target))
            for index in baseline.events.indices where baseline.events[index] == "verify" {
                let trace = DockTrace(minimized: minimized, legacy: legacy)
                trace.failingEvent = index
                #expect(throws: DockTrace.VerifyFailed.self) { try trace.run(target) }
                #expect(trace.events == Array(baseline.events[...index]))
            }
        }
    }

    @Test(arguments: [true, false], [true, false])
    func malformedSlotsAreRejected(target: Bool, legacy: Bool) throws {
        let null: AnyObject = kCFNull
        let error = try embeddedError()
        let zero = NSNumber(value: 0), one = NSNumber(value: 1)
        let malformed: [[AnyObject]] = [
            [error, null, one, kAXButtonRole as NSString],
            [error, null, zero, one, "true" as NSString],
            [error, null, cfBool(true), "AXUnknown" as NSString],
            [error, null, zero, cfBool(true), "false" as NSString],
        ]
        for (slot, values) in malformed.enumerated() {
            // Role and minimized are mandatory even when no write is needed.
            for minimized in slot < 2 ? [target, !target] : [!target] {
                for value in values {
                    let trace = DockTrace(minimized: minimized, legacy: legacy)
                    trace.slots[slot] = value
                    expectRejected(trace, target)
                    if !legacy {
                        #expect(Set(trace.requests).isDisjoint(with: DockPreflight.attributes))
                    }
                }
            }
        }
    }

    @Test func invalidBatchNeverFallsBack() {
        let slots = DockTrace(minimized: false).slots
        let batches: [(AXError, CFArray?)] = [
            (.success, nil), (.failure, nil), (.cannotComplete, nil), (.attributeUnsupported, nil),
            (.noValue, nil), (.apiDisabled, nil), (.invalidUIElement, nil),
            (.notImplemented, slots as CFArray), (.notImplemented, [AnyObject]() as CFArray),
            (.failure, slots as CFArray),
            (.success, [AnyObject]() as CFArray),
            (.success, Array(slots.dropLast()) as CFArray),
            (.success, (slots + [cfBool(false)]) as CFArray),
        ]
        for batch in batches {
            let trace = DockTrace(minimized: false)
            trace.batch = batch
            expectRejected(trace, true)
            #expect(trace.requests == ["copy"])
        }
    }

    @Test func legacyReadErrorsAreRejected() {
        for attribute in DockPreflight.attributes {
            let trace = DockTrace(minimized: false, legacy: true)
            trace.legacyErrors[attribute] = .noValue
            expectRejected(trace, true)
        }
    }

    @Test(arguments: [true, false], [true, false])
    func unwritableOrStaleStateIsRejected(target: Bool, legacy: Bool) throws {
        let unwritable = DockTrace(minimized: !target, legacy: legacy)
        unwritable.isWritable = false
        expectRejected(unwritable, target)
        #expect(unwritable.requests.last == "writable")

        let finals: [(AXError, CFTypeRef?)] = [
            (.success, cfBool(target)), (.success, NSNumber(value: target ? 0 : 1)),
            (.success, try embeddedError()), (.success, kCFNull), (.success, nil),
            (.noValue, nil), (.cannotComplete, nil), (.failure, cfBool(!target)), (.notImplemented, nil),
        ]
        for fresh in finals {
            let trace = DockTrace(minimized: !target, legacy: legacy)
            trace.fresh = fresh
            expectRejected(trace, target)
            #expect(trace.requests == (legacy ? legacyOrder : batchOrder))
        }
    }

    /// A window in full screen is told apart from a failure, whatever it says about being minimized.
    @Test(arguments: [true, false], [true, false])
    func fullScreenIsRefusedByNameBeforeAnythingElseIsAsked(target: Bool, legacy: Bool) throws {
        for writable in [true, false] {
            let trace = DockTrace(minimized: !target, legacy: legacy)
            trace.slots[3] = cfBool(true)
            trace.isWritable = writable
            #expect(throws: DockConfirmation.Failure.fullScreen) { _ = try trace.run(target) }
            #expect(trace.requests == (legacy ? Array(legacyOrder.prefix(4)) : ["copy"]))
            #expect(trace.isBracketed)
        }
        // Nothing has to change, so full screen is no reason to refuse.
        let settled = DockTrace(minimized: target, legacy: legacy)
        settled.slots[3] = cfBool(true)
        #expect(try !settled.run(target))
    }

    @Test(arguments: [true, false])
    func dialogRequiresOwnedRestore(legacy: Bool) throws {
        func dialog(minimized: Bool, status: AXError?) -> DockTrace {
            let trace = DockTrace(minimized: minimized, subrole: kAXDialogSubrole, legacy: legacy)
            if let status { trace.policy.recordWrite(minimizing: true, status: status) }
            return trace
        }
        for status in [AXError.success, .cannotComplete] {
            let owned = dialog(minimized: true, status: status)
            #expect(try owned.run(false))
            #expect(owned.requests == (legacy ? legacyOrder : batchOrder))
            #expect(owned.isBracketed)
            expectRejected(dialog(minimized: false, status: status), true)

            let fullscreen = dialog(minimized: true, status: status)
            fullscreen.slots[3] = cfBool(true)
            expectRejected(fullscreen, false)

            let different = dialog(minimized: true, status: status)
            different.slots[2] = kAXSystemDialogSubrole as NSString
            expectRejected(different, false)

            let cleared = dialog(minimized: true, status: status)
            cleared.policy.confirmed(minimized: false)
            expectRejected(cleared, false)
        }
        expectRejected(dialog(minimized: true, status: nil), false)
        expectRejected(dialog(minimized: true, status: .failure), false)
    }
}

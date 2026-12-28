import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
private final class FocusProbe {
    var events: [String] = []
    var status = AXError.success
    var slots: [Any]? = [kAXWindowRole, kAXStandardWindowSubrole, false, false]
    var scalars: [Any?] = [kAXWindowRole, kAXStandardWindowSubrole, false, kAXWindowRole, false]
    var frontLostAt = 0, ownerLostAt = 0
    var focus: () throws -> Bool = { true }
    init(fallback: Bool = false) {
        if fallback { (status, slots) = (.notImplemented, nil) }
    }
    func count(_ event: String) -> Int { events.filter { $0 == event }.count }
    func log(_ event: String) -> Int {
        events.append(event)
        return count(event)
    }
    func run() -> Bool {
        var pending = scalars
        return DragFocus.check(
            frontmost: { log("front") != frontLostAt },
            verify: { if log("owner") == ownerLostAt { throw CancellationError() } },
            copy: {
                events.append("copy")
                return (status, slots.map { $0 as CFArray })
            },
            legacy: { key in
                events.append(key)
                guard !pending.isEmpty, let value = pending.removeFirst() else { throw CancellationError() }
                return value as AnyObject
            },
            observe: { events.append("observe \($0)") },
            focus: {
                events.append("focus")
                return try focus()
            }
        )
    }
}

@MainActor
struct DragFocusTests {
    @Test func ownerChecksSurroundEveryRead() {
        let batch = FocusProbe(), scalar = FocusProbe(fallback: true)
        let start = ["front", "owner", "copy", "owner"]
        let reads = [kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen", kAXRoleAttribute,
                     kAXMinimizedAttribute].flatMap { ["owner", $0, "owner"] }
        let tail = ["observe false", "front", "owner", "focus", "owner", "front"]
        #expect(batch.run())
        #expect(batch.events == start + tail)
        #expect(scalar.run())
        let expected = start + reads + tail
        #expect(scalar.events == expected)
    }

    @Test(arguments: [false, true]) func lostOwnerStopsAtOnce(fallback: Bool) {
        for lost in 1...(fallback ? 14 : 4) {
            let probe = FocusProbe(fallback: fallback)
            probe.ownerLostAt = lost
            #expect(!probe.run())
            #expect(probe.count("owner") == lost && probe.events.last == "owner")
        }
    }

    @Test(arguments: 1...3) func lostActivationStopsAtOnce(lost: Int) {
        let probe = FocusProbe()
        probe.frontLostAt = lost
        #expect(!probe.run())
        #expect(probe.events.last == "front")
        #expect(probe.count("focus") == (lost == 3 ? 1 : 0))
    }

    @Test(arguments: [false, true]) func ineligibleSlotsNeverReachFocus(fallback: Bool) {
        let role = kAXWindowRole, standard = kAXStandardWindowSubrole
        let cases: [[Any]] = [
            ["AXButton", standard, false, false], [role, kAXDialogSubrole, false, false],
            [role, standard, true, false], [role, standard, 0, false],
            [role, standard, false, 0], [role, standard, false, true]
        ]
        for slots in cases {
            let probe = FocusProbe(fallback: fallback)
            if !fallback { probe.slots = slots }
            probe.scalars = [slots[0], slots[1], slots[2], role, slots[3]]
            #expect(!probe.run())
            #expect(probe.count("observe true") == ((slots[3] as? Bool) == true ? 1 : 0))
            #expect(probe.count("observe false") + probe.count("focus") == 0)
        }
    }

    @Test func onlyBufferlessNotImplementedFallsBack() {
        let cases: [(AXError, [Any]?)] = [(.notImplemented, []), (.cannotComplete, nil),
                                          (.noValue, nil), (.success, nil), (.success, [])]
        for (status, slots) in cases {
            let probe = FocusProbe()
            (probe.status, probe.slots) = (status, slots)
            #expect(!probe.run())
            #expect(probe.events == ["front", "owner", "copy", "owner"])
        }
    }

    @Test(arguments: 0..<5) func fallbackRejectsMissingOrWrongScalar(index: Int) {
        for value in [nil, "AXButton"] as [Any?] {
            let probe = FocusProbe(fallback: true)
            probe.scalars[index] = value
            #expect(!probe.run())
            #expect(probe.count("observe false") + probe.count("focus") == 0)
        }
    }

    @Test func eachCallIsFreshAndFocusMustMatch() {
        let probe = FocusProbe()
        #expect(probe.run())
        probe.focus = { false }
        #expect(!probe.run())
        probe.focus = { throw CancellationError() }
        #expect(!probe.run())
        probe.slots?[3] = true
        #expect(!probe.run())
        #expect(probe.count("copy") == 4 && probe.count("focus") == 3)
    }
}

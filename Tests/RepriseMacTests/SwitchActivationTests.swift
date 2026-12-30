import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
struct SwitchActivationTests {
    private struct Failure: Error {}
    private enum Step { case owner, input, sample, raise, activate }
    private let steps: [Step] = [
        .owner, .input, .sample, .owner, .input, .raise,
        .owner, .input, .sample, .owner, .input, .activate,
        .owner, .input
    ]

    /// A failed sample can return an unsuitable window or throw a read error.
    private func run(stop: Int? = nil, unsuitable: VisibilitySample? = nil) throws {
        var log: [Step] = []
        func passes(_ step: Step) -> Bool {
            log.append(step)
            return log.count - 1 != stop
        }
        func require(_ step: Step) throws {
            guard passes(step) else { throw Failure() }
        }
        defer {
            let end = stop == 2 ? 4 : (stop ?? steps.count - 1)
            #expect(log == Array(steps[...end]))
        }
        let result = try SwitchActivation.perform(
            verify: { try require(.owner) },
            unchanged: { passes(.input) },
            candidate: {
                if passes(.sample) { return false }
                guard let unsuitable else { throw Failure() }
                if unsuitable.minimized { return true }
                throw Failure()
            },
            legacyMinimized: { throw Failure() },
            observe: { _ in },
            sample: {
                if passes(.sample) {
                    return VisibilitySample(standard: true, fullScreen: false, minimized: false)
                }
                guard let unsuitable else { throw Failure() }
                return unsuitable
            },
            raise: { try require(.raise) },
            activate: { try require(.activate) }
        )
        #expect(result == .activated)
    }

    @Test func stopsAtFirstProblemIncludingAfterActivation() throws {
        try run()
        for index in steps.indices {
            #expect(throws: (any Error).self) { try run(stop: index) }
        }
    }

    @Test func eachEffectRequiresFreshVisibility() {
        for index in steps.indices where steps[index] == .sample {
            for sample in [
                VisibilitySample(standard: false, fullScreen: false, minimized: false),
                VisibilitySample(standard: true, fullScreen: true, minimized: false),
                VisibilitySample(standard: true, fullScreen: false, minimized: true)
            ] {
                if index == 2 && sample.minimized { continue }
                #expect(throws: (any Error).self) { try run(stop: index, unsuitable: sample) }
            }
        }
    }

    @Test(arguments: [1, 4, 16], [false, true])
    func combinedObservationCounts(count: Int, lastVisible: Bool) throws {
        var batches = 0, raises = 0, activations = 0
        var observations: [Bool] = []
        for index in 0..<count {
            let minimized = !lastVisible || index != count - 1
            let outcome = try SwitchActivation.perform(
                verify: {}, unchanged: { true },
                candidate: {
                    try SwitchActivation.candidate { keys in
                        batches += 1
                        #expect(keys == [kAXRoleAttribute, kAXMinimizedAttribute, kAXSubroleAttribute, "AXFullScreen"])
                        let fields: [AnyObject] = [
                            kAXWindowRole as NSString, minimized ? kCFBooleanTrue! : kCFBooleanFalse!,
                            minimized ? NSNull() : kAXStandardWindowSubrole as NSString,
                            minimized ? NSNull() : kCFBooleanFalse!
                        ]
                        return (.success, fields as CFArray)
                    }
                },
                legacyMinimized: { throw Failure() }, observe: { observations.append($0) },
                sample: {
                    batches += 1
                    #expect(raises == 1)
                    return VisibilitySample(standard: true, fullScreen: false, minimized: false)
                },
                raise: { raises += 1 }, activate: { activations += 1 })
            #expect(outcome == (minimized ? .minimized : .activated))
        }
        let visible = lastVisible ? 1 : 0
        #expect(observations == (0..<count).map { $0 < count - visible })
        #expect(raises == visible && activations == visible)
        // The independent final application confirmation is outside this helper.
        #expect(batches == count + visible)
    }

    @Test func inconclusiveInitialBatchCannotSkipOrRaise() {
        let role = kAXWindowRole as NSString
        let standard = kAXStandardWindowSubrole as NSString
        let no = kCFBooleanFalse!, yes = kCFBooleanTrue!
        let bad: [[AnyObject]] = [
            [], [role, no], [NSNull(), yes, standard, no], [role, NSNumber(value: 2), standard, no],
            [role, no, kAXDialogSubrole as NSString, no], [role, no, standard, yes],
            [role, no, NSNull(), no], [role, no, standard, NSNull()]
        ]
        for values in bad {
            #expect(throws: (any Error).self) {
                try SwitchActivation.candidate { _ in (.success, values as CFArray) }
            }
        }
    }

    @Test func onlyBufferlessUnimplementedCanUseLegacyChecks() {
        let replies: [(AXError, CFArray?)] = [
            (.notImplemented, nil), (.notImplemented, [] as CFArray), (.cannotComplete, nil), (.apiDisabled, nil)
        ]
        for (index, reply) in replies.enumerated() {
            var log: [String] = []
            #expect(throws: (any Error).self) {
                try SwitchActivation.perform(
                    verify: {}, unchanged: { true },
                    candidate: { try SwitchActivation.candidate { _ in reply } },
                    legacyMinimized: { log.append("legacy"); return false },
                    observe: { _ in Issue.record("Invalid candidate observation") },
                    sample: { log.append("strict"); throw Failure() },
                    raise: { Issue.record("Unexpected raise") },
                    activate: { Issue.record("Unexpected activation") })
            }
            #expect(log == (index == 0 ? ["legacy", "strict"] : []))
        }
    }

    @Test func requiresRetainedWindowIdentityInTheSecondSlot() {
        #expect(SwitchActivation.attributes == [kAXFrontmostAttribute, kAXFocusedWindowAttribute])
        let expected = NSObject()
        for window in [expected, NSObject()] {
            var calls = 0
            let slots: [CFTypeRef] = [kCFBooleanTrue!, window]
            let result = SwitchActivation.matches(status: .success, values: slots as CFArray) { raw in
                calls += 1
                let receivedSecondSlot = raw === window
                #expect(receivedSecondSlot)
                return raw === expected
            }
            let shouldMatch = window === expected
            #expect(result == shouldMatch)
            #expect(calls == 1)
        }
    }

    @Test func malformedBatchesNeverReachTheIdentityCheck() {
        func reject(_ values: CFArray?, status: AXError = .success) {
            let result = SwitchActivation.matches(status: status, values: values) { _ in
                Issue.record("Unexpected window lookup")
                return true
            }
            #expect(!result)
        }
        let yes: CFTypeRef = kCFBooleanTrue!
        let window = NSObject()
        let invalid: [[CFTypeRef]] = [
            [], [yes], [yes, window, yes], [window, yes], [kCFBooleanFalse!, window],
            [NSNumber(value: Int32(1)), window], [kCFNull!, window], [yes, kCFNull!]
        ]
        reject(nil)
        for slots in invalid { reject(slots as CFArray) }
        for status in [AXError.invalidUIElement, .cannotComplete, .notImplemented] {
            reject([yes, window] as CFArray, status: status)
        }
        // No callbacks. The non-null slot references the process-wide CFBoolean singleton.
        for missing in 0...1 {
            let raw = CFArrayCreateMutable(nil, 2, nil)!
            for i in 0...1 {
                CFArrayAppendValue(raw, i == missing ? nil : Unmanaged.passUnretained(yes).toOpaque())
            }
            reject(raw)
        }
    }

    /// An activation is a request. An app that answers "not frontmost" or names another window may be read again.
    @Test func readingTellsALateAppFromNoAnswer() {
        let yes: CFTypeRef = kCFBooleanTrue!, no: CFTypeRef = kCFBooleanFalse!
        let window = NSObject()
        func reading(_ slots: [CFTypeRef]?, status: AXError = .success, same: Bool = true) -> SwitchReading {
            SwitchActivation.reading(status: status, values: slots.map { $0 as CFArray }) { _ in same }
        }
        #expect(reading([yes, window]) == .confirmed)
        #expect(reading([no, window]) == .pending)
        #expect(reading([yes, kCFNull!]) == .pending)
        #expect(reading([yes, window], same: false) == .pending)
        #expect(reading([yes, window], status: .cannotComplete) == .unavailable)
        #expect(reading(nil) == .unavailable)
        #expect(reading([yes]) == .unavailable)
        #expect(reading([NSNumber(value: Int32(1)), window]) == .unavailable)
        #expect(reading([kCFNull!, window]) == .unavailable)
    }
}

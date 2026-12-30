import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
struct VisibilitySampleTests {
    private func bool(_ value: Bool) -> CFBoolean {
        value ? kCFBooleanTrue : kCFBooleanFalse
    }

    /// The default values already suggest a fallback. A malformed slot must still abort.
    private func fixture(
        subrole: String = kAXDialogSubrole, fullScreen: Bool = true, minimized: Bool = true
    ) -> [AnyObject] {
        [kAXWindowRole as NSString, subrole as NSString, bool(fullScreen), bool(minimized)]
    }

    private func axError(_ code: AXError) throws -> AXValue {
        var code = code
        let value = AXValueCreate(.axError, &code)
        return try #require(value)
    }

    private func expectRejected(
        _ values: [AnyObject]?, status: AXError = .success, _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(throws: (any Error).self, "\(label)", sourceLocation: sourceLocation) {
            _ = try VisibilitySample.decode(status: status, values: values.map { $0 as CFArray })
        }
    }

    @Test func attributesHaveExactOrder() {
        #expect(VisibilitySample.attributes == [
            kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen", kAXMinimizedAttribute,
        ])
    }

    @Test(arguments: [kAXStandardWindowSubrole, kAXDialogSubrole])
    func decodesTruthMatrix(subrole: String) throws {
        for fullScreen in [false, true] {
            for minimized in [false, true] {
                let values = fixture(subrole: subrole, fullScreen: fullScreen, minimized: minimized)
                let sample = try VisibilitySample.decode(status: .success, values: values as CFArray)
                #expect(sample.standard == (subrole == kAXStandardWindowSubrole))
                #expect(sample.fullScreen == fullScreen)
                #expect(sample.minimized == minimized)
            }
        }
    }

    @Test(arguments: [kAXSystemDialogSubrole, kAXFloatingWindowSubrole, kAXSystemFloatingWindowSubrole])
    func knownNonstandardSubrolesAreNotStandard(subrole: String) throws {
        let values = fixture(subrole: subrole) as CFArray
        #expect(try !VisibilitySample.decode(status: .success, values: values).standard)
    }

    @Test func rejectsFailedStatusAndMissingValues() {
        for status in [AXError.failure, .cannotComplete, .apiDisabled, .invalidUIElement, .noValue, .notImplemented] {
            expectRejected(fixture(), status: status, "status \(status.rawValue)")
        }
        expectRejected(nil, "nil values")
    }

    @Test func embeddedErrorOverridesAnOtherwiseKnownFallback() throws {
        var fields = fixture()
        func check() throws {
            _ = try VisibilityPreflight.application(
                hiding: true,
                candidate: {
                    try VisibilityBatch.eligible([0], verify: { _ in }, read: { _ in
                        try VisibilitySample.decode(status: .success, values: fields as CFArray)
                    }, observe: { _, _ in Issue.record("A dialog is not a standard member") })
                },
                surfaces: { Issue.record("Unexpected surface scan"); return true },
                recheck: { Issue.record("Unexpected recheck") },
                verified: { Issue.record("Unexpected hide") }
            )
        }
        #expect(throws: VisibilityFailure.ineligible) { try check() }
        fields[3] = try axError(.attributeUnsupported)
        #expect(throws: VisibilityFailure.notAttempted) { try check() }
    }

    @Test func rejectsWrongCount() {
        expectRejected([], "empty")
        for slot in 0..<4 {
            var values = fixture()
            values.remove(at: slot)
            expectRejected(values, "missing slot \(slot)")
        }
        expectRejected(fixture() + [bool(true)], "extra slot")
    }

    @Test(arguments: [false, true])
    func rejectsMalformedValueInEverySlot(otherwiseEligible: Bool) throws {
        let baseline = otherwiseEligible
            ? fixture(subrole: kAXStandardWindowSubrole, fullScreen: false, minimized: false)
            : fixture()
        let zero = NSNumber(value: 0), one = NSNumber(value: 1)
        #expect(CFGetTypeID(zero) != CFBooleanGetTypeID())
        #expect(CFGetTypeID(one) != CFBooleanGetTypeID())
        let malformed: [(String, AnyObject)] = [
            ("null", kCFNull), ("noValue", try axError(.noValue)),
            ("unsupported", try axError(.attributeUnsupported)),
            ("zero", zero), ("one", one), ("array", NSArray()),
        ]
        for slot in 0..<4 {
            let wrongKind: (String, AnyObject) = slot < 2 ? ("boolean", bool(true)) : ("string", "true" as NSString)
            for (label, value) in malformed + [wrongKind] {
                var values = baseline
                values[slot] = value
                expectRejected(values, "\(label) in slot \(slot)")
            }
        }
    }

    /// Finder lists the desktop among its windows and can name it as the focused one. It is a scroll area without
    /// a subrole. What answers that it is something else than a window is never sampled as one, and that answer is
    /// told apart from a sample that cannot be used, whatever else comes with it.
    @Test func theDesktopIsNoWindow() throws {
        let missing = try axError(.noValue)
        let samples: [[AnyObject]] = [
            [kAXScrollAreaRole as NSString, missing, missing, bool(false)],
            [kAXScrollAreaRole as NSString, kAXStandardWindowSubrole as NSString, bool(false), bool(false)],
            [kAXSheetRole as NSString, kCFNull, NSNumber(value: 1), NSArray()],
            ["" as NSString] + fixture().dropFirst(),
            ["axwindow" as NSString] + fixture().dropFirst(),
        ]
        for values in samples {
            #expect(throws: VisibilitySample.Failure.notWindow) {
                _ = try VisibilitySample.decode(status: .success, values: values as CFArray)
            }
        }
    }

    /// Doubt is no answer. A window that gives no usable sample may still be a window, and so may an element that
    /// does not say what it is or whose app did not answer.
    @Test func doubtIsNeverTakenForSomethingElseThanAWindow() throws {
        let missing = try axError(.noValue)
        var unreadable = fixture(), window = fixture()
        unreadable[0] = missing
        window[1] = missing
        let desktop: [AnyObject] = [kAXScrollAreaRole as NSString, missing, missing, bool(false)]
        let doubtful: [(AXError, [AnyObject]?)] = [
            (.success, unreadable), (.success, window), (.success, Array(desktop.dropLast())),
            (.success, desktop + [bool(false)]), (.cannotComplete, desktop), (.noValue, desktop), (.success, nil),
        ]
        for (status, values) in doubtful {
            #expect(throws: VisibilitySample.Failure.invalidSample) {
                _ = try VisibilitySample.decode(status: status, values: values.map { $0 as CFArray })
            }
        }
    }

    @Test func rejectsWrongRoleAndMalformedSubrole() {
        for role in ["", kAXSheetRole, kAXApplicationRole, "axwindow"] {
            var values = fixture()
            values[0] = role as NSString
            expectRejected(values, "role '\(role)'")
        }
        for subrole in ["", "AX", "AX1", "Dialog", "AXDiälog", "AXDialog ", "AXDialog\n", "AXD\u{0}ialog"] {
            expectRejected(fixture(subrole: subrole), "malformed subrole")
        }
    }
}

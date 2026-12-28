import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
@Suite struct DragFrameReadTests {
    private enum Failure: Error { case ownerLost }

    /// Records synthetic calls. Adjacent owner checks collapse into one entry.
    @MainActor private final class Probe {
        var owned = true
        var loseAfter: String?
        private(set) var trace: [String] = []
        private(set) var tops = 0

        func verify() throws {
            if trace.last != "verify" { trace.append("verify") }
            guard owned else { throw Failure.ownerLost }
        }
        func event(_ name: String) {
            trace.append(name)
            if name == loseAfter { owned = false }
        }
        func top() -> CGFloat {
            tops += 1
            return 900
        }
    }

    private let role = kAXWindowRole as NSString
    private let frame = CGRect(x: 150, y: 140, width: 400, height: 300)

    private func position(x: CGFloat = 150, y: CGFloat = 460) throws -> AXValue {
        var point = CGPoint(x: x, y: y)
        let value = AXValueCreate(.cgPoint, &point)
        return try #require(value)
    }
    private func size(width: CGFloat = 400) throws -> AXValue {
        var size = CGSize(width: width, height: 300)
        let value = AXValueCreate(.cgSize, &size)
        return try #require(value)
    }
    private func read(
        _ probe: Probe, error: AXError = .success, values: [Any]?,
        legacy: (String) -> (AXError, CFTypeRef?) = { _ in
            Issue.record("Unexpected legacy read")
            return (.failure, nil)
        }
    ) throws -> CGRect? {
        try DragFrameRead.read(
            verify: { try probe.verify() },
            copy: { probe.event("copy"); return (error, values.map { $0 as CFArray }) },
            legacy: { key in probe.event(key); return legacy(key) },
            primaryTop: { probe.top() })
    }
    private func malformed() throws -> [[Any]] {
        let p = try position(), s = try size(), button = kAXButtonRole as NSString
        var error = AXError.invalidUIElement
        let created = AXValueCreate(.axError, &error)
        let failed = try #require(created)
        return [
            [], [role], [role, p], [role, p, s, s], [button, p, s], [NSNull(), p, s],
            [role, s, p], [role, p, p], [role, role, s], [role, failed, s], [role, p, failed],
            [role, NSNull(), p], [role, s, NSNull()],
            [button, NSNull(), s], [button, p, NSNull()]
        ]
    }

    @Test func successFlipsGeometryAfterOneCopy() throws {
        let probe = Probe()
        #expect(try read(probe, values: [role, try position(), try size()]) == frame)
        #expect(probe.trace == ["verify", "copy", "verify"])
        #expect(probe.tops == 1)
        let above = try read(Probe(), values: [role, try position(x: -200, y: -500), try size()])
        #expect(above == CGRect(x: -200, y: 1100, width: 400, height: 300))
    }

    @Test func ownerLossStopsBeforeAndAfterCopy() throws {
        let p = try position(), s = try size()
        let early = Probe()
        early.owned = false
        #expect(throws: Failure.ownerLost) { try read(early, values: [role, p, s]) }
        #expect(early.trace == ["verify"])
        let replies: [(AXError, [Any]?)] = [
            (.success, [role, p, s]), (.success, [role, NSNull(), s]), (.notImplemented, nil)
        ]
        for (error, values) in replies {
            let probe = Probe()
            probe.loseAfter = "copy"
            #expect(throws: Failure.ownerLost) { try read(probe, error: error, values: values) }
            #expect(probe.trace == ["verify", "copy", "verify"])
        }
    }

    @Test func aNonfiniteOrCollapsedFlipCannotBecomeAFrame() throws {
        let values = [role, try position(), try size()] as CFArray
        for top in [CGFloat.infinity, .nan, .greatestFiniteMagnitude] {
            #expect(throws: (any Error).self) {
                try DragFrameRead.read(verify: {}, copy: { (.success, values) },
                                       legacy: { _ in Issue.record("Unexpected fallback"); return (.failure, nil) },
                                       primaryTop: { top })
            }
        }
    }

    @Test func fallbackChecksEverySlotAndConvertsExactlyOnce() throws {
        let p = try position(), s = try size()
        for status in [AXError.success, .noValue, .cannotComplete] {
            let probe = Probe()
            let result = try read(probe, error: .notImplemented, values: nil) { key in
                switch key {
                case kAXRoleAttribute: return (.success, role)
                case kAXPositionAttribute: return (status, status == .success ? p : nil)
                default: return (.success, s)
                }
            }
            #expect(result == (status == .success ? frame : nil))
            #expect(probe.trace == ["verify", "copy", "verify", kAXRoleAttribute, "verify",
                                    kAXPositionAttribute, "verify", kAXSizeAttribute, "verify"])
            #expect(probe.tops == (status == .success ? 1 : 0))
        }
    }

    @Test func transientPositionCannotMaskAnInvalidSizeOrOwnerLoss() throws {
        let badSize = try position()
        let failures: [(AXError, CFTypeRef?)] = [(.success, badSize), (.invalidUIElement, nil),
                                                 (.cannotComplete, badSize), (.success, nil)]
        for failure in failures {
            #expect(throws: (any Error).self) {
                try read(Probe(), error: .notImplemented, values: nil) { key in
                    switch key {
                    case kAXRoleAttribute: return (.success, role)
                    case kAXPositionAttribute: return (.noValue, nil)
                    default: return failure
                    }
                }
            }
        }
        for attribute in DragFrameSample.attributes {
            let lost = Probe()
            lost.loseAfter = attribute
            #expect(throws: Failure.ownerLost) {
                try read(lost, error: .notImplemented, values: nil) { key in
                    key == kAXRoleAttribute ? (.success, role) : (.noValue, nil)
                }
            }
            #expect(lost.trace.suffix(2) == [attribute, "verify"])
        }
    }

    @Test func otherRepliesThrowWithoutFallback() throws {
        let full: [Any] = [role, try position(), try size()]
        var replies: [(AXError, [Any]?)] = [(.success, nil), (.notImplemented, full), (.notImplemented, [])]
        for error in [AXError.cannotComplete, .failure, .invalidUIElement, .attributeUnsupported, .noValue, .apiDisabled] {
            replies += [(error, nil), (error, full)]
        }
        replies += try malformed().map { (.success, $0) }
        for (error, values) in replies {
            let probe = Probe()
            #expect(throws: (any Error).self) { try read(probe, error: error, values: values) }
            #expect(probe.trace == ["verify", "copy", "verify"])
        }
    }

    @Test func missingCoordinatesReturnNilWithoutFallback() throws {
        let missing: [[Any]] = [[role, NSNull(), try size()], [role, try position(), NSNull()],
                                [role, NSNull(), NSNull()]]
        for values in missing {
            let probe = Probe()
            #expect(try read(probe, values: values) == nil)
            #expect(probe.trace == ["verify", "copy", "verify"])
        }
    }

    @Test func corruptionNeverSnaps() throws {
        let p = try position(), s = try size()
        var corrupt = try malformed()
        corrupt += [[role, try position(x: .nan), s], [role, p, try size(width: .infinity)],
                    [role, p, try size(width: -400)]]
        for values in corrupt {
            let probe = Probe()
            var previous: CGRect? = frame
            let result = DragRelease.check(
                attempt: 0, expectedSize: frame.size, previous: &previous, live: { true },
                frame: { try read(probe, values: values) }, focused: { true },
                proven: { _, _ in Issue.record("Corrupt frame reached proof"); return true })
            #expect(result == .abort)
            #expect(probe.trace == ["verify", "copy", "verify"])
        }
    }
}

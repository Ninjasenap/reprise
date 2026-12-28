import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
struct DockObservationTests {
    private typealias Failure = DockConfirmation.Failure
    private struct OwnerLost: Error, Equatable {}
    private let role: CFTypeRef = kAXWindowRole as CFString
    private let yes: CFTypeRef = kCFBooleanTrue!
    private let no: CFTypeRef = kCFBooleanFalse!
    private let null: CFTypeRef = kCFNull!

    /// V verifies the owner. B reads the batch, R the role and M the minimized state.
    private func sample(_ slots: [CFTypeRef]?, _ status: AXError = .success,
                        failAt: Int? = nil, legacyRole: AXError = .success,
                        trace: String = "VBV") throws -> Bool {
        var log = ""
        var checks = 0
        defer { #expect(log == trace) }
        return try DockReadback.observe(verify: {
            log += "V"
            checks += 1
            if checks == failAt { throw OwnerLost() }
        }, copy: { keys in
            log += "B"
            #expect(keys == [kAXRoleAttribute, kAXMinimizedAttribute])
            return (status, slots.map { $0 as CFArray })
        }, legacy: { key in
            if key == kAXRoleAttribute {
                log += "R"
                return (legacyRole, legacyRole == .success ? role : nil)
            }
            #expect(key == kAXMinimizedAttribute)
            log += "M"
            return (.success, no)
        })
    }

    @Test func eachObservationUsesOneFreshBatch() throws {
        #expect(try sample([role, yes]) == true)
        #expect(try sample([role, no]) == false)
    }

    @Test func ownerLossPrecedesDecoding() {
        #expect(throws: OwnerLost()) { try sample(nil, failAt: 1, trace: "V") }
        for slots in [[role, yes], [role]] {
            #expect(throws: OwnerLost()) { try sample(slots, failAt: 2) }
        }
    }

    @Test func transientReadingsTimeOutWithoutFallback() {
        for status in [AXError.cannotComplete, .noValue] {
            #expect(throws: Failure.timeout) { try sample(nil, status) }
        }
        var transient = AXError.cannotComplete
        let embedded: CFTypeRef = AXValueCreate(.axError, &transient)!
        for slots in [[null, yes], [role, null], [embedded, yes], [role, embedded]] {
            #expect(throws: Failure.timeout) { try sample(slots) }
        }
    }

    @Test func malformedAndFatalReadingsNeverFallBack() {
        let one: CFTypeRef = NSNumber(value: Int32(1))
        let wrong: CFTypeRef = kAXButtonRole as CFString
        for slots in [[role], [wrong, yes], [role, one], [null, one]] {
            #expect(throws: Failure.invalidValue) { try sample(slots) }
        }
        #expect(throws: Failure.invalidValue) { try sample(nil) }
        #expect(throws: Failure.read(AXError.invalidUIElement.rawValue)) { try sample(nil, .invalidUIElement) }
        #expect(throws: Failure.read(AXError.notImplemented.rawValue)) { try sample([role, yes], .notImplemented) }
    }

    @Test func bufferlessFallbackGuardsEveryRead() throws {
        let trace = "VBVVRVVMV"
        #expect(try sample(nil, .notImplemented, trace: trace) == false)
        #expect(throws: Failure.timeout) {
            try sample(nil, .notImplemented, legacyRole: .cannotComplete, trace: trace)
        }
        let stops = ["V", "VBV", "VBVV", "VBVVRV", "VBVVRVV", trace]
        for (index, prefix) in stops.enumerated() {
            #expect(throws: OwnerLost()) {
                try sample(nil, .notImplemented, failAt: index + 1, trace: prefix)
            }
        }
    }
}

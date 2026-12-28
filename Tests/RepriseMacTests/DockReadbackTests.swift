import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
@Suite struct DockReadbackTests {
    private typealias Failure = DockConfirmation.Failure
    private let coreKeys = [kAXRoleAttribute, kAXMinimizedAttribute]
    private let restoreKeys = [kAXRoleAttribute, kAXMinimizedAttribute, kAXSubroleAttribute, "AXFullScreen"]
    private let role: CFTypeRef = kAXWindowRole as CFString
    private let standard: CFTypeRef = kAXStandardWindowSubrole as CFString
    private let dialog: CFTypeRef = kAXDialogSubrole as CFString
    private let yes: CFTypeRef = kCFBooleanTrue!
    private let no: CFTypeRef = kCFBooleanFalse!
    private let null: CFTypeRef = kCFNull!
    private let one: CFTypeRef = NSNumber(value: Int32(1))
    private let zero: CFTypeRef = NSNumber(value: Int32(0))

    private func embedded(_ error: AXError) -> CFTypeRef {
        var error = error
        return AXValueCreate(.axError, &error)!
    }

    /// Every sample must issue exactly one ordered batch and no legacy reads.
    private func batch(_ slots: [CFTypeRef]?, _ status: AXError = .success, restoring: Bool = false) throws -> Bool? {
        var calls: [[String]] = []
        var legacyCalls = 0
        defer {
            #expect(calls == [restoring ? restoreKeys : coreKeys])
            #expect(legacyCalls == 0)
        }
        return try DockReadback.read(restoring: restoring, copy: { keys in
            calls.append(keys)
            return (status, slots.map { $0 as CFArray })
        }, legacy: { _ in
            legacyCalls += 1
            return (.failure, nil)
        })
    }

    private func legacy(_ replies: [String: (AXError, CFTypeRef?)], restoring: Bool = false,
                        onRead: (String) -> Void = { _ in }) throws -> Bool? {
        try DockReadback.read(restoring: restoring, copy: { _ in (.notImplemented, nil) }, legacy: { key in
            onRead(key)
            return replies[key] ?? (.failure, nil)
        })
    }

    @Test func readsTrueBooleansInOneBatch() throws {
        #expect(try batch([role, yes]) == true)
        #expect(try batch([role, no]) == false)
        #expect(try batch([role, yes, standard, no], restoring: true) == true)
        #expect(try batch([role, no, standard, no], restoring: true) == false)
    }

    @Test func transientBatchesAndCoreSlotsAreInconclusive() throws {
        for status in [AXError.cannotComplete, .noValue] {
            #expect(try batch(nil, status) == nil)
        }
        for slot in [null, embedded(.cannotComplete), embedded(.noValue)] {
            #expect(try batch([slot, yes]) == nil)
            #expect(try batch([role, slot]) == nil)
            #expect(try batch([role, slot, one, one], restoring: true) == nil)
        }
    }

    @Test func fatalStatusesNeverFallBack() {
        for status in [AXError.invalidUIElement, .attributeUnsupported, .failure] {
            #expect(throws: Failure.read(status.rawValue)) { try batch(nil, status) }
        }
        #expect(throws: Failure.read(AXError.notImplemented.rawValue)) { try batch([role, yes], .notImplemented) }
        for error in [AXError.invalidUIElement, .attributeUnsupported, .notImplemented] {
            #expect(throws: Failure.read(error.rawValue)) { try batch([embedded(error), yes]) }
            #expect(throws: Failure.read(error.rawValue)) { try batch([role, embedded(error)]) }
            // A transient first slot must not hide a fatal second slot.
            #expect(throws: Failure.read(error.rawValue)) { try batch([null, embedded(error)]) }
        }
    }

    @Test func malformedCoreSlotsAndLengthsThrow() {
        let malformed: [[CFTypeRef]] = [[role, one], [role, zero], [role, role], [one, yes], [null, one], [one, null]]
        let short: [[CFTypeRef]] = [[], [role], [role, yes, standard]]
        for slots in malformed + short {
            #expect(throws: Failure.invalidValue) { try batch(slots) }
        }
        let restoreLengths: [[CFTypeRef]] = [[], [role, no], [role, no, standard], [role, no, standard, no, no]]
        for slots in restoreLengths {
            #expect(throws: Failure.invalidValue) { try batch(slots, restoring: true) }
        }
        #expect(throws: Failure.invalidValue) { try batch(nil) }
    }

    @Test func visibleRestoreRequiresStandardNonFullScreenWindow() throws {
        let pending: [[CFTypeRef]] = [[dialog, no], [standard, yes], [null, no], [standard, null],
                                      [embedded(.cannotComplete), no], [standard, embedded(.noValue)]]
        for slots in pending { #expect(try batch([role, no] + slots, restoring: true) == nil) }
        let malformed: [[CFTypeRef]] = [[one, no], [standard, zero], [dialog, one], [null, one]]
        for slots in malformed {
            #expect(throws: Failure.invalidValue) { try batch([role, no] + slots, restoring: true) }
        }
        let fatal = embedded(.invalidUIElement)
        for slots in [[fatal, no], [standard, fatal], [dialog, fatal], [null, fatal]] {
            #expect(throws: Failure.read(AXError.invalidUIElement.rawValue)) {
                try batch([role, no] + slots, restoring: true)
            }
        }
        // Restore-only slots are irrelevant while the window is still minimized.
        for slots in [[one, one], [fatal, fatal], [null, null]] {
            #expect(try batch([role, yes] + slots, restoring: true) == true)
        }
    }

    @Test func legacyReadsAreFreshAndFollowTheSamePolicy() throws {
        var keys: [String] = []
        for value in [yes, no] {
            let result = try legacy([kAXRoleAttribute: (.success, role),
                                     kAXMinimizedAttribute: (.success, value)]) { keys.append($0) }
            #expect(result == (value === yes))
        }
        #expect(keys == coreKeys + coreKeys)
        var visible: [String: (AXError, CFTypeRef?)] = [
            kAXRoleAttribute: (.success, role), kAXMinimizedAttribute: (.success, no),
            kAXSubroleAttribute: (.success, standard), "AXFullScreen": (.success, no)]
        keys = []
        #expect(try legacy(visible, restoring: true, onRead: { keys.append($0) }) == false)
        #expect(keys == restoreKeys)
        visible[kAXSubroleAttribute] = (.success, dialog)
        #expect(try legacy(visible, restoring: true) == nil)
        visible["AXFullScreen"] = (.success, zero)
        #expect(throws: Failure.invalidValue) { try legacy(visible, restoring: true) }
        visible[kAXMinimizedAttribute] = (.success, yes)
        #expect(try legacy(visible, restoring: true) == true)
        visible[kAXRoleAttribute] = (.cannotComplete, nil)
        #expect(try legacy(visible) == nil)
        visible[kAXMinimizedAttribute] = (.success, one)
        #expect(throws: Failure.invalidValue) { try legacy(visible) }
        visible[kAXMinimizedAttribute] = (.invalidUIElement, nil)
        #expect(throws: Failure.read(AXError.invalidUIElement.rawValue)) { try legacy(visible) }
    }
}

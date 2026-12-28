import ApplicationServices
@testable import RepriseMac
import Testing

struct DockConfirmationTests {
    private typealias Failure = DockConfirmation.Failure

    @Test(arguments: [true, false])
    func oneWriteDespiteTransientLossAndSlowAnimation(target: Bool) throws {
        var clock = ContinuousClock.now
        var pending: [Bool?] = [nil, !target, target, nil, target, target]
        var writes = 0
        try DockConfirmation.change(to: target, verifyOwner: {}, write: {
            writes += 1
            return .cannotComplete
        }, read: {
            guard !pending.isEmpty else { throw Failure.invalidValue }
            return pending.removeFirst()
        }, now: { clock }, pause: { clock += .milliseconds(100) })
        #expect(pending.isEmpty && writes == 1)
    }

    @Test func rejectionNeverConsultsAChangedState() {
        var writes = 0
        #expect(throws: Failure.write(AXError.attributeUnsupported.rawValue)) {
            try DockConfirmation.change(to: true, verifyOwner: {}, write: {
                writes += 1
                return .attributeUnsupported
            }, read: { Issue.record("Unexpected read"); return true })
        }
        #expect(writes == 1)
    }

    @Test func identityLossAfterAReadCannotConfirm() {
        var valid = true
        var writes = 0
        #expect(throws: Failure.invalidValue) {
            try DockConfirmation.change(to: true, verifyOwner: {
                if !valid { throw Failure.invalidValue }
            }, write: {
                writes += 1
                return .success
            }, read: { valid = false; return true })
        }
        #expect(writes == 1)
    }

    @Test func timeoutDoesNotReplay() {
        var clock = ContinuousClock.now
        var writes = 0
        #expect(throws: Failure.timeout) {
            try DockConfirmation.change(to: false, verifyOwner: {}, write: {
                writes += 1
                return .success
            }, read: { nil }, now: { clock }, pause: { clock += .milliseconds(200) })
        }
        #expect(writes == 1)
    }

    @Test func onlyMissingOrBusyReadCanBeRetried() throws {
        #expect(try DockConfirmation.sample(.cannotComplete, nil) == nil)
        #expect(try DockConfirmation.sample(.noValue, nil) == nil)
        #expect(throws: Failure.invalidValue) { _ = try DockConfirmation.sample(.success, nil) }
        for error: AXError in [.invalidUIElement, .apiDisabled, .attributeUnsupported, .illegalArgument] {
            #expect(throws: Failure.read(error.rawValue)) { _ = try DockConfirmation.sample(error, nil) }
        }
    }
}

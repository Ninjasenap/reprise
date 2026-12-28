import ApplicationServices
@testable import RepriseMac
import Testing

struct WindowDockPolicyTests {
    private func canRestoreDialog(_ policy: DockPolicy) -> Bool {
        policy.permits(minimizing: false, isMinimized: true, subrole: kAXDialogSubrole, fullScreen: false)
    }

    @Test func standardWindowsRequireAChangeOutsideFullScreen() {
        let policy = DockPolicy()
        for minimized in [false, true] {
            #expect(policy.permits(minimizing: !minimized, isMinimized: minimized,
                                   subrole: kAXStandardWindowSubrole, fullScreen: false))
            #expect(!policy.permits(minimizing: minimized, isMinimized: minimized,
                                    subrole: kAXStandardWindowSubrole, fullScreen: false))
            #expect(!policy.permits(minimizing: !minimized, isMinimized: minimized,
                                    subrole: kAXStandardWindowSubrole, fullScreen: true))
        }
    }

    @Test func observedMinimizationAloneNeverGrantsDialogAccess() {
        var policy = DockPolicy()
        #expect(!policy.pendingRestore && !canRestoreDialog(policy))
        policy.confirmed(minimized: true)
        #expect(!policy.pendingRestore && !canRestoreDialog(policy))
        #expect(!policy.permits(minimizing: true, isMinimized: false, subrole: kAXDialogSubrole, fullScreen: false))
    }

    @Test func acceptedOrUncertainHideAllowsOnlyThatHandleToRestore() {
        for status: AXError in [.success, .cannotComplete] {
            var owner = DockPolicy()
            let unrelated = DockPolicy()
            owner.recordWrite(minimizing: true, status: status)
            #expect(owner.pendingRestore && canRestoreDialog(owner))
            #expect(!canRestoreDialog(unrelated))
            owner.confirmed(minimized: true)
            #expect(canRestoreDialog(owner))
            #expect(!owner.permits(minimizing: false, isMinimized: true, subrole: kAXDialogSubrole, fullScreen: true))
            #expect(!owner.permits(minimizing: false, isMinimized: false, subrole: kAXDialogSubrole, fullScreen: false))
            for minimized in [false, true] {
                #expect(!owner.permits(minimizing: true, isMinimized: minimized, subrole: kAXDialogSubrole, fullScreen: false))
            }
            owner.recordWrite(minimizing: false, status: .success)
            #expect(owner.pendingRestore)
            owner.confirmed(minimized: false)
            #expect(!owner.pendingRestore && !canRestoreDialog(owner))
        }
    }

    @Test func lateHideKeepsRecoveryUntilAManualRestoreIsObserved() {
        var policy = DockPolicy()
        policy.recordWrite(minimizing: true, status: .cannotComplete)
        policy.observe(minimized: false)
        #expect(policy.pendingRestore && !policy.observedHide)
        policy.observe(minimized: true)
        #expect(canRestoreDialog(policy))
        policy.observe(minimized: false)
        #expect(!policy.pendingRestore)
        policy.observe(minimized: true)
        #expect(!canRestoreDialog(policy))
    }

    @Test func hardFailuresNeitherGrantNorDiscardARecovery() {
        for error: AXError in [.failure, .attributeUnsupported, .apiDisabled, .invalidUIElement, .illegalArgument] {
            var policy = DockPolicy()
            policy.recordWrite(minimizing: true, status: error)
            #expect(!policy.pendingRestore && !canRestoreDialog(policy))
            policy.recordWrite(minimizing: true, status: .success)
            policy.recordWrite(minimizing: false, status: error)
            #expect(policy.pendingRestore && canRestoreDialog(policy))
        }
    }

    @Test func manualRestoreClearsTheExceptionBeforeALaterMinimization() {
        var policy = DockPolicy()
        policy.recordWrite(minimizing: true, status: .cannotComplete)
        policy.confirmed(minimized: true)
        policy.confirmed(minimized: false)
        policy.confirmed(minimized: true)
        #expect(!policy.pendingRestore && !canRestoreDialog(policy))
    }

    @Test func pendingRestoreDoesNotPermitOtherSubroles() {
        var policy = DockPolicy()
        policy.recordWrite(minimizing: true, status: .success)
        for role in ["AXSystemDialog", "AXFloatingWindow", "AXSheet", "AXDialog ", ""] {
            for minimized in [false, true] {
                #expect(!policy.permits(minimizing: !minimized, isMinimized: minimized, subrole: role, fullScreen: false))
            }
        }
    }
}

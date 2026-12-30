import RepriseCore
@testable import RepriseMac
import Testing

@MainActor
struct VisibilityPreflightTests {
    private final class Handle {}
    private final class SyntheticError: Error {}

    enum Step: Hashable { case candidate, surfaces, recheck, verified, write }

    enum Fault: CaseIterable, Sendable {
        case synthetic, ineligible
        var error: any Error { self == .synthetic ? SyntheticError() : VisibilityFailure.ineligible }
    }

    @MainActor private final class Recorder {
        let handle = Handle()
        var steps: [Step] = []
        var candidate = true
        var surfaces = true
        var errors: [Step: any Error] = [:]
        var duringScan: (Recorder) -> Void = { _ in }

        private func record(_ step: Step) throws {
            steps.append(step)
            if let error = errors[step] { throw error }
        }

        func run(hiding: Bool = true) throws -> Handle {
            let result = try VisibilityPreflight.application(
                hiding: hiding,
                candidate: {
                    try record(.candidate)
                    return candidate
                },
                surfaces: {
                    duringScan(self)
                    try record(.surfaces)
                    return surfaces
                },
                recheck: { try record(.recheck) },
                verified: {
                    try record(.verified)
                    return handle
                }
            )
            steps.append(.write) // Simulate the caller's write only after successful preflight.
            return result
        }
    }

    @Test func revealBypassesEligibilityAndReturnsOriginalHandle() throws {
        let recorder = Recorder()
        recorder.candidate = false
        recorder.errors = [.surfaces: SyntheticError(), .recheck: SyntheticError()]
        #expect(try recorder.run(hiding: false) === recorder.handle)
        #expect(recorder.steps == [.verified, .write])
    }

    /// The caller writes only after the preflight, so a failure there proves that nothing was sent. The reason
    /// itself is passed on unchanged.
    @Test func revealRefusedBeforeTheWriteCarriesTheExactError() {
        let recorder = Recorder(), original = SyntheticError()
        recorder.errors[.verified] = original
        do {
            _ = try recorder.run(hiding: false)
            Issue.record("A reveal must propagate verification errors")
        } catch {
            #expect((error as? UnissuedChange)?.cause as? SyntheticError === original)
            #expect((error as? UnissuedChange)?.outOfTheWay == false)
        }
        recorder.errors[.verified] = VisibilityFailure.ineligible
        #expect(throws: UnissuedChange.self) { try recorder.run(hiding: false) }
        #expect(recorder.steps == [.verified, .verified])
    }

    @Test func hidingChecksOnceInOrder() throws {
        let recorder = Recorder()
        #expect(try recorder.run() === recorder.handle)
        #expect(recorder.steps == [.candidate, .surfaces, .recheck, .verified, .write])
    }

    @Test func falseCandidateStopsImmediately() {
        let recorder = Recorder()
        recorder.candidate = false
        #expect(throws: VisibilityFailure.ineligible) { try recorder.run() }
        #expect(recorder.steps == [.candidate])
    }

    @Test func stableSurfaceMismatchAllowsFallbackOnlyAfterFinalVerification() {
        let recorder = Recorder()
        recorder.surfaces = false
        #expect(throws: VisibilityFailure.ineligible) { try recorder.run() }
        #expect(recorder.steps == [.candidate, .surfaces, .recheck, .verified])
    }

    @Test(arguments: [Step.candidate, .surfaces, .recheck, .verified], Fault.allCases)
    func thrownChecksNeverPermitFallback(step: Step, fault: Fault) {
        let recorder = Recorder()
        recorder.errors[step] = fault.error
        #expect(throws: VisibilityFailure.notAttempted) { try recorder.run() }
        switch step {
        case .candidate: #expect(recorder.steps == [.candidate])
        case .recheck: #expect(recorder.steps == [.candidate, .surfaces, .recheck])
        default: #expect(recorder.steps == [.candidate, .surfaces, .recheck, .verified])
        }
    }

    @Test(arguments: [Step.recheck, .verified], Fault.allCases)
    func lateFailureOverridesSurfaceMismatch(step: Step, fault: Fault) {
        let recorder = Recorder()
        recorder.duringScan = { scan in
            scan.surfaces = false
            scan.errors[step] = fault.error
        }
        #expect(throws: VisibilityFailure.notAttempted) { try recorder.run() }
        let prefix: [Step] = [.candidate, .surfaces, .recheck]
        #expect(recorder.steps == (step == .verified ? prefix + [.verified] : prefix))
    }
}

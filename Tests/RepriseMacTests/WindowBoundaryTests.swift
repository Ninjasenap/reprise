import AppKit
@testable import RepriseMac
import Testing

struct WindowBoundaryTests {
    @Test func onlyTheLiveFixtureCanHaveAnUnsettledLaunchDate() {
        let launch = Date(timeIntervalSinceReferenceDate: 1)
        let other = Date(timeIntervalSinceReferenceDate: 2)
        #expect(ManagedWindow.lifetimeMatches(nil, current: launch, childStillRunning: true))
        #expect(!ManagedWindow.lifetimeMatches(launch, current: launch, childStillRunning: false))
        #expect(!ManagedWindow.lifetimeMatches(nil, current: nil, childStillRunning: nil))
        #expect(!ManagedWindow.lifetimeMatches(nil, current: launch, childStillRunning: nil))
        #expect(!ManagedWindow.lifetimeMatches(launch, current: other, childStillRunning: nil))
        #expect(ManagedWindow.lifetimeMatches(launch, current: launch, childStillRunning: nil))
    }

    @Test func applicationLabelsStayOnOneLine() {
        for label: String? in [nil, "", "   ", "X\nOK", "\u{202E}Test", String(repeating: "A", count: 65)] {
            #expect(ManagedWindow.displayName(label) == "App")
        }
        #expect(ManagedWindow.displayName("Microsoft Edge") == "Microsoft Edge")
        #expect(ManagedWindow.displayName("Förhandsvisning") == "Förhandsvisning")
    }

    @Test @MainActor func geometryRejectsNonFiniteAndEmptyTargets() {
        let good = CGRect(x: -1536, y: 0, width: 1536, height: 1410)
        #expect(ManagedWindow.valid(good))
        #expect(!ManagedWindow.valid(.zero))
        #expect(!ManagedWindow.valid(CGRect(x: CGFloat.nan, y: 0, width: 20, height: 20)))
        #expect(!ManagedWindow.valid(CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 20)))
        let flipped = ManagedWindow.flipped(good, primaryTop: 1080)
        #expect(ManagedWindow.flipped(flipped, primaryTop: 1080) == good)
    }
}

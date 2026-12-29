import ApplicationServices
import Testing
@testable import RepriseMac

@MainActor
struct FocusWatchTests {
    /// A minimized window is not a change of focus, even though one follows.
    @Test func minimizingIsReportedOnItsOwn() {
        var events: [String] = []
        let watch = FocusWatch(minimized: { events.append("minimized") }, changed: { events.append($0 ? "restored" : "changed") })
        for name in [kAXFocusedWindowChangedNotification, kAXWindowMiniaturizedNotification,
                     kAXWindowDeminiaturizedNotification] {
            watch.report(name)
        }
        #expect(events == ["changed", "minimized", "restored"])
    }
}

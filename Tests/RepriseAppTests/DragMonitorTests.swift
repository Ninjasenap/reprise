import Testing
@testable import RepriseApp

@MainActor
struct DragMonitorTests {
    @MainActor
    private final class FakeMonitor {
        var monitoring = false
        var startSucceeds = true
        private(set) var starts = 0
        private(set) var stops = 0

        func check(trusted: Bool) {
            AppDelegate.syncDragMonitor(
                trusted: trusted,
                monitoring: monitoring,
                start: {
                    starts += 1
                    monitoring = startSucceeds
                },
                stop: {
                    stops += 1
                    monitoring = false
                }
            )
        }
    }

    @Test("A failed start is retried until it succeeds")
    func retriesAfterFailedStart() {
        let fake = FakeMonitor()
        fake.startSucceeds = false
        fake.check(trusted: true)
        #expect(fake.starts == 1)
        #expect(!fake.monitoring)

        fake.startSucceeds = true
        fake.check(trusted: true)
        #expect(fake.starts == 2)
        #expect(fake.monitoring)

        fake.check(trusted: true)
        #expect(fake.starts == 2)
        #expect(fake.stops == 0)
    }

    @Test("Lost trust stops an active monitor once")
    func stopsOnceWhenTrustIsLost() {
        let fake = FakeMonitor()
        fake.monitoring = true
        fake.check(trusted: false)
        fake.check(trusted: false)
        #expect(fake.stops == 1)
        #expect(fake.starts == 0)
        #expect(!fake.monitoring)
    }

    @Test("Matching state does nothing", arguments: [true, false])
    func leavesMatchingStateAlone(active: Bool) {
        let fake = FakeMonitor()
        fake.monitoring = active
        fake.check(trusted: active)
        #expect(fake.starts == 0)
        #expect(fake.stops == 0)
        #expect(fake.monitoring == active)
    }
}

import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

/// Injected answers only. No test asks macOS for anything or reads a privacy setting.
@MainActor
struct AccessRequestTests {
    @MainActor
    private final class System {
        var trusted = false
        var asked = 0
    }

    private func request(_ system: System, _ arguments: [String] = ["Reprise"]) -> AccessRequest {
        AccessRequest(arguments: arguments, interval: .milliseconds(5),
                      trusted: { system.trusted }, ask: { system.asked += 1 })
    }

    @Test func asksOncePerLaunchAndOnlyWhenAccessIsMissing() {
        let system = System(), access = request(system)
        #expect(access.requestAtLaunch() && !access.requestAtLaunch() && system.asked == 1)
        let granted = System()
        granted.trusted = true
        #expect(!request(granted).requestAtLaunch() && granted.asked == 0)
        #expect(request(System(), ["Reprise", "--quiet"]).requestAtLaunch())
    }

    @Test(arguments: ["--check-access", "--check-dial", "--fixture-window", "--preview-layout", "--configuration-schema"])
    func diagnosticModesNeverAsk(mode: String) {
        let system = System()
        #expect(!request(system, ["Reprise", mode]).requestAtLaunch() && system.asked == 0)
    }

    @Test func aGrantIsNoticedOnceWithoutARestart() async throws {
        let system = System(), access = request(system)
        var granted = 0
        access.waitForGrant { granted += 1 }
        access.waitForGrant { granted += 1 }
        try await Task.sleep(for: .milliseconds(30))
        #expect(granted == 0)
        system.trusted = true
        for _ in 0..<200 where granted == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(granted == 1)
        // Losing access later starts a new wait.
        system.trusted = false
        access.waitForGrant { granted += 1 }
        system.trusted = true
        for _ in 0..<200 where granted == 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(granted == 2 && system.asked == 0)
    }

    @Test func aStoppedWaitReportsNothing() async throws {
        let system = System(), access = request(system)
        var granted = 0
        access.waitForGrant { granted += 1 }
        access.stopWaiting()
        system.trusted = true
        try await Task.sleep(for: .milliseconds(40))
        #expect(granted == 0)
    }

    // MARK: Access that is taken away

    @Test func onlyAChangeOfAccessCounts() {
        #expect(AccessChange.of(trusted: true, wasTrusted: false) == .granted)
        #expect(AccessChange.of(trusted: false, wasTrusted: true) == .lost)
        #expect(AccessChange.of(trusted: true, wasTrusted: true) == nil)
        #expect(AccessChange.of(trusted: false, wasTrusted: false) == nil)
    }

    /// The watches on other apps are made anew at a grant only if the loss before it was seen.
    @Test func aLossIsNoticedOnceWithoutAShortcutOrMenu() async throws {
        let system = System()
        system.trusted = true
        let watch = AccessLossWatch(interval: .milliseconds(5), trusted: { system.trusted })
        var lost = 0
        watch.waitForLoss { lost += 1 }
        watch.waitForLoss { lost += 1 }
        try await Task.sleep(for: .milliseconds(30))
        #expect(lost == 0)
        system.trusted = false
        for _ in 0..<200 where lost == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(lost == 1)
        // Nothing to lose without access.
        watch.waitForLoss { lost += 1 }
        try await Task.sleep(for: .milliseconds(30))
        #expect(lost == 1)
        // A new grant starts a new wait.
        system.trusted = true
        watch.waitForLoss { lost += 1 }
        system.trusted = false
        for _ in 0..<200 where lost == 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(lost == 2)
    }

    @Test func aStoppedWaitForLossReportsNothing() async throws {
        let system = System()
        system.trusted = true
        let watch = AccessLossWatch(interval: .milliseconds(5), trusted: { system.trusted })
        var lost = 0
        watch.waitForLoss { lost += 1 }
        watch.stopWaiting()
        system.trusted = false
        try await Task.sleep(for: .milliseconds(40))
        #expect(lost == 0)
    }

    @Test func settingsLinksNameTheExactPages() {
        let base = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?"
        #expect(PrivacySettings.control.url?.absoluteString == base + "Privacy_Accessibility")
    }
}

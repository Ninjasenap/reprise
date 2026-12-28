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

    @Test func settingsLinksNameTheExactPages() {
        let base = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?"
        #expect(PrivacySettings.control.url?.absoluteString == base + "Privacy_Accessibility")
        #expect(PrivacySettings.files.url?.absoluteString == base + "Privacy_FilesAndFolders")
    }

    // MARK: Edge folder

    @Test func edgeFolderIsExplainedOnceAndRemembered() throws {
        let name = "test.reprise." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = EdgeFolderAccess(defaults: defaults)
        #expect(first.needsExplanation && EdgeFolderAccess(defaults: defaults).needsExplanation)
        first.explained()
        #expect(!first.needsExplanation && !EdgeFolderAccess(defaults: defaults).needsExplanation)
        #expect(first.shouldNotice() && !first.shouldNotice())
    }

    @Test func onlyADenialCountsAsBlockedUntilAnAccessSucceeds() {
        let access = EdgeFolderAccess()
        #expect(!access.record(ProfileLauncher.Failure.directory) && !access.blocked)
        #expect(access.record(ProfileLauncher.Failure.blocked) && access.blocked)
        #expect(!access.record(ProfilePicker.Failure.missing) && access.blocked)
        access.record(nil)
        #expect(!access.blocked)
        #expect(access.record(ProfilePicker.Failure.blocked) && access.blocked)
    }
}

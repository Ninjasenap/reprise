import Foundation
import Testing
@testable import RepriseCore

/// C1. Read only the manifests of two named installations. Do not launch either app.
struct InstalledIdentityTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["REPRISE_TEST_INSTALLS"] == "1"))
    func unboundInstalledAppsCannotRouteChat() throws {
        let apps = try ["ChatGPT", "Codex"].map { name in
            let root = URL(fileURLWithPath: "/Applications", isDirectory: true)
                .appendingPathComponent(name + ".app", isDirectory: true).resolvingSymlinksInPath()
            let data = try Data(contentsOf: root.appendingPathComponent("Contents/Info.plist"))
            let info = try PropertyListSerialization.propertyList(from: data, format: nil)
            let identifier = try #require((info as? [String: Any])?["CFBundleIdentifier"] as? String)
            return try #require(InstalledApp(canonicalURL: root, bundleID: identifier))
        }
        try #require(apps[0].installURL != apps[1].installURL)
        let sameID = apps[0].bundleID == apps[1].bundleID
        #expect(throws: sameID ? AppLinkFailure.collision : AppLinkFailure.unbound) {
            try AppLink.resolve(bundleID: apps[0].bundleID, binding: nil, candidates: apps,
                                requirement: nil, evidence: nil)
        }
        print(sameID ? "C1 · Shared bundle ID, routing blocked." : "C1 · Distinct bundle IDs, no verified binding.")
    }
}

import AppKit
import Foundation
import Testing
@testable import RepriseApp

/// Finder, Safari and Apple's other apps outside the folders that the user sees. The real bundles are only read.
struct SystemLocationTests {
    private static let core = "/System/Library/CoreServices"
    private static let cryptex = "/System/Volumes/Preboot/Cryptexes/App/System/Applications"

    private func allowed(_ path: String) -> Bool {
        LinkPolicy.isStandardLocation(URL(fileURLWithPath: path, isDirectory: true), home: "/Users/test")
    }

    @Test func finderAndSafariLieInFoldersOfTheirOwn() {
        for path in [Self.core + "/Finder.app", Self.core + "/Applications/One.app",
                     Self.cryptex + "/One.app", Self.cryptex + "/Utilities/One.app"] {
            #expect(allowed(path), "\(path)")
        }
        #expect(LinkPolicy.finder == Self.core + "/Finder.app" && LinkPolicy.finderID == "com.apple.finder")
    }

    /// About a hundred helpers lie beside Finder. A saved link must never bring one of them back.
    @Test func besideFinderNothingElseCounts() {
        for path in [Self.core + "/One.app", Self.core + "/Dock.app", Self.core + "/finder.app",
                     Self.core + "/Finder.app.app", Self.core + "/Finder 2.app", Self.core + "/Finder.app/Contents/One.app",
                     Self.core + "/Sub/Finder.app"] {
            #expect(!allowed(path), "\(path)")
        }
    }

    @Test func anAppInsideAnotherBundleNeverQualifies() {
        for path in [Self.core + "/Finder.app/Contents/Applications/Two.app",
                     Self.core + "/Applications/One.app/Contents/Helpers/Two.app",
                     Self.cryptex + "/One.app/Contents/Two.app", Self.cryptex + "/Suite.APP/Two.app"] {
            #expect(!allowed(path), "\(path)")
        }
    }

    /// Beside Finder lie about a hundred helpers, but no folders of apps other than `Applications`.
    @Test func onlyTheTwoLevelsOfCoreServicesCount() {
        for path in [Self.core + "/Sub/One.app", Self.core + "/Applications/Sub/One.app", Self.core,
                     Self.core + "/Applications", Self.core + "/.app", Self.core + "/One",
                     "/System/Library/One.app", "/System/Library/Frameworks/One.app"] {
            #expect(!allowed(path), "\(path)")
        }
    }

    @Test func aPathThatOnlyLooksAlikeIsRefused() {
        for path in ["/System/Library/CoreServicesX/Finder.app", "/System/Library/CoreServices X/Applications/One.app",
                     "/Users/test/System/Library/CoreServices/Finder.app",
                     "/Users/test" + Self.cryptex + "/One.app", "/Volumes/Disk" + Self.core + "/Finder.app",
                     "/Volumes/Disk" + Self.cryptex + "/One.app", "/system/library/coreservices/Finder.app",
                     "/System/Library/CoreServices/applications/One.app",
                     // The same folder through the link that macOS keeps beside it.
                     "/System/Cryptexes/App/System/Applications/One.app",
                     "/System/Volumes/Preboot/Cryptexes/OS/System/Applications/One.app",
                     "/System/Volumes/Preboot/Cryptexes/App/One.app",
                     "/System/Volumes/Preboot/Cryptexes/App/System/ApplicationsX/One.app",
                     "/System/Volumes/Data/Applications/One.app"] {
            #expect(!allowed(path), "\(path)")
        }
    }

    // MARK: The real bundles

    @Test(arguments: [
        ("com.apple.finder", core + "/Finder.app", "Finder"),
        ("com.apple.archiveutility", core + "/Applications/Archive Utility.app", "Archive Utility"),
        ("com.apple.Safari", cryptex + "/Safari.app", "Safari"),
    ])
    func appleAppsThereCanHaveASavedLink(id: String, path: String, name: String) throws {
        // Safari and Archive Utility have had other places in earlier versions of macOS.
        guard name == "Finder" || FileManager.default.fileExists(atPath: path) else { return }
        let url = URL(fileURLWithPath: path)
        #expect(LinkPolicy.allows(id) && LinkPolicy.isStandardLocation(url))
        #expect(LinkRefusal.check(pinned: false, reserved: false, bundleID: id, regular: true,
                                  standardLocation: LinkPolicy.isStandardLocation(url)) == nil)
        let app = try ResumeSignature.identify(bundleID: id, at: url)
        #expect(app.team.isEmpty && !app.isLocal && app.requirement.contains("anchor apple"))
        #expect(try ResumeSignature.verify(app, at: url).name == name)
        // Finder runs in every session with a desktop. The others are checked only if they happen to be open.
        for process in NSRunningApplication.runningApplications(withBundleIdentifier: id)
        where process.bundleURL?.path == path {
            #expect(try ResumeSignature.captureLink(bundleID: id, at: url, pid: process.processIdentifier) == app)
        }
    }

    /// Only Finder itself is accepted at Finder's place, and none of the helpers beside it.
    @Test func aHelperBesideFinderIsRefused() throws {
        let finder = URL(fileURLWithPath: Self.core + "/Finder.app")
        for id in ["com.apple.dock", "com.apple.Finder", "test.synthetic.finder"] {
            #expect(throws: ResumeFailure.location, "\(id)") { try ResumeSignature.identify(bundleID: id, at: finder) }
        }
        let dock = URL(fileURLWithPath: Self.core + "/Dock.app")
        guard FileManager.default.fileExists(atPath: dock.path) else { return }
        #expect(!LinkPolicy.isStandardLocation(dock) && LinkPolicy.resolved(dock) == nil)
        #expect(throws: ResumeFailure.location) { try ResumeSignature.identify(bundleID: "com.apple.dock", at: dock) }
    }

    /// `/Applications/Safari.app` is a link to the real bundle. The real place is the one that is checked and opened.
    @Test func theLinkToSafariLeadsToItsRealPlace() throws {
        let link = "/Applications/Safari.app", real = Self.cryptex + "/Safari.app", id = "com.apple.Safari"
        guard FileManager.default.fileExists(atPath: real),
              let found = realpath(link, nil).map({ pointer in
                  defer { free(pointer) }
                  return String(cString: pointer)
              }), found == real else { return }
        let url = URL(fileURLWithPath: link)
        #expect(LinkPolicy.resolved(url)?.path == real)
        let app = try ResumeSignature.identify(bundleID: id, at: url)
        #expect(app == (try ResumeSignature.identify(bundleID: id, at: URL(fileURLWithPath: real))))
        #expect(try ResumeSignature.verify(app, at: url).url.path == real)
    }

    /// A path without a link is taken as it is written. One with a link counts only if it leads to where Safari lies.
    @Test func aLinkIsFollowedOnlyIntoTheFolderWhereSafariLies() throws {
        try withHome { home in
            let apps = home.appendingPathComponent("Applications", isDirectory: true)
            let one = try bundle(apps.appendingPathComponent("One.app"), "test.one")
            let outside = try bundle(home.appendingPathComponent("Elsewhere/Two.app"), "test.two")
            func resolved(_ url: URL) -> URL? { LinkPolicy.resolved(url, home: home.path) }
            #expect(resolved(one) == one)
            // A bundle that is missing is refused later, when it is read.
            let missing = apps.appendingPathComponent("Missing.app", isDirectory: true)
            #expect(resolved(missing) == missing)
            #expect(resolved(outside) == nil)

            // To a place that the user can change: beside it, outside the folders, and through a folder.
            let twin = apps.appendingPathComponent("Twin.app"), away = apps.appendingPathComponent("Away.app")
            let folder = apps.appendingPathComponent("Folder", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: twin, withDestinationURL: one)
            try FileManager.default.createSymbolicLink(at: away, withDestinationURL: outside)
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: outside.deletingLastPathComponent())
            for link in [twin, away, folder.appendingPathComponent("Two.app")] {
                #expect(resolved(link) == nil, "\(link.lastPathComponent)")
            }
            // To Apple's apps on the read-only system volume, other than where Safari lies.
            let system = apps.appendingPathComponent("System.app")
            try FileManager.default.createSymbolicLink(
                at: system, withDestinationURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
            #expect(resolved(system) == nil)

            let safari = URL(fileURLWithPath: Self.cryptex + "/Safari.app", isDirectory: true)
            guard FileManager.default.fileExists(atPath: safari.path) else { return }
            let browser = apps.appendingPathComponent("Browser.app")
            try FileManager.default.createSymbolicLink(at: browser, withDestinationURL: safari)
            #expect(resolved(browser)?.path == safari.path)
            // Nothing outside the application folders is read, wherever it leads.
            let stray = home.appendingPathComponent("Elsewhere/Browser.app")
            try FileManager.default.createSymbolicLink(at: stray, withDestinationURL: safari)
            #expect(resolved(stray) == nil)
            #expect(LinkPolicy.resolved(URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications/Safari.app")) == nil)
        }
    }

    // MARK: Opening

    /// Finder runs in every session, and a request to open it makes a new window. Reprise never opens it, also not
    /// when it seems to be closed.
    @MainActor @Test func finderIsNeverOpened() async throws {
        #expect(!LinkPolicy.opens("com.apple.finder") && !LinkPolicy.opens("COM.Apple.Finder"))
        #expect(LinkPolicy.opens("com.apple.Safari") && LinkPolicy.opens("com.apple.finder.sync") && LinkPolicy.opens(nil))

        @MainActor final class Probe { var verified: [String] = [], opened: [String] = [] }
        let probe = Probe()
        let finder = try #require(LinkApp(bundleID: "com.apple.finder", team: "",
                                          requirement: "identifier \"com.apple.finder\" and anchor apple"))
        let other = try #require(LinkApp.local("test.synthetic.one"))
        let target = ResumeTarget(
            url: URL(fileURLWithPath: "/Applications/Synthetic.app"),
            executable: URL(fileURLWithPath: "/Applications/Synthetic.app/Contents/MacOS/Synthetic"),
            stamp: .init(bundleDevice: 0, bundleInode: 0, device: 0, inode: 0, size: 0, seconds: 0, nanoseconds: 0))
        let runner = ResumeRunner(running: { _ in false }, verify: { app in
            probe.verified.append(app.bundleID)
            return target
        }, open: { app, _ in
            probe.opened.append(app.bundleID)
            return nil
        })
        let result = await runner.run([finder, other], stillCurrent: { true }, link: { _, _ in true })
        #expect(probe.verified == ["test.synthetic.one"] && probe.opened == ["test.synthetic.one"])
        #expect(result == ResumeRunner.Result(opened: ["Synthetic"]))
        #expect(!runner.isPending(finder.appKey))
    }

    // MARK: The catalogue

    @Test func theCatalogueReadsEveryFolderThatThePolicyAllows() {
        let home = "/Users/test"
        let sources = AssistantApps.sources(home: home)
        #expect(sources.map(\.folder) == ["/Applications", home + "/Applications", "/System/Applications", Self.cryptex,
                                          Self.core + "/Applications", Self.core])
        // Only Finder from among the helpers.
        #expect(sources.map(\.names) == [nil, nil, nil, nil, nil, ["Finder.app"]])
        for source in sources {
            for name in source.names ?? ["One.app"] {
                #expect(LinkPolicy.isStandardLocation(URL(fileURLWithPath: source.folder + "/" + name), home: home))
            }
        }
    }

    /// A temporary tree with property lists only. No bundle in it can run.
    @Test func theCatalogueTakesOnlyTheNamedAppFromAFolderOfHelpers() throws {
        try withHome { root in
            func bundle(_ path: String, _ id: String, _ extra: [String: Any] = [:]) throws {
                _ = try self.bundle(root.appendingPathComponent(path), id, extra)
            }
            try bundle("Applications/One.app", "test.one")
            try bundle("Applications/Suite/Two.app", "test.two")
            try bundle("Applications/One.app/Contents/Helpers/Inner.app", "test.inner")
            try bundle("Applications/Daemon.app", "test.daemon", ["LSBackgroundOnly": true])
            try bundle("Applications/Bar.app", "test.bar", ["LSUIElement": true])
            try bundle("Core/Finder.app", "test.finder")
            try bundle("Core/Helper.app", "test.helper")
            try bundle("Core/Sub/Deep.app", "test.deep")
            try bundle("Core/Applications/Tool.app", "test.tool")
            try bundle("Cryptex/Browser.app", "test.browser")
            // Both copies count, but a link to the same bundle as the browser does not add another entry.
            try bundle("Cryptex/One.app", "test.one")
            let browser = root.appendingPathComponent("Cryptex/Browser.app", isDirectory: true)
            let link = root.appendingPathComponent("Applications/Browser.app")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: browser)

            let base = root.path
            let sources: [AssistantApps.Source] = [
                .init(folder: base + "/Applications"), .init(folder: base + "/Missing"), .init(folder: base + "/Cryptex"),
                .init(folder: base + "/Core/Applications"), .init(folder: base + "/Core", names: ["Finder.app", "Gone.app"]),
            ]
            let found = AssistantApps.installed(from: sources) { $0.path == link.path ? browser : $0 }
            #expect(found.map(\.bundleID) == ["test.bar", "test.browser", "test.finder", "test.one", "test.one", "test.tool", "test.two"])
            #expect(found.map(\.name) == ["Bar", "Browser", "Finder", "One", "One", "Tool", "Two"])
            #expect(found.map(\.menuBar) == [true, false, false, false, false, false, false])
            let copies = found.filter { $0.bundleID == "test.one" }
            #expect(copies.map(\.url.path) == [base + "/Applications/One.app", base + "/Cryptex/One.app"])
            #expect(found.first { $0.bundleID == "test.browser" }?.url.path.hasSuffix("/Cryptex/Browser.app") == true)
            // The policy has the last word.
            let tool = AssistantApps.installed(from: sources) { $0.lastPathComponent == "Tool.app" ? $0 : nil }
            #expect(tool.map(\.bundleID) == ["test.tool"])
        }
    }

    /// A link in an application folder is not an app there. Only the link to Safari is followed, to its real place.
    @Test func theCatalogueFollowsNoLinkToAPlaceThatTheUserCanChange() throws {
        try withHome { home in
            let apps = home.appendingPathComponent("Applications", isDirectory: true)
            let shown = apps.appendingPathComponent("Shown", isDirectory: true)
            let one = try bundle(shown.appendingPathComponent("One.app"), "test.one")
            // An app in an application folder that is not read here, and one outside the folders.
            let hidden = try bundle(apps.appendingPathComponent("Hidden/Two.app"), "test.two")
            let outside = try bundle(home.appendingPathComponent("Elsewhere/Three.app"), "test.three")
            for (name, target) in [("Link.app", hidden), ("Away.app", outside), ("Twin.app", one),
                                   ("Folder", hidden.deletingLastPathComponent())] {
                try FileManager.default.createSymbolicLink(at: shown.appendingPathComponent(name), withDestinationURL: target)
            }
            let found = AssistantApps.installed(from: [.init(folder: shown.path)]) { LinkPolicy.resolved($0, home: home.path) }
            #expect(found.map(\.bundleID) == ["test.one"] && found.first?.url == one && found.first?.name == "One")
            let named = AssistantApps.installed(from: [.init(folder: shown.path, names: ["Link.app", "Away.app"])]) {
                LinkPolicy.resolved($0, home: home.path)
            }
            #expect(named.isEmpty)
        }
    }

    @Test func theCatalogueFollowsTheLinkToSafari() throws {
        let link = "/Applications/Safari.app", real = Self.cryptex + "/Safari.app"
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) != nil,
              FileManager.default.fileExists(atPath: real) else { return }
        let found = AssistantApps.installed(from: [.init(folder: "/Applications", names: ["Safari.app"])]) {
            LinkPolicy.resolved($0)
        }
        #expect(found.map(\.bundleID) == ["com.apple.Safari"] && found.first?.url.path == real)
    }

    // MARK: Helpers

    /// A bundle with a property list only. It cannot run.
    private func bundle(_ url: URL, _ id: String, _ extra: [String: Any] = [:]) throws -> URL {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"].merging(extra) { $1 }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return URL(fileURLWithPath: url.path, isDirectory: true)
    }

    /// A temporary folder that stands in for the user's home. Its real path, since `/var` is a link.
    private func withHome(_ body: (URL) throws -> Void) throws {
        let resolved = try #require(realpath(NSTemporaryDirectory(), nil))
        defer { free(resolved) }
        let home = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("reprise-places-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        try body(home)
    }

    /// Reads the folders of this Mac. Only Apple's apps are named, and nothing is printed.
    @Test func theCatalogueOfThisMacHoldsFinderAndSafari() {
        let entries = AssistantApps.installed()
        let finder = entries.first { $0.bundleID == "com.apple.finder" }
        #expect(finder?.url.path == Self.core + "/Finder.app")
        // None of the helpers beside Finder.
        let beside = entries.filter { $0.url.deletingLastPathComponent().path == Self.core }.count
        #expect(beside == 1)
        if FileManager.default.fileExists(atPath: Self.core + "/Applications/Archive Utility.app") {
            let listed = entries.contains { $0.bundleID == "com.apple.archiveutility" }
            #expect(listed)
        }
        if FileManager.default.fileExists(atPath: Self.cryptex + "/Safari.app") {
            let safari = entries.first { $0.bundleID == "com.apple.Safari" }
            #expect(safari?.url.path == Self.cryptex + "/Safari.app")
            let all = entries.allSatisfy { LinkPolicy.isStandardLocation($0.url) }
            #expect(all)
        }
    }
}

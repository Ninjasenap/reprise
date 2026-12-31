import AppKit
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
struct SharedBundleIDFlowTests {
    private let id = "test.synthetic.shared"
    private let one = "/Applications/One.app"
    private let two = "~/Applications/Two.app"

    private func rule(_ location: String, in workspace: UUID) throws -> DurableLink {
        let app = try #require(LinkApp.local(id, location: location))
        return try #require(DurableLink(app: app, workspaces: [workspace]))
    }

    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    @Test func boundLocationsIgnoreSiblingsAndNeverFallBackToThem() throws {
        try withRoot { root in
            let path = try #require(realpath(root.path, nil))
            defer { free(path) }
            let home = String(cString: path)
            let id = "test.synthetic.copies"
            let first = try #require(LinkApp.local(id, location: "~/Applications/One.app"))
            let second = try #require(LinkApp.local(id, location: "~/Applications/Nested/Two.app"))
            let legacy = try #require(LinkApp.local(id))
            let one = try #require(LinkPolicy.expandLocation(first.location, home: home))
            let two = try #require(LinkPolicy.expandLocation(second.location, home: home))
            for url in [one, two] {
                let contents = url.appendingPathComponent("Contents", isDirectory: true)
                try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
                let info = ["CFBundleIdentifier": id.uppercased(), "CFBundlePackageType": "APPL"]
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
            }
            let installed = [one, two]
            let sole = ResumeRunner.location(among: installed, home: home)
            #expect(sole == nil)
            #expect(ResumeRunner.location(among: [one, one], home: home) == one)
            #expect(ResumeRunner.location(among: [URL(fileURLWithPath: "/Applications/One.app"), two], home: home) == nil)
            #expect(ResumeRunner.location(for: first, home: home) == one)
            #expect(ResumeRunner.location(for: second, home: home, sole: { _ in one }) == two)
            #expect(ResumeRunner.location(for: legacy, home: home, sole: { _ in sole }) == nil)
            #expect(ResumeRunner.location(for: legacy, home: home, sole: { _ in one }) == one)

            // The manifests are real but contain no executable. Model running copies by their bundle URLs.
            func canonicalPath(_ url: URL) -> String? { LinkPolicy.canonicalLocation(of: url, home: home) }
            for (app, own, sibling) in [(first, one, two), (second, two, one)] {
                #expect(LinkedCopies.running(for: app, home: home).isEmpty)
                #expect(!LinkedCopies.needsNewInstance(for: app, home: home))
                let running = LinkedCopies.running(all: installed, key: app.appKey, isolated: { [] },
                                                   pid: { _ in 1 }, bundlePath: canonicalPath)
                #expect(running == [own])
                @MainActor func needsInstance(_ urls: [URL]) -> Bool {
                    LinkedCopies.needsNewInstance(all: urls, key: app.appKey, isolated: { [] },
                                                  pid: { _ in 1 }, bundlePath: canonicalPath)
                }
                #expect(needsInstance([sibling]))
                #expect(!needsInstance(installed) && !needsInstance([]))
            }
            let replaced = try #require(LinkApp.local("test.other", location: second.location))
            let missing = try #require(LinkApp.local(id, location: "~/Applications/Missing.app"))
            let linked = try #require(LinkApp.local(id, location: "~/Applications/Link.app"))
            let link = try #require(LinkPolicy.expandLocation(linked.location, home: home))
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: one)
            for invalid in [replaced, missing, linked] {
                #expect(ResumeRunner.location(for: invalid, home: home, sole: { _ in one }) == nil)
            }
        }
    }

    @Test func theDialAndSettingsShowTheSameCopiesButOnlySettingsShowsAmbiguity() throws {
        let project = try ProjectBook(names: ["Alfa", "Beta"]).projects[0]
        let first = try rule(one, in: project.id), second = try rule(two, in: project.id)
        let legacy = try rule("", in: project.id)
        let rules = [legacy, second, first]
        let names = [first.key: "One", second.key: "Two"]
        let icons = AppIcons { key in .init(name: names[key] ?? "Legacy", icon: NSImage()) }
        let apps = DialApp.arranged([second, first].map { link in
            DialApp(key: DialApp.key(appKey: link.key, pid: 1, isolated: []),
                    name: names[link.key] ?? "", bundleID: id, appKey: link.key)
        })
        let fan = DialItem(project: project, windows: []).adding(
            rules, running: { $0 == first.app }, removed: { _ in false }, icons: icons, soleLocation: { _ in nil })
        #expect(apps.map(\.name) == ["One", "Two"])
        #expect(apps.map(\.key) == [first.key.dialKey, second.key.dialKey])
        #expect(fan.windows.map(\.name) == apps.map(\.name))
        #expect(fan.windows.compactMap(\.key) == apps.map(\.key))
        #expect(fan.windows.map(\.running) == [true, false])
        let open = DialWindow(app: "One", bundleID: id, handle: NSObject(), appKey: first.key)
        let sole = DialItem(project: project, windows: [open]).adding(
            [legacy], running: { _ in true }, removed: { _ in false }, icons: icons, soleLocation: { _ in one })
        #expect(sole.windows.map(\.closed) == [false])

        // An active legacy rule without an open window still matches the running app's canonical key.
        let closedLegacy = DialItem(project: project, windows: []).adding(
            [legacy], running: { _ in true }, removed: { _ in false }, icons: icons, soleLocation: { _ in one })
        #expect(apps[0].isLinked(to: closedLegacy))

        let rows = AppDelegate.savedLinks(rules, projects: [project]) { _ in nil }
        #expect(Set(rows.map(\.id)).count == 3)
        #expect(rows.filter(\.ambiguousLegacy).map(\.key) == [legacy.key])
        #expect(Set(rows.filter { !$0.ambiguousLegacy }.map(\.key)) == [first.key, second.key])

        // Even with one sole copy installed, a legacy rule shadowed by an exact rule is ignored at restore and flagged in settings.
        let unlinkedExact = try #require(DurableLink(app: first.app, workspaces: [], excluded: [project.id]))
        let shadowed = RestoreRules.effective([legacy, unlinkedExact], soleKey: { _ in first.key })
        #expect(shadowed == [unlinkedExact])
        let legacyWithExact = AppDelegate.savedLinks([legacy, unlinkedExact], projects: [project]) { _ in
            URL(fileURLWithPath: one)
        }
        #expect(legacyWithExact.filter(\.ambiguousLegacy).map(\.key) == [legacy.key])
    }

    @Test func assistantEntriesKeepTheExactLocationEvenWhenTheBundleIsMissing() {
        for location in [one, two, "/Volumes/Synthetic/One.app"] {
            let key = AppKey(bundleID: id, location: location)
            let entry = AssistantApps.entry(of: key)
            #expect(entry.appKey == key)
            #expect(entry.location == location)
            #expect(AssistantApps.match(location, in: [entry]) == .found(entry))
        }
    }

    @Test func theAssistantUsesLegacyIdentityOnlyForAnUnambiguousInstallationWithoutAnExactRule() throws {
        let project = UUID()
        let first = try rule(one, in: project), second = try rule(two, in: project)
        let legacy = try rule("", in: project)
        let excluded = try #require(DurableLink(app: first.app, workspaces: [], excluded: [project]))
        let rules = [legacy, second, excluded]
        #expect(AssistantControl.rule(for: first.key, in: rules, soleKey: { _ in first.key }) == excluded)
        #expect(AssistantControl.rule(for: second.key, in: rules, soleKey: { _ in nil }) == second)
        #expect(AssistantControl.rule(for: first.key, in: [legacy], soleKey: { _ in first.key }) == legacy)
        #expect(AssistantControl.rule(for: second.key, in: [legacy], soleKey: { _ in first.key }) == nil)
        #expect(AssistantControl.rule(for: first.key, in: [legacy, second], soleKey: { _ in nil }) == nil)
    }

    @Test func theAssistantListsOnlyResolvedRulesAndKeepsTheOriginalSigner() throws {
        let project = UUID()
        let first = try rule(one, in: project), second = try rule(two, in: project)
        let signer = try #require(LinkApp(bundleID: id, team: "ABCDEFGHIJ", requirement: "synthetic requirement"))
        let old = try #require(DurableLink(app: signer, workspaces: [project]))
        let ambiguous = AssistantControl.installations([old, first, second], soleKey: { _ in nil })
        #expect(ambiguous == [first, second])
        let shadowed = AssistantControl.installations([old, first], soleKey: { _ in first.key })
        #expect(shadowed == [first])
        let sole = AssistantControl.installations([old], soleKey: { _ in first.key })
        #expect(sole.map(\.key) == [first.key])
        #expect(sole.first?.app.team == signer.team)
        #expect(sole.first?.app.requirement == signer.requirement)
        #expect(sole.first?.workspaces == [project])
    }

    @Test func approvalCannotTransferToAnotherInstallationWithTheSameName() throws {
        let active = try ProjectBook(names: ["Alfa", "Beta"]).projects[0]
        func effects(link: String, unlink: String) -> AssistantEffects {
            var plan = AssistantEffects.Arrangement(client: "Syntet", workspace: active.name, project: active.id, active: active)
            plan.links = [.init(name: "Twin", bundleID: id, location: link)]
            plan.unlinks = [.init(name: "Twin", bundleID: id, location: unlink)]
            return .arranging(plan)
        }
        let asked = effects(link: one, unlink: two)
        try AssistantEffects.confirm(asked) { effects(link: one.uppercased(), unlink: two.uppercased()) }
        for changed in [effects(link: two, unlink: two), effects(link: one, unlink: one)] {
            #expect(asked.lines == changed.lines)
            #expect(asked.binding != changed.binding)
            #expect(throws: AssistantFailure.self) { try AssistantEffects.confirm(asked) { changed } }
        }
        #expect(effects(link: "", unlink: "").binding.suffix(2) == ["link \(id) 0 -", "unlink \(id)"])

        // Strays bind to exact installation keys so same-named copies stay distinct in layout approvals.
        var strayA = AssistantEffects.Arrangement(client: "Syntet", workspace: active.name, project: active.id, active: active)
        strayA.strays = ["Twin"]
        strayA.strayKeys = [AppKey(bundleID: id, location: one).dialKey]
        var strayB = strayA
        strayB.strayKeys = [AppKey(bundleID: id, location: two).dialKey]
        #expect(AssistantEffects.arranging(strayA).binding != AssistantEffects.arranging(strayB).binding)
        #expect(throws: AssistantFailure.self) {
            try AssistantEffects.confirm(AssistantEffects.arranging(strayA)) { AssistantEffects.arranging(strayB) }
        }
    }

    #if DEBUG
    @Test func assistantUndoRestoresExclusionsAndSavedZonesIndependentlyForEachCopy() throws {
        _ = NSApplication.shared
        try withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let delegate = AppDelegate(testing: desktop, directory: root)
            let project = desktop.active.id, display = UUID().uuidString
            let first = try rule(one, in: project), second = try rule(two, in: project)
            let left = try #require(SharedZone(display: display, template: .preset(.halves), index: 0))
            let right = try #require(SharedZone(display: display, template: .preset(.halves), index: 1))
            try desktop.saveAssistantLink(first.app, in: project, zone: left)
            try desktop.saveAssistantLink(second.app, in: project, zone: left)
            try desktop.setAssistantZone(right, of: second.key, in: project)
            let saved = try desktop.assistantLinks()
            #expect(saved.first { $0.key == first.key }?.zones[project] == left)
            #expect(saved.first { $0.key == second.key }?.zones[project] == right)

            var change = AssistantControl.Change(summary: "Ändrade arbetsytan.", project: project)
            change.added = [first.key]
            change.barred = [first.key]
            change.zones = [.init(key: second.key, window: nil, before: nil, after: nil, saved: (left, right))]
            delegate.assistant.change = change
            _ = try delegate.undoForAssistant()
            let restored = try desktop.assistantLinks()
            #expect(restored.first { $0.key == first.key }?.excluded == [project])
            #expect(restored.first { $0.key == second.key }?.zones[project] == left)
            #expect(!desktop.wasRemoved(second.key, from: project))
            try desktop.forgetAssistantLink(second.key, in: project)
            #expect(try desktop.assistantLinks().map(\.key) == [first.key])
        }
    }
    #endif

    @Test func suggestionsAndDismissalsStayWithTheirCopy() throws {
        let here = UUID(), a = UUID(), b = UUID()
        let first = try rule(one, in: a), second = try rule(two, in: b)
        let rules = [first, second]
        func match(_ key: AppKey) -> ContextSuggestionRules.Match? {
            ContextSuggestionRules.rule(for: key, in: rules, active: here, known: [here, a, b])
        }
        let left = try #require(match(first.key)), right = try #require(match(second.key))
        #expect(left.workspace == a && right.workspace == b)
        #expect(match(.legacy(id)) == nil)
        var gate = ContextSuggestionGate()
        gate.dismiss(left.key)
        #expect(!gate.allows(left.key, now: .now))
        #expect(gate.allows(.init(workspace: a, app: second.key), now: .now))
    }

    @Test func aRecordedWindowUsesOnlyItsOwnExclusionsAndRemovals() throws {
        try withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let a = desktop.active.id, b = desktop.book.projects[1].id
            let first = try rule(one, in: a), second = try rule(two, in: b)
            for link in [first, second] {
                _ = try desktop.linkApp(link.app, name: "Synthetic", to: a, hadRule: false)
                _ = try desktop.linkApp(link.app, name: "Synthetic", to: b, hadRule: true)
            }
            _ = try desktop.unlinkApp(first.key, name: "One", from: a)
            _ = try desktop.unlinkApp(second.key, name: "Two", from: b)
            let excluded = desktop.unlinkedWorkspaces()
            #expect(excluded == [first.key: [a], second.key: [b]])
            #expect(!desktop.wasRemoved(second.key, from: a))
            let plan = RestoreRules.Plan(workspaces: [a, b], zones: [:])
            let windows = [HiddenWindow(pid: 1, started: 1, number: 10), HiddenWindow(pid: 2, started: 1, number: 11)]
            let notes = NotedLinks<AppKey>(windows.map { NotedLink(window: $0, plan: plan) })
            var restored: [AppKey: Set<UUID>] = [:]
            let count = notes.attempt(find: { entries in
                [(first.key, [entries[0]]), (second.key, [entries[1]])]
            }, link: { key, saved in
                let result = Desktop.notedPlan(saved, known: [a, b], key: key, unlinked: excluded) { _, _ in false }
                restored[key] = result.workspaces
                return .linked
            })
            #expect(count == 2 && notes.links.isEmpty)
            #expect(restored == [first.key: [b], second.key: [a]])
            let waiting = AppDelegate.awaited([first, try rule(two, in: a)], target: a,
                                              removed: { desktop.wasRemoved($0, from: a) }) {
                $0.key == first.key ? 1 : 2
            }
            #expect(waiting == [2])
        }
    }

    @Test func legacyRemovalsAndExplicitLinksRequireASoleMatchInBothDirections() throws {
        try withRoot { root in
            let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
            let here = desktop.active.id, legacy = AppKey.legacy(id)
            let first = try rule(one, in: here).key, second = try rule(two, in: here).key
            _ = try desktop.unlinkApp(legacy, name: "Legacy", from: here)
            #expect(!desktop.wasRemoved(first, from: here))
            #expect(desktop.wasRemoved(first, from: here, soleLocation: one.uppercased()))
            #expect(!desktop.wasRemoved(second, from: here, soleLocation: one))
            desktop.allowRestoring(second, in: here, soleLocation: one)
            #expect(desktop.wasRemoved(legacy, from: here))
            desktop.allowRestoring(first, in: here, soleLocation: one)
            #expect(!desktop.wasRemoved(legacy, from: here))

            _ = try desktop.unlinkApp(first, name: "One", from: here)
            #expect(!desktop.wasRemoved(legacy, from: here))
            #expect(desktop.wasRemoved(legacy, from: here, soleLocation: one))
            desktop.allowRestoring(legacy, in: here, soleLocation: two)
            #expect(desktop.wasRemoved(first, from: here))
            desktop.allowRestoring(legacy, in: here, soleLocation: one)
            #expect(!desktop.wasRemoved(first, from: here))
        }
    }
}

import CoreGraphics
import Foundation

/// Opt-in local fixture only. No automation API, remote debugging or access to existing Edge profiles.
@MainActor
enum EdgeProbe {
    static func run() async throws {
        let fixture = TabFixture()
        let base: URL
        do { base = try await fixture.start() }
        catch {
            fixture.stop()
            throw ProbeError("Could not start the loopback tab fixture.")
        }

        let sessions = Sessions()
        var failure: ProbeError?
        do {
            try await testWindows(fixture, base, sessions)
            try await testStorage(fixture, base, sessions)
        } catch {
            failure = error as? ProbeError ?? ProbeError("Edge fixture interrupted.")
        }
        fixture.stop()
        if !(await sessions.stop()) {
            throw ProbeError((failure.map { $0.description + " " } ?? "") +
                "Edge fixture cleanup incomplete. Retained temporary data. No forced termination.")
        }
        if let failure { throw failure }
    }

    private static func testWindows(_ fixture: TabFixture, _ base: URL, _ sessions: Sessions) async throws {
        let a = ["A/1", "A/2", "A/3"]
        let b = ["B/1", "B/2", "B/3"]
        let root = try sessions.makeRoot()
        let browser = try sessions.launch(root, pages: a, base: base)
        var first: Set<CGWindowID> = []
        try await wait("E1 expected one A window and three reporting pages.") {
            first = try windows(browser)
            return first.count == 1 && a.allSatisfy { fixture.counts[$0, default: 0] >= 2 }
        }
        let handoff = try sessions.launch(root, pages: b, base: base)
        try await wait("E1 expected two windows on the original test process and three B pages.") {
            let current = try windows(browser)
            return current.count == 2 && first.isSubset(of: current) &&
                b.allSatisfy { fixture.markers[$0] == "B" } && !handoff.isRunning
        }
        try require(handoff.terminationStatus == 0, "E1 second command failed.")
        let counts = fixture.counts
        try await wait("E1 expected all six pages to keep reporting.") {
            let current = try windows(browser)
            return current.count == 2 && first.isSubset(of: current) &&
                (a + b).allSatisfy { page in
                    fixture.markers[page] == String(page.prefix(1)) &&
                        fixture.counts[page, default: 0] > counts[page, default: 0]
                }
        }
        print("E1 observed one then two windows on one test process and six live pages.")
        // Check the generated snapshot only. Do not follow the user's normal profile.
        for _ in 0..<18 {
            if TabOrder.confirmed(in: root, base: base) {
                print("E1 verified the two ordered three-tab groups in the fixture session file.")
                return
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        print("E1 inconclusive session file. Tab order and membership remain unverified.")
    }

    private static func testStorage(_ fixture: TabFixture, _ base: URL, _ sessions: Sessions) async throws {
        let x = try sessions.launch(sessions.makeRoot(), pages: ["X/1"], base: base)
        try await wait("E2 missing X after reload.") {
            try windows(x).count == 1 && fixture.markers["X/1"] == "X"
        }
        let y = try sessions.launch(sessions.makeRoot(), pages: ["Y/1"], base: base)
        try await wait("E2 missing Y after reload.") { fixture.markers["Y/1"] == "Y" }
        try await wait("E2 missing changed marker Z.") { fixture.markers["Y/1"] == "Z" }
        let count = fixture.counts["X/1", default: 0]
        try await wait("E2 missing fresh X reports after Y changed to Z.") {
            fixture.counts["X/1", default: 0] >= count + 2
        }
        try require(try windows(x).count == 1 && windows(y).count == 1, "E2 lost a test window.")
        try require(fixture.markers["X/1"] == "X" && fixture.markers["Y/1"] == "Z",
                    "E2 expected distinct same-origin storage markers.")
        print("E2 observed separate local storage in disposable data directories. Account isolation unverified.")
    }

    private static func windows(_ process: Process) throws -> Set<CGWindowID> {
        try require(process.isRunning, "The test browser exited unexpectedly.")
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else {
            throw ProbeError("Could not count the test windows.")
        }
        return Set(list.compactMap { row -> CGWindowID? in
            guard row[kCGWindowOwnerPID as String] as? pid_t == process.processIdentifier,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: CGFloat],
                  bounds["Width", default: 0] > 300, bounds["Height", default: 0] > 200,
                  (row[kCGWindowAlpha as String] as? Double ?? 0) > 0 else { return nil }
            return row[kCGWindowNumber as String] as? CGWindowID
        })
    }

    private static func wait(_ reason: String, until test: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while try !test() {
            try require(ContinuousClock.now < deadline, reason)
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @MainActor private final class Sessions {
        private var processes: [Process] = []
        private var roots: [URL] = []
        private var owners: [URL: Set<pid_t>] = [:]

        func makeRoot() throws -> URL {
            let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent("Reprise-Edge-" + UUID().uuidString, isDirectory: true)
            do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700]) }
            catch { throw ProbeError("Could not prepare an isolated Edge profile.") }
            roots.append(root)
            return root
        }

        func launch(_ root: URL, pages: [String], base: URL) throws -> Process {
            try Task.checkCancellation()
            try require(roots.contains(root), "Refused a non-fixture profile.")
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge")
            // The test uses only generated local pages. Request the browser's test keychain.
            child.arguments = [
                "--user-data-dir=" + root.path, "--no-first-run", "--no-default-browser-check",
                "--disable-sync", "--use-mock-keychain", "--disable-background-mode", "--disable-background-networking", "--new-window"
            ] + pages.map { base.appendingPathComponent($0).absoluteString }
            let inherited = ["HOME", "USER", "LOGNAME", "TMPDIR", "PATH", "LANG", "LC_ALL"]
            child.environment = ProcessInfo.processInfo.environment.filter { inherited.contains($0.key) }
            child.standardInput = FileHandle.nullDevice
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            do { try child.run() }
            catch { throw ProbeError("Could not launch the isolated Edge fixture.") }
            processes.append(child)
            owners[root, default: []].insert(child.processIdentifier)
            return child
        }

        // Some Edge versions leave a dangling host-pid symlink after SIGTERM.
        // Accept it only for a reaped child of this run and this exact directory.
        private func hasLiveLock(_ root: URL) -> Bool {
            let lock = root.appendingPathComponent("SingletonLock").path
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: lock) else {
                return FileManager.default.fileExists(atPath: lock)
            }
            guard let suffix = target.split(separator: "-").last,
                  let pid = pid_t(suffix), pid > 0, owners[root]?.contains(pid) == true else { return true }
            return kill(pid, 0) != -1 || errno != ESRCH
        }

        func stop() async -> Bool {
            for child in processes.reversed() where child.isRunning { child.terminate() }
            let deadline = ContinuousClock.now + .seconds(10)
            var remaining = roots
            while true {
                if !processes.contains(where: { $0.isRunning }) {
                    remaining.removeAll { root in
                        guard root.resolvingSymlinksInPath().path == root.path,
                              !hasLiveLock(root) else { return false }
                        do {
                            try FileManager.default.removeItem(at: root)
                            return true
                        } catch { return false }
                    }
                    if remaining.isEmpty { return true }
                }
                guard ContinuousClock.now < deadline else { return false }
                // Cleanup must still yield to process-exit notifications if the probe was cancelled.
                await withCheckedContinuation { wait in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { wait.resume() }
                }
            }
        }
    }
}

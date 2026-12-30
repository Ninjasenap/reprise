import AppKit

/// A window that Reprise had hidden, named by its process and the window server's number. The number is constant for
/// as long as the window exists.
package struct HiddenWindow: Codable, Hashable, Sendable {
    package let pid: Int32
    /// Seconds since the reference date. Tells a reused process number apart. The process's start as `ProcessStart`
    /// gives it. A build before that noted the launch date here.
    package let started: Double
    package let number: UInt32

    package init(pid: Int32, started: Double, number: UInt32) {
        self.pid = pid
        self.started = started
        self.number = number
    }
}

extension HiddenWindow {
    /// True if the process that has this number now is the very one that was noted. Never for a number that the
    /// kernel says no process has, whatever LaunchServices still remembers.
    package var processLives: Bool {
        let answer = ProcessStart.ask(pid)
        guard answer != .gone else { return false }
        let launched = { NSRunningApplication(processIdentifier: pid)?.launchDate }
        return names(start: ProcessStart.choose(answer, launched: launched), launched: launched)
    }

    /// `start` is the process's start as `ProcessStart` gives it now. A note from a build that took the launch date
    /// as its proof holds that date, which is some milliseconds later for the same process, so either one counts.
    /// The launch date is asked for only when the start differs.
    func names(start: Date?, launched: () -> Date?) -> Bool {
        start?.timeIntervalSinceReferenceDate == started || launched()?.timeIntervalSinceReferenceDate == started
    }
}

/// Why a linked window was left out when Reprise quit. Fixed codes and counts only.
package enum NoteGap: String, Codable, CaseIterable, Sendable {
    /// The window's app did not say where it is.
    case noAnswer
    /// Another window of the app did not say where it is, and could be the one in view.
    case sibling
    case noSurface, alike
    /// The start of the window's process is not known. The name is part of the note.
    case noLaunchDate
    /// Still out of view after the quit had shown everything it could.
    case outOfView
    /// Looks like another window that has other links.
    case otherLinks
    /// Never noted, by design.
    case pinned, projectBrowser
}

/// Accessibility does not tell a window's number, so a window is matched by process and frame. Windows of one app
/// with the same frame are matched together or not at all.
enum HiddenWindowMatch {
    typealias Frame = (pid: pid_t, frame: CGRect)

    /// Leaves out every window of an app where one has no frame, since that one could be mistaken for another.
    static func readable(_ windows: [(pid: pid_t, frame: CGRect?)]) -> [Int] {
        let unknown = Set(windows.filter { $0.frame == nil }.map(\.pid))
        return windows.indices.filter { !unknown.contains(windows[$0].pid) }
    }

    private static func same(_ first: CGRect, _ second: CGRect) -> Bool {
        let differences: [CGFloat] = [first.minX - second.minX, first.minY - second.minY,
                                      first.width - second.width, first.height - second.height]
        return differences.allSatisfy { abs($0) <= DragSurface.tolerance }
    }

    /// The possible numbers for each window, or nil if other surfaces fit as well.
    static func numbers(_ windows: [Frame], among surfaces: [DragSurface]) -> [Set<UInt32>?] {
        windows.map { window in
            let found = surfaces.filter { $0.pid == window.pid && same($0.frame, window.frame) }
            let alike = windows.filter { $0.pid == window.pid && same($0.frame, window.frame) }
            return !found.isEmpty && found.count == alike.count ? Set(found.map(\.number)) : nil
        }
    }

    /// The possible numbers for each window, or why there are none.
    static func identified(_ windows: [(pid: pid_t, frame: CGRect?)], among surfaces: [DragSurface])
        -> [Result<Set<UInt32>, Missing>] {
        let read = readable(windows)
        let known: [Frame] = read.compactMap { index in windows[index].frame.map { (windows[index].pid, $0) } }
        var results: [Result<Set<UInt32>, Missing>] = windows.map {
            .failure(Missing(gap: $0.frame == nil ? .noAnswer : .sibling))
        }
        for (position, found) in numbers(known, among: surfaces).enumerated() {
            results[read[position]] = found.map { .success($0) }
                ?? .failure(Missing(gap: gap(known[position], among: surfaces)))
        }
        return results
    }

    /// Why `numbers` gave nothing for a window.
    static func gap(_ window: Frame, among surfaces: [DragSurface]) -> NoteGap {
        surfaces.contains { $0.pid == window.pid && same($0.frame, window.frame) } ? .alike : .noSurface
    }

    /// Tries again only the apps where a window is missing, since an app can be slow to answer and a window can be on
    /// its way out of the Dock. All of an app's windows are read again together. `rest` returns false when time is up.
    static func settled<Window, Found>(
        _ windows: [Window], pauses: [Duration], pid: (Window) -> pid_t, rest: (Duration) -> Bool,
        attempt: ([Window]) -> [Result<Found, Missing>]
    ) -> [Result<Found, Missing>] {
        var results = attempt(windows)
        for pause in pauses {
            let late = Set(windows.indices.filter { if case .failure = results[$0] { true } else { false } }
                .map { pid(windows[$0]) })
            guard !late.isEmpty, rest(pause) else { break }
            let again = windows.indices.filter { late.contains(pid(windows[$0])) }
            for (index, result) in zip(again, attempt(again.map { windows[$0] })) { results[index] = result }
        }
        return results
    }

    struct Missing: Error, Equatable { let gap: NoteGap }

    /// Windows whose every possible number was noted.
    static func chosen(_ windows: [Frame], among surfaces: [DragSurface], noted: Set<HiddenWindow>) -> [Int] {
        let known = Dictionary(grouping: noted, by: \.pid).mapValues { Set($0.map(\.number)) }
        return numbers(windows, among: surfaces).enumerated().compactMap { index, found in
            guard let found, let numbers = known[windows[index].pid], found.isSubset(of: numbers) else { return nil }
            return index
        }
    }
}

extension ManagedWindow {
    /// Numbers of the windows in view now.
    package static func visibleSurfaces() -> Set<UInt32> { Set(DragSurface.onscreen().map(\.number)) }

    /// Pauses between the looks at a quit. The first look is usually enough.
    private static let pauses: [Duration] = [.milliseconds(100), .milliseconds(200), .milliseconds(300)]
    /// No new look starts after this, however slow the apps are.
    private static let patience = Duration.seconds(1)

    /// Each window with the numbers that can be its own, or why it has none. Windows in view are looked for only among
    /// those in view. `besides` holds the surfaces that were in view while these windows were hidden, so they cannot be
    /// any of them. Blocks for up to about a second if a window is missing.
    package static func identities(_ windows: [ManagedWindow], besides: Set<UInt32> = [], inView: Bool = false)
        -> (found: [(window: ManagedWindow, noted: [HiddenWindow])], missing: [NoteGap]) {
        let start = ContinuousClock.now
        let results = HiddenWindowMatch.settled(windows, pauses: pauses, pid: \.pid, rest: { pause in
            guard ContinuousClock.now - start < patience else { return false }
            usleep(useconds_t(pause / .microseconds(1)))
            return true
        }, attempt: { look(at: $0, besides: besides, inView: inView) })
        var found: [(window: ManagedWindow, noted: [HiddenWindow])] = [], missing: [NoteGap] = []
        for (window, result) in zip(windows, results) {
            switch result {
            case .success(let noted): found.append((window, noted))
            case .failure(let failure): missing.append(failure.gap)
            }
        }
        return (found, missing)
    }

    private static func look(at windows: [ManagedWindow], besides: Set<UInt32>, inView: Bool)
        -> [Result<[HiddenWindow], HiddenWindowMatch.Missing>] {
        guard !windows.isEmpty else { return [] }
        let surfaces = (inView ? DragSurface.onscreen() : DragSurface.all()).filter { !besides.contains($0.number) }
        let frames = windows.map { window in (try? window.dragFrame()).flatMap { $0 } }
        return HiddenWindowMatch.identified(zip(windows, frames).map { ($0.pid, $1) }, among: surfaces).enumerated()
            .map { index, result in
                result.flatMap { numbers in
                    guard let launched = windows[index].launched else { return .failure(.init(gap: .noLaunchDate)) }
                    return .success(numbers.sorted().map {
                        HiddenWindow(pid: windows[index].pid, started: launched.timeIntervalSinceReferenceDate, number: $0)
                    })
                }
            }
    }

    /// The noted windows that are open in the very same processes, each with the entries that can be it.
    package static func find(_ noted: [HiddenWindow]) -> [(window: ManagedWindow, noted: [HiddenWindow])] {
        let live = Set(noted).filter(\.processLives)
        guard !live.isEmpty else { return [] }
        let open = openWindows(only: Set(live.map(\.pid)))
        // A partial list could hide a second window with the same frame.
        guard open.complete else { return [] }
        let windows = open.found.filter { window in !open.silent.contains { window.belongs(to: $0) } }
        let frames = windows.map { window in (try? window.dragFrame()).flatMap { $0 } }
        let read = HiddenWindowMatch.readable(zip(windows, frames).map { ($0.pid, $1) })
        let known = read.map { (pid: windows[$0].pid, frame: frames[$0]!) }
        let surfaces = DragSurface.onscreen(), numbers = HiddenWindowMatch.numbers(known, among: surfaces)
        return HiddenWindowMatch.chosen(known, among: surfaces, noted: live).map { index in
            (windows[read[index]], live.filter { $0.pid == known[index].pid && numbers[index]?.contains($0.number) == true })
        }
    }
}

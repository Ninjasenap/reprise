import AppKit

/// A window that Reprise had hidden, named by its process and the window server's number. The number is constant for
/// as long as the window exists.
package struct HiddenWindow: Codable, Hashable, Sendable {
    package let pid: Int32
    /// Seconds since the reference date. Tells a reused process number apart.
    package let started: Double
    package let number: UInt32

    package init(pid: Int32, started: Double, number: UInt32) {
        self.pid = pid
        self.started = started
        self.number = number
    }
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

    /// The possible numbers for each window, or nil if other surfaces fit as well.
    static func numbers(_ windows: [Frame], among surfaces: [DragSurface]) -> [Set<UInt32>?] {
        func fits(_ first: CGRect, _ second: CGRect) -> Bool {
            let differences: [CGFloat] = [first.minX - second.minX, first.minY - second.minY,
                                          first.width - second.width, first.height - second.height]
            return differences.allSatisfy { abs($0) <= DragSurface.tolerance }
        }
        return windows.map { window in
            let found = surfaces.filter { $0.pid == window.pid && fits($0.frame, window.frame) }
            let alike = windows.filter { $0.pid == window.pid && fits($0.frame, window.frame) }
            return !found.isEmpty && found.count == alike.count ? Set(found.map(\.number)) : nil
        }
    }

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

    /// Leaves out windows that cannot be told apart. `besides` holds the surfaces that were in view while these
    /// windows were hidden, so they cannot be any of them.
    package static func identify(_ windows: [ManagedWindow], besides: Set<UInt32>) -> [HiddenWindow] {
        Array(Set(identities(windows, besides: besides).flatMap(\.noted)))
    }

    /// Each window with the numbers that can be its own. Windows in view are looked for only among those in view.
    package static func identities(_ windows: [ManagedWindow], besides: Set<UInt32> = [], inView: Bool = false)
        -> [(window: ManagedWindow, noted: [HiddenWindow])] {
        let read = windows.compactMap { window -> (window: ManagedWindow, frame: CGRect)? in
            (try? window.dragFrame()).flatMap { $0 }.map { (window, $0) }
        }
        // A window without a frame could be the one that another is mistaken for.
        let unknown = Set(windows.map(\.pid)).filter { pid in
            read.filter { $0.window.pid == pid }.count != windows.filter { $0.pid == pid }.count
        }
        let known = read.filter { !unknown.contains($0.window.pid) }
        guard !known.isEmpty else { return [] }
        let surfaces = (inView ? DragSurface.onscreen() : DragSurface.all()).filter { !besides.contains($0.number) }
        let numbers = HiddenWindowMatch.numbers(known.map { ($0.window.pid, $0.frame) }, among: surfaces)
        return zip(known, numbers).compactMap { entry, found in
            guard let launched = entry.window.launched, let found else { return nil }
            return (entry.window, found.map {
                HiddenWindow(pid: entry.window.pid, started: launched.timeIntervalSinceReferenceDate, number: $0)
            })
        }
    }

    /// The noted windows that are open in the very same processes, each with the entries that can be it.
    package static func find(_ noted: [HiddenWindow]) -> [(window: ManagedWindow, noted: [HiddenWindow])] {
        let live = Set(noted).filter {
            NSRunningApplication(processIdentifier: $0.pid)?.launchDate?.timeIntervalSinceReferenceDate == $0.started
        }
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

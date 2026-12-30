import AppKit

/// Which of the windows in view have a number of their own. Reads nothing by itself.
enum WindowNumbers {
    /// `open` holds every window in view of the apps concerned, each with its process and frame, and `asked` the
    /// positions in it that the caller wants. A window is left out when its app has a window without a frame, when
    /// no surface fits it, and when another open window of the app looks the same. That other window may have other
    /// links or none, so a shared number would hand them on.
    static func own(_ asked: [Int], among open: [(pid: pid_t, frame: CGRect?)], surfaces: [DragSurface]) -> [Int: UInt32] {
        let read = HiddenWindowMatch.readable(open)
        let known: [HiddenWindowMatch.Frame] = read.compactMap { index in open[index].frame.map { (open[index].pid, $0) } }
        let numbers = HiddenWindowMatch.numbers(known, among: surfaces)
        var result: [Int: UInt32] = [:]
        for (position, index) in read.enumerated() where asked.contains(index) {
            guard let found = numbers[position], found.count == 1, let number = found.first else { continue }
            result[index] = number
        }
        return result
    }
}

extension ManagedWindow {
    /// The number of each of these windows that is in view and can be told from every other window of its app. One
    /// look, without waiting for an app that is slow or a window that is on its way. Whatever is left out is
    /// looked at again the next time. A window out of view is never matched, since a window in view may have its frame.
    package static func numbersInView(of windows: [ManagedWindow]) -> [(window: ManagedWindow, noted: HiddenWindow)] {
        guard trusted, !windows.isEmpty else { return [] }
        let open = openWindows(only: Set(windows.map(\.pid)))
        // A partial list could hide a second window with the same frame.
        guard open.complete else { return [] }
        let seen = open.found.filter { window in !open.silent.contains { window.belongs(to: $0) } }
        let frames = seen.map { window in (try? window.dragFrame()).flatMap { $0 } }
        var asked: [(index: Int, window: ManagedWindow)] = []
        for window in windows {
            guard let index = seen.firstIndex(where: { $0.same(as: window) }) else { continue }
            asked.append((index, window))
        }
        let own = WindowNumbers.own(asked.map(\.index), among: zip(seen, frames).map { ($0.pid, $1) },
                                    surfaces: DragSurface.onscreen())
        return asked.compactMap { item in
            guard let number = own[item.index], let launched = item.window.launched else { return nil }
            return (item.window, HiddenWindow(pid: item.window.pid, started: launched.timeIntervalSinceReferenceDate,
                                              number: number))
        }
    }
}

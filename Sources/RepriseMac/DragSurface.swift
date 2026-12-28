import AppKit

/// Public window list metadata for one ordinary window. Titles are never read.
struct DragSurface: Equatable, Sendable {
    let number: CGWindowID
    let pid: pid_t
    /// Cocoa coordinates, like every other frame in a drag.
    let frame: CGRect

    static let tolerance: CGFloat = 2

    init(number: CGWindowID, pid: pid_t, frame: CGRect) {
        self.number = number
        self.pid = pid
        self.frame = frame
    }

    /// Only visible windows on the normal level. Menus, panels, the Dock and the desktop are excluded.
    /// `anywhere` also accepts one that is not on screen now.
    init?(_ row: [String: Any], primaryTop: CGFloat, anywhere: Bool = false) {
        guard let number = row[kCGWindowNumber as String] as? CGWindowID,
              let pid = row[kCGWindowOwnerPID as String] as? pid_t,
              row[kCGWindowLayer as String] as? Int == 0,
              anywhere || row[kCGWindowIsOnscreen as String] as? Bool == true,
              let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        let flipped = CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
        guard DragRelease.valid(flipped) else { return nil }
        self.init(number: number, pid: pid, frame: flipped)
    }

    /// Front to back.
    @MainActor static func onscreen() -> [DragSurface] { list([.optionOnScreenOnly, .excludeDesktopElements]) }

    /// Also minimized and hidden windows, and hidden surfaces that are no windows to the user.
    @MainActor static func all() -> [DragSurface] { list([.optionAll, .excludeDesktopElements], anywhere: true) }

    @MainActor private static func list(_ options: CGWindowListOption, anywhere: Bool = false) -> [DragSurface] {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return rows.compactMap { DragSurface($0, primaryTop: top, anywhere: anywhere) }
    }

    /// The same window number with the same owner, or nil once it is gone or off screen.
    @MainActor func current() -> DragSurface? {
        guard let top = NSScreen.screens.first?.frame.maxY else { return nil }
        var value = UnsafeRawPointer(bitPattern: UInt(number))
        guard let list = CFArrayCreate(nil, &value, 1, nil),
              let rows = CGWindowListCreateDescriptionFromArray(list) as? [[String: Any]], rows.count == 1,
              let now = DragSurface(rows[0], primaryTop: top), now.number == number, now.pid == pid
        else { return nil }
        return now
    }

    /// The topmost window under the point, if another app owns it.
    static func pressed(at point: CGPoint, in surfaces: [DragSurface], own: pid_t) -> DragSurface? {
        guard let top = surfaces.first(where: { $0.frame.contains(point) }), top.pid != own else { return nil }
        return top
    }

    /// A resize grip reaches slightly outside its window, above whatever lies behind it.
    static func gripped(at point: CGPoint, in surfaces: [DragSurface], own: pid_t) -> DragSurface? {
        guard let top = surfaces.first(where: { DragSafety.nearFrame($0.frame, point: point) }), top.pid != own
        else { return nil }
        return top
    }

    /// Links an Accessibility frame to this window. The window may move during the read, so accept any
    /// position between the given samples. A sibling window that also fits makes the match ambiguous.
    func matches(_ candidate: CGRect, between samples: [CGRect], among surfaces: [DragSurface]) -> Bool {
        guard DragRelease.valid(candidate), let left = samples.map(\.minX).min(), let right = samples.map(\.minX).max(),
              let low = samples.map(\.minY).min(), let high = samples.map(\.minY).max() else { return false }
        let slack = Self.tolerance
        func fits(_ frame: CGRect) -> Bool {
            frame.minX >= left - slack && frame.minX <= right + slack
                && frame.minY >= low - slack && frame.minY <= high + slack
                && samples.contains {
                    abs($0.width - frame.width) <= slack && abs($0.height - frame.height) <= slack
                }
        }
        return fits(candidate) && !surfaces.contains { $0.pid == pid && $0.number != number && fits($0.frame) }
    }
}

import Foundation
import RepriseMac

/// The frames that windows reached in their zones when they could not fill them exactly. A terminal takes whole rows
/// and columns only, so asking again at every switch would change nothing. Lives in memory only.
@MainActor
struct ReachedFrames<Window: AnyObject> {
    static var limit: Int { 64 }
    private var entries: [(window: Window, target: CGRect, frame: CGRect)] = []

    /// A window that fills its zone needs no entry.
    mutating func note(_ window: Window, target: CGRect, frame: CGRect) {
        entries.removeAll { $0.window === window && $0.target == target }
        guard !ManagedWindow.matches(frame, target) else { return }
        entries.append((window, target, frame))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// True if the window is still where that zone put it. One that has been moved or resized since is placed again.
    func holds(_ window: Window, target: CGRect, frame: CGRect) -> Bool {
        entries.contains { $0.window === window && $0.target == target && ManagedWindow.matches(frame, $0.frame) }
    }

    mutating func prune(where gone: (Window) -> Bool) { entries.removeAll { gone($0.window) } }
}

/// The app refused the zone. Whether the window is linked is a separate matter, and the text says so.
struct ZoneMisfit: LocalizedError, Equatable {
    let text: String
    var errorDescription: String? { text }

    /// `link` is what is known about the link, as a full sentence.
    static func explain(app: String, link: String, frame: CGRect?, zone: CGRect, canUndo: Bool) -> ZoneMisfit {
        func size(_ rect: CGRect) -> String { "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))" }
        var parts = [link]
        if let frame, abs(frame.minX - zone.minX) <= 2, abs(frame.maxY - zone.maxY) <= 2,
           frame.width > zone.width + 2 || frame.height > zone.height + 2 {
            parts.append("Fönstret får inte plats i zonen. \(app) behöll \(size(frame)) punkter och zonen är \(size(zone)).")
            parts.append("Välj en större zon.")
        } else {
            parts.append("\(app) bekräftade inte zonens storlek, så zonen sparades inte.")
        }
        if canUndo { parts.append("Ångra placering finns i menyn.") }
        return ZoneMisfit(text: parts.joined(separator: " "))
    }
}

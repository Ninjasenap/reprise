import Foundation
import RepriseMac

/// Where the user left each window after moving or resizing it by hand. A window that is still there is not put
/// back in its zone when the screens change or when the active workspace is chosen again. Whatever moves it
/// afterwards, Reprise or macOS, ends that by itself, since the frame no longer fits. A switch places every window
/// as before. Only a move with the mouse is seen. Lives in memory only.
@MainActor
struct HandMoves<Window: AnyObject> {
    static var limit: Int { 64 }
    private var entries: [(window: Window, frame: CGRect)] = []

    /// Each window has one place. The latest move counts.
    mutating func note(_ window: Window, frame: CGRect) {
        entries.removeAll { $0.window === window }
        entries.append((window, frame))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// True if the window is still where the user left it.
    func holds(_ window: Window, frame: CGRect) -> Bool {
        entries.contains { $0.window === window && ManagedWindow.matches(frame, $0.frame) }
    }

    mutating func prune(where gone: (Window) -> Bool) { entries.removeAll { gone($0.window) } }
}

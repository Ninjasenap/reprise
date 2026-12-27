import AppKit
import RepriseCore

/// Observes only drags of the already focused window. The caller owns placement
/// and undo. No event is consumed or retained.
@MainActor
public final class ShiftDrag {
    private struct Gesture {
        let window: ManagedWindow
        let frame: CGRect
        let anchor: CGPoint
        var layout: ZoneLayout
        var drag: ZoneDrag
        var latched = false
        var dragged = false
        var verified = false
    }

    private let layout: () -> ZoneLayout
    private let allowed: (ManagedWindow) -> Bool
    private let drop: (ManagedWindow, ZoneDrag.Placement) -> Void
    private let overlay = ZoneOverlay()
    private var gesture: Gesture?
    private var monitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var timer: Timer?

    public init(layout: @escaping () -> ZoneLayout, allowed: @escaping (ManagedWindow) -> Bool,
                drop: @escaping (ManagedWindow, ZoneDrag.Placement) -> Void) {
        self.layout = layout
        self.allowed = allowed
        self.drop = drop
    }

    isolated deinit { stop() }

    public func start() {
        guard monitor == nil, ManagedWindow.trusted else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .flagsChanged]
        ) { [weak self] event in
            self?.receive(event)
        }
        guard monitor != nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }

    public func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        cancel()
    }

    public func cancel() {
        timer?.invalidate()
        timer = nil
        gesture = nil
        overlay.hide()
    }

    /// The shortcut handler provides the chosen layout. Retain it until mouse-up.
    public func latch(_ layout: ZoneLayout) -> Bool {
        guard var current = gesture, current.dragged, leftDown else { return false }
        guard !escapeDown else { cancel(); return false }
        guard current.verified || moving(current, at: NSEvent.mouseLocation),
              stillFocused(current) else { return false }
        current.verified = true
        current.layout = layout
        current.drag.latch(layout)
        current.latched = true
        gesture = current
        preview(current, at: NSEvent.mouseLocation, shift: false)
        return true
    }

    private var leftDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }

    // Poll Escape alone while a candidate exists. No global key-down monitor.
    private var escapeDown: Bool { CGEventSource.keyState(.combinedSessionState, key: 53) }

    // Sample the event position. Global notifications can trail the live pointer.
    private func position(_ event: NSEvent) -> CGPoint {
        guard let point = event.cgEvent?.location, let top = NSScreen.screens.first?.frame.maxY else {
            return NSEvent.mouseLocation
        }
        return CGPoint(x: point.x, y: top - point.y)
    }

    private func receive(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            cancel()
            guard event.clickCount == 1, leftDown, let window = frontWindow(), allowed(window),
                  let frame = try? window.frame() else { return }
            let point = position(event)
            guard frame.contains(point) else { return }
            let layout = layout()
            gesture = Gesture(window: window, frame: frame, anchor: point, layout: layout,
                              drag: ZoneDrag(originalFrame: frame, layout: layout))
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .leftMouseDragged:
            gesture?.dragged = true
        case .flagsChanged:
            if gesture?.dragged == true { sample() }
        case .leftMouseUp:
            let shift = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .shift
            finish(at: position(event), shift: shift)
        default:
            break
        }
    }

    private func sample() {
        guard let current = gesture, ManagedWindow.trusted, !escapeDown else { cancel(); return }
        // A monitor can miss mouse-up. Allow any queued mouse-up to run first.
        guard leftDown else {
            timer?.invalidate()
            let pending = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                if self?.timer === pending { self?.cancel() }
            }
            return
        }
        guard current.dragged else { return }
        let shift = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask) == .shift
        let point = NSEvent.mouseLocation
        guard current.latched || shift else { overlay.hide(); return }
        // Avoid AX round trips on every frame once actual motion is confirmed.
        // The drop always checks the final frame and focus again.
        if !current.verified {
            guard moving(current, at: point) else { return }
            guard stillFocused(current) else { cancel(); return }
            gesture?.verified = true
        }
        preview(current, at: point, shift: shift)
    }

    private func preview(_ current: Gesture, at point: CGPoint, shift: Bool) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
            overlay.hide()
            return
        }
        let frame = screen.visibleFrame
        let target = current.drag.preview(at: point, in: frame, modifierOnly: shift)
        overlay.show(zones: current.layout.frames(in: frame), selected: target)
    }

    private func finish(at point: CGPoint, shift: Bool) {
        guard var current = gesture else { return }
        cancel()
        guard current.dragged, current.latched || shift, !escapeDown,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              let placement = current.drag.drop(at: point, in: screen.visibleFrame, modifierOnly: shift),
              moving(current, at: point), stillFocused(current) else { return }
        drop(current.window, placement)
    }

    private func frontWindow() -> ManagedWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return try? ManagedWindow.focused(in: app)
    }

    private func stillFocused(_ current: Gesture) -> Bool {
        guard let focused = frontWindow(), current.window.same(as: focused) else { return false }
        return allowed(current.window)
    }

    /// Text selections and dragged files leave the window stationary. Resizing
    /// changes its size. Require translation matching the pointer in both axes.
    private func moving(_ current: Gesture, at point: CGPoint) -> Bool {
        guard let frame = try? current.window.frame(), frame.size == current.frame.size,
              frame.contains(point) else { return false }
        let dx = frame.minX - current.frame.minX
        let dy = frame.minY - current.frame.minY
        return hypot(dx, dy) >= 5
            && abs(dx - (point.x - current.anchor.x)) <= 3
            && abs(dy - (point.y - current.anchor.y)) <= 3
    }
}

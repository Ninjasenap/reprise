import AppKit
import RepriseCore

enum DragSafety {
    static let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]

    /// Resize grips extend slightly inside and outside the window frame.
    static let grip: CGFloat = 12

    static let settleAttempts = 3
    static let settleInterval: Duration = .milliseconds(20)
    static let settleLimit: Duration = .milliseconds(120)
    /// Accessibility replies from a busy app take longer than the window needs to come to rest.
    static let confirmLimit: Duration = .seconds(1)

    /// The exact keys for a direct drag gesture, or nil when it is disabled.
    private static func keys(for modifier: ZoneModifier) -> NSEvent.ModifierFlags? {
        switch modifier {
        case .shift: return [.shift]
        case .option: return [.option]
        case .shiftOption: return [.shift, .option]
        case .controlOption: return [.control, .option]
        case .disabled: return nil
        }
    }

    /// Exact match only. Caps Lock and the numeric pad flag are ignored. Disabled never matches.
    static func matches(_ flags: NSEvent.ModifierFlags, modifier: ZoneModifier = .shift) -> Bool {
        guard let expected = keys(for: modifier) else { return false }
        return flags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad]) == expected
    }

    enum SettleStep { case wait, drop, abort }

    static func settle(attempt: Int, moved: Bool, live: Bool) -> SettleStep {
        guard live, attempt <= settleAttempts else { return .abort }
        if moved { return .drop }
        return attempt < settleAttempts ? .wait : .abort
    }

    static func canFinish(escape: Bool, leftDown: Bool) -> Bool { !escape && !leftDown }

    /// Shift in any combination, any key of the selected drag modifier, or Escape
    /// rules out a plain manual adjustment.
    static func excludesAdjustment(_ flags: NSEvent.ModifierFlags, escape: Bool,
                                   modifier: ZoneModifier = .shift) -> Bool {
        let intent = (keys(for: modifier) ?? []).union(.shift)
        return escape || !flags.isDisjoint(with: intent)
    }

    enum Completion { case ignore, snap, adjustment }

    /// Select one route before any AX reads. A failed snap cannot become a lesson.
    static func completion(flags: NSEvent.ModifierFlags, latched: Bool, excluded: Bool,
                           modifier: ZoneModifier = .shift) -> Completion {
        if latched || matches(flags, modifier: modifier) { return .snap }
        return excluded || excludesAdjustment(flags, escape: false, modifier: modifier) ? .ignore : .adjustment
    }

    static func nearFrame(_ frame: CGRect, point: CGPoint) -> Bool {
        frame.insetBy(dx: -grip, dy: -grip).contains(point)
    }

    /// Both the pointer and the frame must translate together. Ignore text
    /// selection, file drags, resizing and incidental motion near the anchor.
    static func translated(from start: CGRect, to end: CGRect, anchor: CGPoint, point: CGPoint) -> Bool {
        guard start.size == end.size, start.contains(anchor), end.contains(point) else { return false }
        let dx = end.minX - start.minX, dy = end.minY - start.minY
        let px = point.x - anchor.x, py = point.y - anchor.y
        return hypot(dx, dy) >= 5 && hypot(px, py) >= 5 && abs(dx - px) <= 3 && abs(dy - py) <= 3
    }

    /// Only edges near the anchor may move, and they must follow the pointer.
    static func resized(from start: CGRect, to end: CGRect, anchor: CGPoint, point: CGPoint) -> Bool {
        guard start.size.width > 0, start.size.height > 0, end.size.width > 0, end.size.height > 0,
              start.size != end.size, nearFrame(start, point: anchor), nearFrame(end, point: point) else { return false }
        let px = point.x - anchor.x, py = point.y - anchor.y
        guard let dx = edgeChange(low: end.minX - start.minX, high: end.maxX - start.maxX, pointer: px,
                                  nearLow: abs(anchor.x - start.minX) <= grip,
                                  nearHigh: abs(anchor.x - start.maxX) <= grip),
              let dy = edgeChange(low: end.minY - start.minY, high: end.maxY - start.maxY, pointer: py,
                                  nearLow: abs(anchor.y - start.minY) <= grip,
                                  nearHigh: abs(anchor.y - start.maxY) <= grip) else { return false }
        return hypot(dx, dy) >= 5 && hypot(px, py) >= 5
    }

    static func manuallyAdjusted(from start: CGRect, to end: CGRect, anchor: CGPoint, point: CGPoint) -> Bool {
        translated(from: start, to: end, anchor: anchor, point: point)
            || resized(from: start, to: end, anchor: anchor, point: point)
    }

    /// Returns the edge movement on one axis, zero if still, or nil if it does
    /// not look like a pointer-driven resize.
    private static func edgeChange(low: CGFloat, high: CGFloat, pointer: CGFloat,
                                   nearLow: Bool, nearHigh: Bool) -> CGFloat? {
        let lowStill = abs(low) <= 1, highStill = abs(high) <= 1
        if lowStill && highStill { return 0 }
        if nearLow && highStill && abs(low - pointer) <= 3 { return low }
        if nearHigh && lowStill && abs(high - pointer) <= 3 { return high }
        return nil
    }
}

/// Observes drags of one window at a time. The window list says which window was pressed and
/// where it is, without waiting for its app. Accessibility then confirms the exact window
/// before zones appear and again before a drop. The caller owns placement and undo.
/// No event is consumed or retained.
@MainActor
public final class ShiftDrag {
    private struct Gesture {
        /// The window under the press. Every later sample asks for this number only.
        var surface: DragSurface
        /// The window whose resize grip was pressed, usually the same one.
        let edge: DragSurface
        var motion: DragMotion
        // The setting at mouse-down. A later change cancels the gesture.
        let modifier: ZoneModifier
        /// The exact Accessibility window, once its app is frontmost and one frame matches.
        var window: ManagedWindow?
        var nextLookup: TimeInterval = 0
        var lookups = 0
        var shortcut = DragShortcut()
        var dragged = false
        // Remember snap intent even if the modifier is released before mouse-up.
        var excluded = false

        var verified: Bool { motion.proven && window != nil }
    }

    private let modifier: () -> ZoneModifier
    private let layout: (NSScreen) -> ZoneTemplate
    private let allowed: (ManagedWindow) -> Bool
    private let drop: (ManagedWindow, ZoneDrag.Placement) -> Void
    private let adjusted: (ManagedWindow) -> Void
    private let overlay = ZoneOverlay()
    /// The live check replaces this for its own child windows.
    package var focusedWindow: (NSRunningApplication) throws -> ManagedWindow = { try .focused(in: $0) }
    private var gesture: Gesture?
    // Never let a delayed AX result cross into a later mouse press.
    private var press: DragPress?
    private var lastPress: TimeInterval?
    #if DEBUG
    /// Lets the live check lose one mouse-up, as a failed monitor would.
    package var losesNextRelease = false
    #endif
    private var settling: Task<Void, Never>?
    private var monitor: Any?
    // Keep only an in-memory counter, never the events, positions or app names.
    package private(set) var dragGeneration: UInt64 = 0
    package var monitoring: Bool { monitor != nil }
    private var screenObserver: NSObjectProtocol?
    private var timer: Timer?

    /// `modifier` selects the exact keys for direct zone drags. Disabling it leaves `latch` available.
    /// `adjusted` fires once after a confirmed manual move or resize without snapping.
    public init(modifier: @escaping () -> ZoneModifier = { .shift },
                layout: @escaping (NSScreen) -> ZoneTemplate, allowed: @escaping (ManagedWindow) -> Bool,
                drop: @escaping (ManagedWindow, ZoneDrag.Placement) -> Void,
                adjusted: @escaping (ManagedWindow) -> Void = { _ in }) {
        self.modifier = modifier
        self.layout = layout
        self.allowed = allowed
        self.drop = drop
        self.adjusted = adjusted
    }

    isolated deinit { stop() }

    public func start() {
        guard monitor == nil, ManagedWindow.trusted else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: DragSafety.events) { [weak self] event in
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
        settling?.cancel()
        settling = nil
        press = nil
        timer?.invalidate()
        timer = nil
        gesture = nil
        overlay.hide()
    }

    /// Return true when the preview is ready now. A shortcut during an observed
    /// drag may remain pending until the window has moved.
    public func latch(_ layout: ZoneLayout) -> Bool { latch(.preset(layout)) }

    public func latch(_ layout: ZoneTemplate) -> Bool {
        // Even a failed attempt signals snap intent.
        gesture?.excluded = true
        guard let press, let current = gesture, leftDown else { return false }
        guard !escapeDown, ManagedWindow.trusted, modifier() == current.modifier
        else { cancel(); return false }
        guard press.canRequest(at: NSEvent.mouseLocation) else { return false }
        gesture?.shortcut.request(layout)
        return refreshPreview()
    }

    private var leftDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }

    // Poll Escape alone while a candidate exists. No global key-down monitor.
    private var escapeDown: Bool { CGEventSource.keyState(.combinedSessionState, key: 53) }

    // Sample the event position. Global notifications can trail the live pointer.
    private func position(_ event: NSEvent) -> CGPoint? {
        guard let point = event.cgEvent?.location, let top = NSScreen.screens.first?.frame.maxY else { return nil }
        return CGPoint(x: point.x, y: top - point.y)
    }

    // Core Graphics pairs a mouse-down with its mouse-up, not with every drag.
    private func mouseNumber(_ event: NSEvent) -> Int64 {
        event.cgEvent?.getIntegerValueField(.mouseEventNumber) ?? Int64(event.eventNumber)
    }

    private func receive(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            cancel()
            let previous = lastPress
            lastPress = event.timestamp
            let point = position(event) ?? NSEvent.mouseLocation
            guard leftDown, !escapeDown, ManagedWindow.trusted,
                  NSScreen.screens.contains(where: { $0.frame.contains(point) }),
                  let start = DragPress(clickCount: event.clickCount, counter: pressCounter, number: mouseNumber(event),
                                        timestamp: event.timestamp, now: ProcessInfo.processInfo.systemUptime,
                                        anchor: point, previous: previous) else { return }
            let surfaces = DragSurface.onscreen()
            let pressed = DragSurface.pressed(at: point, in: surfaces, own: getpid())
            let gripped = DragSurface.gripped(at: point, in: surfaces, own: getpid())
            guard let surface = pressed ?? gripped else { return }
            press = start
            let selected = modifier()
            gesture = Gesture(surface: surface, edge: gripped ?? surface,
                              motion: DragMotion(anchor: point, start: surface.frame, time: event.timestamp),
                              modifier: selected,
                              excluded: start.excludesAdjustment(flags: event.modifierFlags, modifier: selected))
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, id = start.id] _ in
                MainActor.assumeIsolated { self?.sample(for: id) }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .leftMouseDragged:
            dragGeneration &+= 1
            guard var start = press, let selected = gesture?.modifier else { return }
            guard start.matches(time: event.timestamp),
                  !escapeDown, modifier() == selected else { cancel(); return }
            if start.excludesAdjustment(flags: event.modifierFlags, modifier: selected) { gesture?.excluded = true }
            let point = position(event)
            if let point { gesture?.motion.point(point, at: event.timestamp) }
            let moved = start.moved(event: point, live: NSEvent.mouseLocation)
            press = start
            // The timer samples the window, independent of the mouse event rate.
            if moved { gesture?.dragged = true }
        case .leftMouseUp:
            #if DEBUG
            if losesNextRelease { losesNextRelease = false; return }
            #endif
            guard let press, press.canRelease(number: mouseNumber(event), time: event.timestamp)
            else { cancel(); return }
            finish(at: position(event) ?? NSEvent.mouseLocation, time: event.timestamp, flags: event.modifierFlags)
        default:
            break
        }
    }

    private func sample(for id: UUID) {
        guard let press, press.id == id else { return }
        guard let current = gesture, ManagedWindow.trusted,
              modifier() == current.modifier else { cancel(); return }
        let escape = escapeDown
        if DragSafety.excludesAdjustment(NSEvent.modifierFlags, escape: escape, modifier: current.modifier) {
            gesture?.excluded = true
        }
        if escape { cancel(); return }
        if let window = current.window, !window.appIsFrontmost { cancel(); return }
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
        // Read the pointer first, so the window can only trail its path.
        gesture?.motion.point(NSEvent.mouseLocation, at: ProcessInfo.processInfo.systemUptime)
        guard let surface = current.surface.current() else { cancel(); return }
        gesture?.motion.frame(surface.frame, at: ProcessInfo.processInfo.systemUptime)
        _ = refreshPreview()
        // Look the window up before a late modifier, but do not keep asking an app that cannot answer.
        if self.press?.id == id, let latest = gesture, latest.motion.proven, latest.window == nil, latest.lookups < 3,
           lookUp(latest) == false { cancel() }
    }

    /// True for a confirmed window, false when the policy refuses it, nil while the answer can still change.
    private func lookUp(_ current: Gesture) -> Bool? {
        let now = ProcessInfo.processInfo.systemUptime
        guard let id = press?.id, now >= current.nextLookup,
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == current.surface.pid
        else { return nil }
        let found = exactWindow(current.surface, in: app, recent: current.motion.frames)
        // A new press or cancellation may have ended this gesture while Accessibility was blocking.
        guard press?.id == id else { return nil }
        gesture?.lookups += 1
        gesture?.nextLookup = ProcessInfo.processInfo.systemUptime + 0.1
        guard let found else { return nil }
        guard allowed(found) else { return false }
        gesture?.window = found
        return true
    }

    /// The focused window counts only if its frame fits this surface and no sibling window.
    private func exactWindow(_ surface: DragSurface, in app: NSRunningApplication, recent: [CGRect]) -> ManagedWindow? {
        guard let window = try? focusedWindow(app), let before = surface.current(),
              let frame = try? window.dragFrame(), let after = surface.current() else { return nil }
        let siblings = DragSurface.onscreen()
        // A busy app can report a position that the window server has already left.
        let exact = [before.frame, after.frame]
        guard surface.matches(frame, between: exact, among: siblings)
                || surface.matches(frame, between: exact + recent, among: siblings) else { return nil }
        return window
    }

    private func refreshPreview() -> Bool {
        guard let current = gesture, current.dragged, let started = press else { return false }
        let result = DragActivation.evaluate(
            verified: current.verified,
            active: DragSafety.matches(NSEvent.modifierFlags, modifier: current.modifier),
            latched: current.shortcut.active != nil, pending: current.shortcut.pending != nil,
            live: {
                press?.id == started.id && !escapeDown && ManagedWindow.trusted
                    && modifier() == current.modifier
            },
            held: { leftDown },
            moving: { current.motion.proven },
            focused: { current.window.map(stillFocused) ?? lookUp(current) }
        )
        guard press?.id == started.id else { return false }
        // A newer shortcut may have arrived during an AX operation. Never let
        // stale feedback supersede it. A failed live or focus check stays terminal.
        guard result == .cancel || gesture?.shortcut.sameRequest(as: current.shortcut) == true else { return false }
        switch result {
        case .cancel: cancel()
        case .hide, .wait:
            // An active layout stays visible while a replacement is pending.
            if current.shortcut.active == nil { overlay.hide() }
        case .show:
            _ = gesture?.shortcut.promote()
            // A direct modifier may have been released while waiting on AX.
            guard let latest = gesture, latest.shortcut.active != nil
                    || DragSafety.matches(NSEvent.modifierFlags, modifier: current.modifier)
            else { overlay.hide(); return false }
            preview(latest, at: NSEvent.mouseLocation)
            return true
        }
        return false
    }

    private func preview(_ current: Gesture, at point: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
            overlay.hide()
            return
        }
        let frame = screen.visibleFrame
        let template = current.shortcut.active ?? layout(screen)
        let target = template.target(at: point, in: frame)
        overlay.show(zones: template.frames(in: frame), selected: target)
    }

    private func finish(at point: CGPoint, time: TimeInterval, flags: NSEvent.ModifierFlags) {
        guard var current = gesture, let press else { cancel(); return }
        cancel()
        // Never reinterpret an unverified shortcut as a direct drop or a lesson.
        guard current.dragged, current.shortcut.pending == nil, modifier() == current.modifier,
              DragSafety.canFinish(escape: escapeDown, leftDown: leftDown) else { return }
        current.motion.point(point, at: time)
        let route = DragSafety.completion(flags: flags, latched: current.shortcut.active != nil,
                                          excluded: current.excluded, modifier: current.modifier)
        var placement: ZoneDrag.Placement?
        if route == .snap {
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
            var drag = ZoneDrag(originalFrame: current.motion.start, template: current.shortcut.active ?? layout(screen))
            if let shortcut = current.shortcut.active { drag.latch(shortcut) }
            // Freeze the target at mouse-up. Settling may only confirm it, never change it.
            let active = DragSafety.matches(flags, modifier: current.modifier)
            placement = drag.drop(at: point, in: screen.visibleFrame, modifierOnly: active)
        }
        guard route == .adjustment || placement != nil else { return }
        // A grip belongs to the window in front, even if the press point lies over another one.
        if route == .adjustment, let edge = current.edge.current(), edge.frame != current.edge.frame {
            current.surface = current.edge
        }
        let released = current
        settling = Task { [weak self] in
            var current = released
            guard let self, let frame = await self.rest(&current, snapping: placement != nil),
                  placement != nil || Self.adjusted(current, to: frame, point: point) else { return }
            if placement != nil { await self.counted(press) }
            let count = self.pressCounter
            guard let window = await self.confirm(current, frame: frame) else { return }
            // Accessibility may have blocked for a while. Let any queued press arrive and cancel this task.
            try? await Task.sleep(for: DragSafety.settleInterval)
            // The counter is a second witness here. It can miss a very recent press, never invent one.
            guard self.released(current), self.pressCounter == count || placement == nil, window.appIsFrontmost,
                  current.surface.current()?.frame == frame else { return }
            self.settling = nil
            if let placement {
                self.drop(window, placement)
            } else if !DragSafety.excludesAdjustment(NSEvent.modifierFlags, escape: false, modifier: current.modifier) {
                self.adjusted(window)
            }
        }
    }

    /// A plain move or resize by hand. A move may end at a changed distance from the pointer.
    private static func adjusted(_ current: Gesture, to frame: CGRect, point: CGPoint) -> Bool {
        let start = current.surface.frame
        return DragSafety.manuallyAdjusted(from: start, to: frame, anchor: current.motion.anchor, point: point)
            || current.surface.frame == current.motion.start && current.motion.proven && frame.size == start.size
                && hypot(frame.minX - start.minX, frame.minY - start.minY) >= 5
    }

    /// Wait for the window server to finish. Two equal samples in a row mean the window is at rest.
    private func rest(_ current: inout Gesture, snapping: Bool) async -> CGRect? {
        let deadline = ContinuousClock.now + DragSafety.settleLimit
        var previous: CGRect?
        for attempt in 0...DragSafety.settleAttempts {
            if attempt > 0 { try? await Task.sleep(for: DragSafety.settleInterval) }
            let gesture = current
            var motion = current.motion
            let step = DragRelease.check(
                attempt: attempt, previous: &previous,
                live: { released(gesture, before: deadline) },
                frame: { gesture.surface.current()?.frame },
                settled: { frame in
                    let now = ProcessInfo.processInfo.systemUptime
                    motion.frame(frame, at: now)
                    return !snapping || motion.settled(frame, at: now)
                })
            current.motion = motion
            switch step {
            case .wait: continue
            case .abort: return nil
            case .drop: return previous
            }
        }
        return nil
    }

    /// The exact window must still be focused, allowed and at the frame where the drag left it.
    private func confirm(_ current: Gesture, frame: CGRect) async -> ManagedWindow? {
        let deadline = ContinuousClock.now + DragSafety.confirmLimit
        while released(current, before: deadline) {
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == current.surface.pid
            else { return nil }
            if let found = exactWindow(current.surface, in: app, recent: []) {
                guard current.window.map({ $0.same(as: found) }) ?? true, stillFocused(found),
                      current.surface.current()?.frame == frame,
                      released(current, before: deadline) else { return nil }
                return current.window ?? found
            }
            // The app may still report the position from before the release.
            try? await Task.sleep(for: DragSafety.settleInterval)
        }
        return nil
    }

    /// A new press cancels the task, so cancellation is part of every check.
    private func released(_ current: Gesture, before deadline: ContinuousClock.Instant? = nil) -> Bool {
        !Task.isCancelled && deadline.map { ContinuousClock.now < $0 } ?? true && ManagedWindow.trusted
            && modifier() == current.modifier && DragSafety.canFinish(escape: escapeDown, leftDown: leftDown)
    }

    /// Placement stops when the system counter reports a new press. After a quick drag the counter may
    /// not include the drag itself yet, so wait for that instead of mistaking it for a later click.
    private func counted(_ press: DragPress) async {
        while !Task.isCancelled, press.awaitsCounter(pressCounter, now: ProcessInfo.processInfo.systemUptime) {
            try? await Task.sleep(for: DragSafety.settleInterval)
        }
    }

    // The system refreshes this counter only about twice a second. It must never decide
    // whether a drag is still the same one. Mouse events and the button state do that.
    // Before a drop, once it includes the drag itself, any further change is a new press.
    private var pressCounter: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }

    private func stillFocused(_ window: ManagedWindow) -> Bool {
        allowed(window) && window.stillFocused()
    }
}

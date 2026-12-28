import AppKit
import RepriseCore

enum DragSafety {
    static let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]

    /// Resize grips extend slightly inside and outside the window frame.
    static let grip: CGFloat = 12

    static let maxLag: CGFloat = 64
    static let settleAttempts = 3
    static let settleInterval: Duration = .milliseconds(20)
    static let settleLimit: Duration = .milliseconds(120)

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

    /// One axis follows the pointer strictly while the other stops at a visible edge.
    static func edgeLimited(from start: CGRect, to end: CGRect, anchor: CGPoint, point: CGPoint,
                            visible: CGRect) -> Bool {
        guard start.size == end.size, start.contains(anchor), end.contains(point) else { return false }
        let dx = end.minX - start.minX, dy = end.minY - start.minY
        let px = point.x - anchor.x, py = point.y - anchor.y
        let followsX = abs(dx - px) <= 3, followsY = abs(dy - py) <= 3
        guard hypot(dx, dy) >= 5, hypot(px, py) >= 5, followsX != followsY else { return false }
        return followsX
            ? stopped(dy, pointer: py, low: end.minY - visible.minY, high: end.maxY - visible.maxY)
            : stopped(dx, pointer: px, low: end.minX - visible.minX, high: end.maxX - visible.maxX)
    }

    /// Preview only. The frame must trail the pointer along the same path.
    static func lagging(from start: CGRect, to end: CGRect, anchor: CGPoint, point: CGPoint) -> Bool {
        guard start.size == end.size, start.contains(anchor), end.contains(point) else { return false }
        let dx = end.minX - start.minX, dy = end.minY - start.minY
        let px = point.x - anchor.x, py = point.y - anchor.y
        return hypot(dx, dy) >= 5 && hypot(px, py) >= 5 && hypot(px - dx, py - dy) <= maxLag
            && trails(dx, pointer: px) && trails(dy, pointer: py)
            && abs(dx * py - dy * px) <= 3 * hypot(px, py)
    }

    /// Preview only. One axis is stopped at a visible edge while the other trails the pointer.
    static func edgeLagging(from start: CGRect, to end: CGRect, anchor: CGPoint, point: CGPoint,
                            visible: CGRect) -> Bool {
        guard start.size == end.size, start.contains(anchor), end.contains(point),
              visible.contains(point) else { return false }
        let dx = end.minX - start.minX, dy = end.minY - start.minY
        let px = point.x - anchor.x, py = point.y - anchor.y
        let stoppedX = stopped(dx, pointer: px, low: end.minX - visible.minX, high: end.maxX - visible.maxX)
        let stoppedY = stopped(dy, pointer: py, low: end.minY - visible.minY, high: end.maxY - visible.maxY)
        // Two stopped axes mean a corner.
        guard stoppedX != stoppedY else { return false }
        let (moved, pointer) = stoppedX ? (dy, py) : (dx, px)
        let held = stoppedX ? abs(px - dx) : abs(py - dy)
        let lag = abs(pointer) - abs(moved)
        // A lag within 3 points belongs to the strict checks.
        return held > 3 && moved * pointer > 0 && abs(moved) >= 5 && lag > 3 && lag <= maxLag
    }

    enum SettleStep { case wait, drop, abort }

    static func settle(attempt: Int, moved: Bool, live: Bool) -> SettleStep {
        guard live, attempt <= settleAttempts else { return .abort }
        if moved { return .drop }
        return attempt < settleAttempts ? .wait : .abort
    }

    private static func stopped(_ moved: CGFloat, pointer: CGFloat, low: CGFloat, high: CGFloat) -> Bool {
        pointer > 0 ? moved >= -1 && moved < pointer && abs(high) <= 1
                    : moved <= 1 && moved > pointer && abs(low) <= 1
    }

    private static func trails(_ moved: CGFloat, pointer: CGFloat) -> Bool {
        moved >= min(0, pointer) - 3 && moved <= max(0, pointer) + 3
    }

    static func canFinish(escape: Bool, leftDown: Bool, press: UInt32, current: UInt32) -> Bool {
        // A whole click can occur during a delayed AX read.
        !escape && !leftDown && press == current
    }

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

/// Observes only drags of the focused window. The caller owns placement
/// and undo. No event is consumed or retained.
@MainActor
public final class ShiftDrag {
    private struct Gesture {
        let window: ManagedWindow
        let frame: CGRect
        let anchor: CGPoint
        var baseline: DragBaseline?
        var baselineRetry: DragBaseline.Retry?
        // The setting at mouse-down. A later change cancels the gesture.
        let modifier: ZoneModifier
        var shortcut = DragShortcut()
        var dragged = false
        var verified = false
        var attemptedDirectPreview = false
        // Remember snap intent even if the modifier is released before mouse-up.
        var excluded = false
    }

    private let modifier: () -> ZoneModifier
    private let layout: (NSScreen) -> ZoneTemplate
    private let allowed: (ManagedWindow) -> Bool
    private let drop: (ManagedWindow, ZoneDrag.Placement) -> Void
    private let adjusted: (ManagedWindow) -> Void
    private let overlay = ZoneOverlay()
    private var gesture: Gesture?
    // Only the preceding tick of this gesture, or an older one within its original
    // deadline while a verified window lacks geometry. Never passed to release or learning.
    private var evidence = DragPreviewEvidence()
    private var recovery: FocusRecovery?
    // Captured once per press, also while no window has been acquired yet.
    private var pressModifier: ZoneModifier?
    // Never let a delayed AX result cross into a later mouse press.
    private var press: DragPress?
    private var pressCount: UInt32? { press?.input }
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
        recovery = nil
        pressModifier = nil
        press = nil
        timer?.invalidate()
        timer = nil
        gesture = nil
        evidence = .init()
        overlay.hide()
    }

    /// Return true when the preview is ready now. A shortcut during an observed
    /// drag may remain pending while the first AX frame catches up.
    public func latch(_ layout: ZoneLayout) -> Bool { latch(.preset(layout)) }

    public func latch(_ layout: ZoneTemplate) -> Bool {
        // Even a failed attempt signals snap intent.
        gesture?.excluded = true
        recovery?.excluded = true
        guard let press, gesture != nil, leftDown else { return false }
        guard !escapeDown, press.input == inputCount, ManagedWindow.trusted, modifier() == pressModifier
        else { cancel(); return false }
        guard press.canRequest(at: NSEvent.mouseLocation) else { return false }
        // Never carry this request to a replacement handle. A tiny event alone
        // cannot activate the shortcut, even when the timer runs first.
        recovery = nil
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
            let point = position(event) ?? NSEvent.mouseLocation
            guard leftDown, !escapeDown, ManagedWindow.trusted,
                  NSScreen.screens.contains(where: { $0.frame.contains(point) }),
                  let start = DragPress(clickCount: event.clickCount, input: inputCount, number: mouseNumber(event),
                                        timestamp: event.timestamp, now: ProcessInfo.processInfo.systemUptime,
                                        anchor: point) else { return }
            press = start
            let selected = modifier()
            pressModifier = selected
            let excluded = start.excludesAdjustment(flags: event.modifierFlags, modifier: selected)
            recovery = FocusRecovery(anchor: point, startedAt: event.timestamp, excluded: excluded)
            // This may still be the previously focused window, so it stays provisional.
            let input = start.input
            recovery?.valid(recoveryInput())
            if let window = frontWindow(), allowed(window) {
                guard press?.id == start.id else { return }
                let before = recoveryInput()
                guard inputCount == input, !before.escape, before.leftDown else { cancel(); return }
                recovery?.valid(before)
                if let frame = try? window.dragFrame(), DragSafety.nearFrame(frame, point: point) {
                    // AX focus lookup can finish after the first few points of a drag.
                    // Keep the original anchor and the earliest observed undo frame.
                    guard press?.id == start.id else { return }
                    let after = recoveryInput()
                    recovery?.valid(after)
                    let held = after.leftDown && !after.escape && inputCount == input
                    let elapsed = after.now - event.timestamp
                    let baseline = DragBaseline(press: point, start: frame, before: before.pointer,
                                                after: after.pointer, held: held, elapsed: elapsed)
                    let retry = DragBaseline.Retry(press: point, start: frame, before: before.pointer,
                                                   after: after.pointer, held: held, elapsed: elapsed)
                    begin(window, frame: frame, anchor: point, modifier: selected, excluded: excluded,
                          baseline: baseline, retry: retry)
                }
            }
            guard press?.id == start.id else { return }
            guard inputCount == input, !escapeDown, ManagedWindow.trusted,
                  modifier() == selected else { cancel(); return }
            recovery?.valid(recoveryInput())
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, id = start.id] _ in
                MainActor.assumeIsolated { self?.sample(for: id) }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        case .leftMouseDragged:
            dragGeneration &+= 1
            guard var start = press, let selected = pressModifier else { return }
            guard start.matches(time: event.timestamp, current: inputCount),
                  !escapeDown, modifier() == selected else { cancel(); return }
            if start.excludesAdjustment(flags: event.modifierFlags, modifier: selected) {
                gesture?.excluded = true
                recovery?.excluded = true
            }
            let moved = start.moved(event: position(event), live: NSEvent.mouseLocation)
            press = start
            guard moved else {
                recovery?.valid(recoveryInput())
                return
            }
            recovery = nil // Either pointer sample can freeze the handle, permanently.
            guard gesture != nil else { cancel(); return }
            gesture?.dragged = true
            // Probe immediately on the first direct gesture instead of waiting a display tick.
            // Further motion is sampled by the timer, independent of the mouse event rate.
            if gesture?.attemptedDirectPreview == false, gesture?.verified == false,
               gesture?.shortcut.pending == nil, DragSafety.matches(event.modifierFlags, modifier: selected),
               DragSafety.matches(NSEvent.modifierFlags, modifier: selected) {
                gesture?.attemptedDirectPreview = true
                _ = refreshPreview()
            }
        case .leftMouseUp:
            guard let press, press.canRelease(number: mouseNumber(event), time: event.timestamp, current: inputCount)
            else { cancel(); return }
            finish(at: position(event) ?? NSEvent.mouseLocation, flags: event.modifierFlags)
        default:
            break
        }
    }

    private func begin(_ window: ManagedWindow, frame: CGRect, anchor: CGPoint, modifier: ZoneModifier,
                       excluded: Bool, baseline: DragBaseline? = nil, retry: DragBaseline.Retry? = nil) {
        guard NSScreen.screens.contains(where: { $0.frame.contains(anchor) }) else { return }
        evidence = .init()
        gesture = Gesture(window: window, frame: frame, anchor: anchor, baseline: baseline,
                          baselineRetry: retry, modifier: modifier, excluded: excluded)
    }

    private func recoveryInput() -> FocusRecovery.Input {
        .init(now: ProcessInfo.processInfo.systemUptime, pointer: NSEvent.mouseLocation,
              leftDown: leftDown, escape: escapeDown)
    }

    private func recover() {
        guard var attempt = recovery, let press else { return }
        guard let selected = pressModifier, modifier() == selected else { cancel(); return }
        // Keep the original frame for a late modifier, but do not poll AX on
        // an ordinary repeated click unless direct snap intent is present.
        let enabled = press.canProbe(flags: NSEvent.modifierFlags, modifier: selected)
        if attempt.due(recoveryInput(), enabled: enabled),
           let window = frontWindow(), self.press?.id == press.id, attempt.valid(recoveryInput()),
           let frame = attempt.acquire(window, replacing: gesture?.window, same: { $0.same(as: $1) },
                                       frame: { window in
                                           guard allowed(window) else { return nil }
                                           return try? window.dragFrame()
                                       }, live: { recoveryInput() }) {
            // A new press, cancellation, shortcut or actual motion may have
            // invalidated this recovery while AX was blocking.
            guard self.press?.id == press.id, recovery?.open == true else { return }
            guard modifier() == selected, inputCount == press.input, ManagedWindow.trusted
            else { cancel(); return }
            begin(window, frame: frame, anchor: attempt.anchor, modifier: selected,
                  excluded: attempt.excluded || recovery?.excluded == true)
        }
        guard self.press?.id == press.id, recovery != nil else { return }
        let live = recoveryInput()
        if live.escape || inputCount != press.input { cancel(); return }
        attempt.excluded = attempt.excluded || recovery?.excluded == true
        recovery = attempt.valid(live) && recovery?.open == true ? attempt : nil
        if gesture == nil && recovery == nil { cancel() }
    }

    private func sample(for id: UUID) {
        guard press?.id == id else { return }
        guard gesture != nil || recovery != nil, ManagedWindow.trusted, pressCount == inputCount,
              let selected = pressModifier, modifier() == selected else { cancel(); return }
        let escape = escapeDown
        let flags = NSEvent.modifierFlags
        if DragSafety.excludesAdjustment(flags, escape: escape, modifier: selected) {
            gesture?.excluded = true
            recovery?.excluded = true
        }
        if escape { cancel(); return }
        if leftDown { recover() }
        guard press?.id == id else { return }
        if let current = gesture, current.dragged, !current.window.appIsFrontmost { cancel(); return }
        // A monitor can miss mouse-up. Allow any queued mouse-up to run first.
        guard leftDown else {
            timer?.invalidate()
            let pending = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                if self?.timer === pending { self?.cancel() }
            }
            return
        }
        _ = refreshPreview()
    }

    /// `missing` means a verified window without geometry, never a failed read.
    private typealias Probe = (moved: Bool, frame: CGRect?, before: DragPreviewPoint, after: CGPoint, missing: Bool)

    private func refreshPreview() -> Bool {
        guard var current = gesture, current.dragged, let started = press else { return false }
        let input = started.input
        // Take the earlier sample. Every exit drops it unless this probe stores a new one.
        var prior = evidence
        evidence = .init()
        if !current.verified && current.shortcut.pending != nil {
            // A provisional overlay cannot outlive direct eligibility.
            overlay.hide()
            guard current.shortcut.probeDue(at: .now) else { return false }
            gesture?.shortcut = current.shortcut
        }
        var probe: Probe?
        let retry = current.baselineRetry
        let generation = dragGeneration
        let flags = NSEvent.modifierFlags
        current.baselineRetry = nil
        func direct() -> Bool {
            !current.verified && current.shortcut.pending == nil && current.shortcut.active == nil
                && DragSafety.matches(NSEvent.modifierFlags, modifier: current.modifier)
        }
        // Reuses the probed frame, but always checks the live pointer and sample age.
        func supported(at point: CGPoint) -> Bool {
            guard direct(), let probe, let frame = probe.frame else { return false }
            return prior.supportsPreview(from: current.frame, to: frame, anchor: current.anchor,
                                         probe: probe.before, current: point,
                                         now: ProcessInfo.processInfo.systemUptime)
        }
        let result = DragActivation.evaluate(
            verified: current.verified,
            active: DragSafety.matches(flags, modifier: current.modifier),
            latched: current.shortcut.active != nil, pending: current.shortcut.pending != nil,
            live: {
                press?.id == started.id && inputCount == input && !escapeDown && ManagedWindow.trusted
                    && modifier() == current.modifier && current.window.appIsFrontmost
            },
            held: { leftDown },
            moving: {
                // Consume before AX so a reentrant callback cannot claim this retry.
                if retry != nil { gesture?.baselineRetry = nil }
                let latest = previewMoving(current)
                probe = latest
                return latest.moved
            },
            focused: { stillFocused(current) },
            retryBaseline: {
                guard let retry, let probe, let frame = probe.frame,
                      press?.id == started.id, dragGeneration == generation,
                      let latest = gesture, latest.window === current.window,
                      !latest.verified, latest.baseline == nil,
                      latest.shortcut.allowsBaseline(from: current.shortcut, direct: direct(),
                                                     stableKeys: flags == NSEvent.modifierFlags) else { return }
                let held = leftDown && !escapeDown && inputCount == input
                let elapsed = ProcessInfo.processInfo.systemUptime - started.timestamp
                gesture?.baseline = retry.baseline(frame: frame, before: probe.before.point, after: probe.after,
                                                   held: held, elapsed: elapsed)
            },
            hint: { supported(at: NSEvent.mouseLocation) }
        )
        guard press?.id == started.id else { return false }
        // A newer shortcut may have arrived during either AX operation. Never let
        // stale feedback supersede it. A failed live or focus check stays terminal.
        guard result == .cancel || gesture?.shortcut.sameRequest(as: current.shortcut) == true else { return false }
        if result == .hide, !current.verified, current.modifier != .disabled,
           flags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad]).isEmpty {
            // Plain dragging reads no frame. Keep only its latest pointer sample for a late modifier.
            evidence = .init(after: result, sample: .init(point: NSEvent.mouseLocation,
                                                          time: ProcessInfo.processInfo.systemUptime))
        } else if let probe, probe.frame != nil, leftDown, direct() {
            evidence = .init(after: result, sample: probe.before, matched: prior.matched)
        } else if let probe, probe.missing, leftDown, direct() {
            evidence = prior.afterMissingFrame(result)
        }
        switch result {
        case .cancel: cancel()
        case .hide: overlay.hide()
        case .wait:
            // Only a provisional overlay can be visible before verification.
            if !current.verified { overlay.hide() }
        case .hint:
            // Focus may have been slow. Use one fresh point for both the check and the overlay.
            let point = NSEvent.mouseLocation
            guard leftDown, inputCount == input, !escapeDown, supported(at: point) else {
                evidence.hinted = false
                overlay.hide()
                return false
            }
            preview(current, at: point)
        case .show:
            current.verified = true
            _ = current.shortcut.promote()
            gesture = current
            // A direct modifier may have been released while waiting on AX.
            guard current.shortcut.active != nil || DragSafety.matches(NSEvent.modifierFlags, modifier: current.modifier)
            else { overlay.hide(); return false }
            preview(current, at: NSEvent.mouseLocation)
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

    private func finish(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let current = gesture, let input = pressCount else { cancel(); return }
        cancel()
        // Never reinterpret an unverified shortcut as a direct drop or a lesson.
        guard current.dragged, current.shortcut.pending == nil, modifier() == current.modifier,
              DragSafety.canFinish(escape: escapeDown, leftDown: leftDown, press: input, current: inputCount)
        else { return }
        switch DragSafety.completion(flags: flags, latched: current.shortcut.active != nil,
                                     excluded: current.excluded || current.verified,
                                     modifier: current.modifier) {
        case .ignore: return
        case .adjustment:
            finishAdjustment(current, at: point, input: input)
            return
        case .snap: break
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return }
        var drag = ZoneDrag(originalFrame: current.frame, template: current.shortcut.active ?? layout(screen))
        if let shortcut = current.shortcut.active { drag.latch(shortcut) }
        // Freeze the target at mouse-up. Settling may only confirm it, never change it.
        let active = DragSafety.matches(flags, modifier: current.modifier)
        guard let placement = drag.drop(at: point, in: screen.visibleFrame, modifierOnly: active) else { return }
        let deadline = ContinuousClock.now + DragSafety.settleLimit
        var previous: CGRect?
        switch check(current, point: point, attempt: 0, input: input, deadline: deadline, previous: &previous) {
        case .abort: return
        case .drop: drop(current.window, placement)
        case .wait:
            let first = previous
            settling = Task { [weak self] in
                var previous = first
                for attempt in 1...DragSafety.settleAttempts {
                    try? await Task.sleep(for: DragSafety.settleInterval)
                    guard let self, !Task.isCancelled else { return }
                    switch self.check(current, point: point, attempt: attempt, input: input,
                                      deadline: deadline, previous: &previous) {
                    case .wait: continue
                    case .abort: return
                    case .drop:
                        self.settling = nil
                        self.drop(current.window, placement)
                        return
                    }
                }
            }
        }
    }

    private func check(_ current: Gesture, point: CGPoint, attempt: Int, input: UInt32,
                       deadline: ContinuousClock.Instant, previous: inout CGRect?) -> DragSafety.SettleStep {
        func live() -> Bool {
            !Task.isCancelled && ContinuousClock.now < deadline && ManagedWindow.trusted && current.window.appIsFrontmost
                && modifier() == current.modifier
                && DragSafety.canFinish(escape: escapeDown, leftDown: leftDown, press: input, current: inputCount)
        }
        return DragRelease.check(
            attempt: attempt, expectedSize: current.frame.size, previous: &previous, live: live,
            frame: { try current.window.dragFrame() }, focused: { stillFocused(current) },
            proven: { frame, prior in
                proven(current, frame: frame, at: point)
                    || current.baseline?.confirmed(to: frame, point: point, previous: prior, attempt: attempt) == true
            }
        )
    }

    // A press may have occurred during a blocking AX read, before its
    // mouse-down notification reaches our existing monitor.
    private var inputCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }

    /// Only `moved` proves motion. The other fields bracket this same AX read.
    private func previewMoving(_ current: Gesture) -> Probe {
        let before = DragPreviewPoint(point: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
        let reading: CGRect?
        do { reading = try current.window.dragFrame() }
        catch { return (false, nil, before, before.point, false) }
        guard let frame = reading else { return (false, nil, before, before.point, true) }
        // Read the pointer after AX, so a slow call cannot put the frame ahead of it.
        let point = NSEvent.mouseLocation
        if proven(current, frame: frame, at: point)
            || current.baseline?.translated(to: frame, point: point) == true
            || DragSafety.lagging(from: current.frame, to: frame, anchor: current.anchor, point: point) {
            return (true, frame, before, point, false)
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
            return (false, frame, before, point, false)
        }
        let moved = DragSafety.edgeLagging(from: current.frame, to: frame, anchor: current.anchor,
                                           point: point, visible: screen.visibleFrame)
        return (moved, frame, before, point, false)
    }

    private func proven(_ current: Gesture, frame: CGRect, at point: CGPoint) -> Bool {
        if DragSafety.translated(from: current.frame, to: frame, anchor: current.anchor, point: point) { return true }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return false }
        return DragSafety.edgeLimited(from: current.frame, to: frame, anchor: current.anchor,
                                      point: point, visible: screen.visibleFrame)
    }

    private func finishAdjustment(_ current: Gesture, at point: CGPoint, input: UInt32) {
        guard ManagedWindow.trusted, let frame = try? current.window.dragFrame(),
              DragSafety.manuallyAdjusted(from: current.frame, to: frame, anchor: current.anchor, point: point),
              stillFocused(current),
              // AX calls can be slow, so check trust, the setting and live input last.
              ManagedWindow.trusted,
              modifier() == current.modifier,
              !DragSafety.excludesAdjustment(NSEvent.modifierFlags, escape: false, modifier: current.modifier),
              DragSafety.canFinish(escape: escapeDown, leftDown: leftDown, press: input, current: inputCount)
        else { return }
        adjusted(current.window)
    }

    private func frontWindow() -> ManagedWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return try? ManagedWindow.focused(in: app)
    }

    private func stillFocused(_ current: Gesture) -> Bool {
        allowed(current.window) && current.window.stillFocused()
    }
}

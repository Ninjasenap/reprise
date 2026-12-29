import AppKit
import RepriseCore
import SwiftUI

/// Pure rules for reviewing the selected project with a plain R in the ordinary keyboard dial.
enum DialReviewKey {
    /// kVK_ANSI_R
    static let keyCode: UInt16 = 15

    /// True only for an unmodified, non-repeating R. Caps Lock is ignored.
    static func isTrigger(code: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool) -> Bool {
        let relevant = modifiers.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        return code == keyCode && !isRepeat && relevant.isEmpty
    }

    /// The id to review, or nil when R must do nothing and leave the dial open.
    static func target(candidate: UUID?, active: UUID, mode: DialMode, held: Bool,
                       hasCallback: Bool, isBusy: Bool) -> UUID? {
        guard mode == .switchProject, !held, hasCallback, !isBusy,
              let candidate, mode.allows(candidate, active: active) else { return nil }
        return candidate
    }
}

private final class DialPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var key: ((UInt16, NSEvent.ModifierFlags, Bool) -> Void)?
    var scroll: ((_ backwards: Bool) -> Void)?
    /// True if the press has been handled.
    var press: ((_ location: CGPoint) -> Bool)?
    var outside: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            key?(event.keyCode, event.modifierFlags, event.isARepeat)
        } else if event.type == .scrollWheel, event.momentumPhase.isEmpty, (event.phase == .began || event.phase.isEmpty) {
            if abs(event.scrollingDeltaY) > 0.1 { scroll?(event.scrollingDeltaY > 0) }
        } else if event.type == .leftMouseDown, press?(event.locationInWindow) == true {
            return
        } else {
            super.sendEvent(event)
        }
    }

    override func resignKey() {
        super.resignKey()
        outside?()
    }
}

@MainActor
final class DialController {
    private let ring = DialPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
    /// The ring's place in the panel, with y down. The panel also covers every fan.
    private var frame = CGRect.zero
    private var animates = false
    /// Updates left until the shadow follows the fan. The content reaches the window after the change.
    private var shadowUpdates = 0
    private var clock = ContinuousClock.now
    private var lastMouse = CGPoint.zero
    private var timer: Task<Void, Never>?
    private var items: [DialItem] = []
    private var active = UUID()
    private var state: Krans?
    private var held = false
    private var mode: DialMode = .switchProject
    private var blocked: Int?
    private var onSelect: ((UUID) -> Void)?
    private var onWindow: ((UUID, DialWindow) -> Void)?
    private var onRecall: ((UUID) -> Void)?
    private var time: Duration { clock.duration(to: .now) }
    var visible: Bool { state != nil && ring.isVisible }

    /// Set by the owner to report ongoing work. While true, R does nothing and the dial stays open.
    var isBusy: @MainActor () -> Bool = { false }

    private let pointer: () -> CGPoint

    init(pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.pointer = pointer
        ring.backgroundColor = .clear
        ring.isOpaque = false
        ring.hidesOnDeactivate = false
        ring.isReleasedWhenClosed = false
        ring.level = .popUpMenu
        ring.hasShadow = true
        ring.animationBehavior = .none
        ring.isExcludedFromWindowsMenu = true
        ring.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        ring.title = "Reprise · Krans"
        ring.outside = { [weak self] in self?.cancel() }
        ring.key = { [weak self] code, modifiers, isRepeat in
            self?.key(code, modifiers: modifiers, isRepeat: isRepeat)
        }
        ring.scroll = { [weak self] in self?.stepSector(backwards: $0) }
        ring.press = { [weak self] in self?.press($0) == true }
    }

    func show(_ choices: [DialItem], active: UUID, held: Bool, screen: NSScreen,
              mode: DialMode = .switchProject, onRecall: ((UUID) -> Void)? = nil,
              onWindow: ((UUID, DialWindow) -> Void)? = nil, onSelect: @escaping (UUID) -> Void) {
        if visible {
            if !held { cancel() }
            return
        }
        guard choices.count <= ProjectBook.maximumProjects,
              let source = choices.first(where: { $0.id == active }) else { return }
        let ids = choices.map(\.id)
        guard Set(ids).count == ids.count, mode.hasTarget(in: ids, active: active) else { return }
        let visible = screen.visibleFrame
        lastMouse = pointer()
        let point = held ? lastMouse : CGPoint(x: visible.midX, y: visible.midY)
        guard let place = RingGeometry.placement(near: point, in: visible, diameter: RingGeometry.preferred,
                                                 windows: choices.map(\.windows.count)) else {
            NSSound.beep()
            return
        }
        ring.setFrame(place.panel, display: false)
        frame = CGRect(x: place.ring.minX - place.panel.minX, y: place.panel.maxY - place.ring.maxY,
                       width: place.ring.width, height: place.ring.height)
        animates = Self.animates
        begin(choices, active: active, held: held, mode: mode, diameter: place.ring.width,
              opening: local(lastMouse), onRecall: onRecall, onWindow: onWindow, onSelect: onSelect)
        refresh()
        ring.makeKeyAndOrderFront(nil)
        let hint = mode == .switchProject && !held && onRecall != nil && !isBusy()
            ? " Tryck R för att granska markerat projekt." : ""
        announce("\(mode.actionName). Aktivt projekt, \(source.project.name)." + hint)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.visible == true else { return }
                self?.tick()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private static var animates: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && SystemWindowAnimationStore().read().animates
    }

    private func begin(_ choices: [DialItem], active: UUID, held: Bool, mode: DialMode,
                       diameter: CGFloat, opening: CGPoint, onRecall: ((UUID) -> Void)?,
                       onWindow: ((UUID, DialWindow) -> Void)?, onSelect: @escaping (UUID) -> Void) {
        let ids = choices.map(\.id)
        clock = .now
        self.active = active
        self.mode = mode
        blocked = mode.blockedIndex(in: ids, active: active)
        self.items = choices
        self.onSelect = onSelect
        self.onWindow = onWindow
        self.onRecall = onRecall
        self.held = held
        ring.title = "Reprise · Krans · " + mode.actionName
        state = Krans(ids: ids, active: active, diameter: diameter,
                      opening: opening, windows: choices.map(\.windows.count),
                      choosesWindows: mode == .switchProject && onWindow != nil)
    }

    #if DEBUG
    /// Drive the same selection and delivery state without showing panels or installing a timer.
    func prepareForTesting(_ choices: [DialItem], active: UUID, held: Bool, mode: DialMode,
                           onRecall: ((UUID) -> Void)?, onWindow: ((UUID, DialWindow) -> Void)? = nil,
                           onSelect: @escaping (UUID) -> Void) {
        cancel()
        frame = CGRect(x: 0, y: 0, width: RingGeometry.preferred, height: RingGeometry.preferred)
        begin(choices, active: active, held: held, mode: mode, diameter: RingGeometry.preferred, opening: .zero,
              onRecall: onRecall, onWindow: onWindow, onSelect: onSelect)
    }

    var stateForTesting: Krans? { state }
    /// The ring's upper left corner on the screen.
    var originForTesting: CGPoint { CGPoint(x: ring.frame.minX + frame.minX, y: ring.frame.maxY - frame.minY) }
    func tickForTesting() { tick() }
    #endif

    private func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - ring.frame.minX - frame.minX, y: ring.frame.maxY - point.y - frame.minY)
    }

    /// The ring's own buttons take presses inside it. Everything else is decided here, by the same rules as a
    /// release, so that a press beside an icon still chooses it.
    private func press(_ location: CGPoint) -> Bool {
        press(at: CGPoint(x: location.x - frame.minX, y: ring.frame.height - location.y - frame.minY))
    }

    func press(at point: CGPoint) -> Bool {
        guard let state, hypot(point.x - frame.width / 2, point.y - frame.height / 2) > RingGeometry.outerRadius(frame.width)
        else { return false }
        guard let open = state.open, let hit = state.fan(of: open).hit(point) else {
            cancel()
            return true
        }
        switch hit {
        case .icon(let index) where state.choosesWindows: choose(open, window: index)
        case .icon, .edge: choose(open)
        }
        return true
    }

    private func choose(_ index: Int, window: Int? = nil) {
        let choice = state?.click(index, window: window, blocked: blocked)
        guard state?.finished == true else { return }
        finish(choice)
    }

    private func refresh() {
        guard let state else { return }
        let krans = KransView(items: items, active: active, state: state, mode: mode,
                              allowsRecall: recallTarget(at: state.candidate) != nil,
                              select: { [weak self] in self?.choose($0) }, changePage: { [weak self] in
            self?.state?.nextPage()
            self?.refresh()
        }, cancel: { [weak self] in self?.cancel() })
        let view = DialView(ring: krans, frame: frame, animates: animates) { [weak self] index, window in
            self?.choose(index, window: window)
        }
        if let host = ring.contentView as? NSHostingView<DialView> {
            host.rootView = view
        } else {
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            ring.contentView = host
        }
        shadowUpdates = 3
    }

    private func tick() {
        let before = highlight, p = pointer()
        if p != lastMouse {
            lastMouse = p
            state?.point(local(p), at: time)
        }
        _ = state?.settle(at: time)
        if before != highlight {
            refresh()
        } else if shadowUpdates > 0 {
            shadowUpdates -= 1
            ring.invalidateShadow()
        }
        if held && time > .seconds(20) { cancel() }
    }

    private var highlight: [Int?] { [state?.candidate, state?.window, state?.open] }

    func release() {
        guard held, state != nil else { return }
        tick()
        finish(state?.confirm(blocked: blocked))
    }

    private func stepSector(backwards: Bool) {
        state?.step(backwards: backwards, blocked: blocked)
        refresh()
        announceHighlight()
    }

    private func announceHighlight() {
        guard let state, let index = state.candidate else { return }
        let item = items[index]
        if let window = state.window {
            announce(item.windows[window].announcement(window, of: item.windows.count))
        } else {
            announce(mode.announcement(name: item.project.name, isActive: item.id == active,
                                       countLabel: item.countLabel))
        }
    }

    func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        guard state != nil else { return }
        switch code {
        case 53: cancel()
        case 36, 76, 49:
            finish(state?.confirm(blocked: blocked))
        case 123, 124:
            if state?.stepWindow(backwards: code == 123) == true {
                refresh()
                announceHighlight()
            } else {
                stepSector(backwards: code == 123)
            }
        case 125, 126:
            let before = highlight
            if code == 126 { state?.enterFan() } else { state?.leaveFan() }
            guard before != highlight else { return }
            refresh()
            announceHighlight()
        case DialReviewKey.keyCode:
            guard DialReviewKey.isTrigger(code: code, modifiers: modifiers, isRepeat: isRepeat) else { return }
            recall()
        default: break
        }
    }

    private func recallTarget(at index: Int?) -> UUID? {
        guard let index, items.indices.contains(index) else { return nil }
        return DialReviewKey.target(candidate: items[index].id, active: active, mode: mode, held: held,
                                    hasCallback: onRecall != nil, isBusy: isBusy())
    }

    private func recall() {
        guard let id = recallTarget(at: state?.candidate), let action = onRecall else { return }
        // Close and clear both callbacks first, so the review can never also switch project.
        cancel()
        action(id)
    }

    private func announce(_ text: String) {
        guard ring.isVisible else { return }
        NSAccessibility.post(element: ring, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    func cancel() {
        state?.cancel()
        finish(nil)
    }

    private func finish(_ choice: Krans.Choice?) {
        guard state != nil else { return }
        let action = onSelect, windowAction = onWindow
        let choice = choice.flatMap { mode.allows($0.id, active: active) ? $0 : nil }
        let window = choice?.window.flatMap { index in items.first { $0.id == choice?.id }?.windows[index] }
        state = nil
        held = false
        mode = .switchProject
        blocked = nil
        timer?.cancel()
        timer = nil
        onSelect = nil
        onRecall = nil
        onWindow = nil
        shadowUpdates = 0
        ring.orderOut(nil)
        ring.contentView = nil
        items = []
        guard let choice else { return }
        if let window { windowAction?(choice.id, window) } else { action?(choice.id) }
    }
}

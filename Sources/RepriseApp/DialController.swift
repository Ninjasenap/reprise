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
    /// Called for a movement or release that belongs to a press handled above. True if it did.
    var drag: (() -> Bool)?
    var lift: (() -> Bool)?
    var outside: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            key?(event.keyCode, event.modifierFlags, event.isARepeat)
        } else if event.type == .scrollWheel, event.momentumPhase.isEmpty, (event.phase == .began || event.phase.isEmpty) {
            if abs(event.scrollingDeltaY) > 0.1 { scroll?(event.scrollingDeltaY > 0) }
        } else if event.type == .leftMouseDown, press?(event.locationInWindow) == true {
            return
        } else if event.type == .leftMouseDragged, drag?() == true {
            return
        } else if event.type == .leftMouseUp, lift?() == true {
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
    // Changing links while the dial is open.
    private var links: DialLinks?
    private var row: AppRow?
    /// The row's upper left corner in the ring's coordinates.
    private var rowOrigin = CGPoint.zero
    /// The highlighted app in the row.
    private var rowHot: Int?
    /// Where the pointer was when a key chose an app in the row. It takes over again once it has moved.
    private var rowAnchor: CGPoint?
    private var grip: DialGrip?
    /// Updates without a pressed button during a drag. The release may never have reached the panel.
    private var idle = 0
    private var hubSince: Duration?
    private var message: String? { didSet { messageEnds = time + .seconds(4) } }
    private var messageEnds: Duration = .zero
    private var needsReload = false
    /// Showing or hiding a window can take the keyboard from the panel. Until then it is taken back.
    private var settling: Duration = .zero
    /// How long a dial that nobody opened with a key or from the menu stays when nobody uses it: the one at
    /// launch, and the one that opening Reprise once more shows.
    static let launchLimit = Duration.seconds(10)
    /// Set while such a dial is unused, since an open dial holds up saved links and assistants.
    private var limit: Duration?
    private var closes: Duration = .zero
    private let ghost = DialGhost()
    private var time: Duration { clock.duration(to: .now) }
    var visible: Bool { state != nil && ring.isVisible }
    /// The shortcut key is down, and releasing it chooses.
    var isHeld: Bool { held }
    /// Visible, with links that can be changed.
    var showsLinks: Bool { visible && links != nil }

    /// Set by the owner to report ongoing work. While true, R does nothing and the dial stays open.
    var isBusy: @MainActor () -> Bool = { false }

    private let pointer: () -> CGPoint
    private let pressed: () -> Bool

    init(pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation },
         pressed: @escaping () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }) {
        self.pointer = pointer
        self.pressed = pressed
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
        ring.outside = { [weak self] in self?.lostKey() }
        ring.key = { [weak self] code, modifiers, isRepeat in
            self?.key(code, modifiers: modifiers, isRepeat: isRepeat)
        }
        ring.scroll = { [weak self] in self?.stepSector(backwards: $0) }
        ring.press = { [weak self] in self?.press($0) == true }
        ring.drag = { [weak self] in self?.followDrag() == true }
        ring.lift = { [weak self] in self?.lift() == true }
    }

    func show(_ choices: [DialItem], active: UUID, held: Bool, screen: NSScreen,
              mode: DialMode = .switchProject, links: DialLinks? = nil, limit: Duration? = nil,
              onRecall: ((UUID) -> Void)? = nil, onWindow: ((UUID, DialWindow) -> Void)? = nil,
              onSelect: @escaping (UUID) -> Void) {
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
        let links = mode == .switchProject && onWindow != nil ? links : nil
        // Every workspace can get one more app while the dial is open.
        let counts = choices.map { $0.windows.count + (links == nil ? 0 : 1) }
        let room = RingGeometry.rowRoom(in: visible, windows: counts)
        let row = links.flatMap { AppRow(count: $0.apps.count, available: room.width, height: room.height) }
        guard let place = RingGeometry.placement(near: point, in: visible, diameter: RingGeometry.preferred,
                                                 windows: counts, row: row?.size) else {
            NSSound.beep()
            return
        }
        ring.setFrame(place.panel, display: false)
        frame = CGRect(x: place.ring.minX - place.panel.minX, y: place.panel.maxY - place.ring.maxY,
                       width: place.ring.width, height: place.ring.height)
        self.links = links
        self.row = place.row == nil ? nil : row
        rowOrigin = place.row.map { CGPoint(x: $0.minX - place.ring.minX, y: place.ring.maxY - $0.maxY) } ?? .zero
        animates = Self.animates
        begin(choices, active: active, held: held, mode: mode, diameter: place.ring.width,
              opening: local(lastMouse), onRecall: onRecall, onWindow: onWindow, onSelect: onSelect)
        close(after: limit)
        refresh()
        ring.makeKeyAndOrderFront(nil)
        announce(mode.opening(active: source.project.name,
                              offersReview: mode == .switchProject && !held && onRecall != nil && !isBusy()))
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.visible == true else { return }
                self?.tick()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func close(after limit: Duration?) {
        self.limit = limit
        closes = time + (limit ?? .zero)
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
                           links: DialLinks? = nil, limit: Duration? = nil, onSelect: @escaping (UUID) -> Void) {
        cancel()
        frame = CGRect(x: 0, y: 0, width: RingGeometry.preferred, height: RingGeometry.preferred)
        self.links = links
        row = links.flatMap { AppRow(count: $0.apps.count, available: 1400) }
        rowOrigin = CGPoint(x: 220 - (row?.size.width ?? 0) / 2, y: -160 - (row?.size.height ?? 0))
        begin(choices, active: active, held: held, mode: mode, diameter: RingGeometry.preferred, opening: .zero,
              onRecall: onRecall, onWindow: onWindow, onSelect: onSelect)
        close(after: limit)
    }

    /// Gives the panel a place without showing it.
    func placeForTesting(_ panel: CGRect) { ring.setFrame(panel, display: false) }
    var closesForTesting: Duration? { limit.map { _ in closes } }
    var stateForTesting: Krans? { state }
    /// The ring's upper left corner on the screen.
    var originForTesting: CGPoint { CGPoint(x: ring.frame.minX + frame.minX, y: ring.frame.maxY - frame.minY) }
    func tickForTesting() { tick() }
    var rowForTesting: (hot: Int?, message: String?, apps: [DialApp]) { (rowHot, message, links?.apps ?? []) }
    var gripForTesting: DialGrip? { grip }
    /// What the middle of the ring says.
    var hubForTesting: DialHub.Content? { krans?.hub }
    var itemsForTesting: [DialItem] { items }
    /// The middle of an app in the row, in the ring's coordinates.
    func rowPointForTesting(_ index: Int) -> CGPoint? {
        row.map { CGPoint(x: rowOrigin.x + $0.frame(of: index).midX, y: rowOrigin.y + $0.frame(of: index).midY) }
    }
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
        limit = nil
        guard let state else { return false }
        if let row, CGRect(origin: rowOrigin, size: row.size).contains(point) {
            if let index = rowHit(point) { take(.app(index), at: point) }
            return true
        }
        guard hypot(point.x - frame.width / 2, point.y - frame.height / 2) > RingGeometry.outerRadius(frame.width)
        else { return false }
        guard let open = state.open, let hit = state.fan(of: open).hit(point) else {
            cancel()
            return true
        }
        switch hit {
        case .icon(let index) where state.choosesWindows:
            // Without links there is nothing to drag, so the press itself decides.
            if links == nil { choose(open, window: index) } else { take(.window(index, of: open), at: point) }
        case .icon, .edge: choose(open)
        }
        return true
    }

    // MARK: Row and dragging

    private func rowHit(_ point: CGPoint) -> Int? {
        row?.hit(CGPoint(x: point.x - rowOrigin.x, y: point.y - rowOrigin.y))
    }

    private func take(_ source: DialGrip.Source, at point: CGPoint) {
        // From now on the shortcut key neither chooses nor closes, and there is no time limit.
        held = false
        idle = 0
        message = nil
        grip = DialGrip(source, at: point)
    }

    private var refusal: DialRefusal? {
        switch grip?.source {
        case .app(let index): links?.apps[index].refusal
        case .window(let index, let workspace): items[workspace].windows[index].refusal
        case nil: nil
        }
    }

    /// False if no press on an app is in progress.
    private func followDrag() -> Bool {
        guard var grip, let links else { return false }
        let mouse = pointer(), point = local(mouse)
        let before = highlight
        grip.move(to: point)
        guard grip.isDrag else {
            self.grip = grip
            return true
        }
        let refusal = refusal
        if refusal == nil {
            grip.drop = state?.drag(point, grip.load) ?? .nothing
            turnPage(at: point)
        }
        rowHot = nil
        self.grip = grip
        let icon: NSImage?, key: String?
        switch grip.source {
        case .app(let index): (icon, key) = (links.apps[index].icon, links.apps[index].key)
        case .window(let index, let workspace):
            let window = items[workspace].windows[index]
            (icon, key) = (window.icon, window.key)
        }
        var target: DialItem?
        if case .link(let index) = grip.drop { target = items[index] }
        let hint = DialGrip.hint(grip.drop, refusal: refusal,
                                 linked: target?.windows.contains { $0.key != nil && $0.key == key } == true,
                                 workspace: target?.project.name)
        if ring.isVisible, let ink { ghost.show(DialGhostView(icon: icon, text: hint.text, symbol: hint.symbol, ink: ink), at: mouse) }
        if before != highlight { refresh() }
        return true
    }

    /// Resting on the middle shows the other half of the workspaces.
    private func turnPage(at point: CGPoint) {
        let radius = hypot(point.x - frame.width / 2, point.y - frame.height / 2)
        guard state?.hasOverflow == true, radius < 0.2 * frame.width else { return hubSince = nil }
        guard let since = hubSince else { return hubSince = time }
        guard time - since > .milliseconds(600) else { return }
        hubSince = nil
        state?.nextPage()
        refresh()
    }

    private func endGrip() {
        grip = nil
        hubSince = nil
        ghost.hide()
        state?.endDrag()
        if needsReload { report(message ?? "") } else { refresh() }
    }

    /// Lets go. A press that never became a drag is a click.
    @discardableResult
    func lift() -> Bool {
        guard grip != nil else { return false }
        _ = followDrag()
        guard let grip, let links else { return false }
        guard grip.isDrag else {
            self.grip = nil
            switch grip.source {
            case .app(let index): openApp(index)
            case .window(let index, let workspace): choose(workspace, window: index)
            }
            return true
        }
        if let refusal {
            message = refusal.text
            announce(refusal.text)
            endGrip()
            return true
        }
        let change: DialChange?
        switch (grip.source, grip.drop) {
        case (_, .nothing): change = nil
        case (.app(let index), .link(let target)): change = .linkApp(links.apps[index], items[target].id)
        case (.window(let index, let source), .link(let target)):
            change = .linkWindow(items[source].windows[index], items[target].id)
        case (.window(let index, let source), .unlink):
            change = .unlinkWindow(items[source].windows[index], items[source].id)
        case (.app, .unlink): change = nil
        }
        endGrip()
        if let change { apply(change) }
        return true
    }

    private func apply(_ change: DialChange) {
        guard let links, state != nil else { return }
        held = false
        settling = time + .seconds(2)
        let reply = links.change(change)
        // The change may have closed the dial.
        guard state != nil else { return }
        settling = time + (reply.pending ? .seconds(8) : .seconds(2))
        report(reply.text)
    }

    /// Shows a result in the dial, together with what is linked now. The workspaces must be the same as before.
    func report(_ text: String) {
        guard state != nil, let links else { return }
        message = text.isEmpty ? nil : text
        // The icons must not change places during a drag.
        guard grip == nil else {
            needsReload = true
            return
        }
        needsReload = false
        let next = links.reload()
        guard next.items.map(\.id) == items.map(\.id) else { return cancel() }
        items = next.items
        // Apps keep their places in the row until the dial is opened again.
        let fresh = Dictionary(next.apps.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        self.links?.apps = links.apps.map { fresh[$0.key] ?? $0 }
        let counts = items.map(\.windows.count)
        state?.update(windows: counts)
        if ring.isVisible { resize(counts) }
        refresh()
        if !text.isEmpty { announce(text) }
    }

    /// Makes room for a fan that has grown. The ring and the row stay where they are.
    private func resize(_ counts: [Int]) {
        let old = ring.frame
        let place = CGRect(x: old.minX + frame.minX, y: old.maxY - frame.maxY, width: frame.width, height: frame.height)
        let above = row.map { CGRect(x: place.minX + rowOrigin.x, y: place.maxY - rowOrigin.y - $0.size.height,
                                     width: $0.size.width, height: $0.size.height) }
        let next = RingGeometry.panel(around: place, windows: counts, row: above).union(old)
        guard next != old else { return }
        frame = CGRect(x: place.minX - next.minX, y: next.maxY - place.maxY, width: place.width, height: place.height)
        ring.setFrame(next, display: false)
    }

    private func openApp(_ index: Int) {
        guard let links else { return }
        let app = links.apps[index]
        cancel()
        links.open(app)
    }

    /// The panel lost the keyboard. Unless Reprise caused it by showing or hiding a window, the user has turned to
    /// something else.
    private func lostKey() {
        guard state != nil, time < settling, !pressed() else { return cancel() }
        DispatchQueue.main.async { [weak self] in
            guard let self, visible else { return }
            ring.makeKeyAndOrderFront(nil)
        }
    }

    private var ink: DialPalette? { items.isEmpty ? nil : krans?.palette }

    private func choose(_ index: Int, window: Int? = nil) {
        let choice = state?.click(index, window: window, blocked: blocked)
        guard state?.finished == true else { return }
        finish(choice)
    }

    private var krans: KransView? {
        guard let state else { return nil }
        return KransView(items: items, active: active, state: state, mode: mode,
                         allowsRecall: recallTarget(at: state.candidate) != nil && rowHot == nil && message == nil,
                         isLinking: grip?.isDrag == true, canLinkApps: links != nil && row != nil,
                         select: { [weak self] in self?.choose($0) }, changePage: { [weak self] in
            self?.state?.nextPage()
            self?.refresh()
        }, cancel: { [weak self] in self?.cancel() })
    }

    /// The workspace that the row's marks refer to, and that the keyboard links to.
    private var target: Int? { state?.candidate ?? state?.open ?? items.firstIndex { $0.id == active } }

    private func refresh() {
        guard let krans else { return }
        var view = DialView(ring: krans, frame: frame, animates: animates) { [weak self] index, window in
            self?.choose(index, window: window)
        }
        if let links {
            view.change = { [weak self] in self?.apply($0) }
            var lifted: Int?
            if let grip, grip.isDrag {
                switch grip.source {
                case .app(let index): lifted = index
                case .window(let index, let workspace): view.lifted = (workspace, index)
                }
            }
            if let row, let target {
                view.row = DialRow(view: DialRowView(
                    apps: links.apps, row: row, hot: rowHot, lifted: lifted, target: items[target], message: message,
                    ink: krans.palette, workspaces: items, open: { [weak self] in self?.openApp($0) },
                    change: { [weak self] in self?.apply($0) }
                ), origin: CGPoint(x: frame.minX + rowOrigin.x, y: frame.minY + rowOrigin.y))
            }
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
        if grip != nil {
            // The release can end up elsewhere, for example in a dialog that macOS shows.
            idle = pressed() ? 0 : idle + 1
            if idle > 10 { endGrip() } else { _ = followDrag() }
            updateShadow()
            return
        }
        let before = highlight, p = pointer()
        if p != lastMouse {
            lastMouse = p
            // Moving over the dial gives more time. Only a key, a press or scrolling keeps it open.
            if let limit, ring.frame.contains(p) { closes = time + limit }
            let point = local(p)
            state?.point(point, at: time)
            pointRow(point)
        }
        _ = state?.settle(at: time)
        if before != highlight {
            refresh()
        } else if message != nil, time > messageEnds {
            message = nil
            refresh()
        } else { updateShadow() }
        if held && time > .seconds(20) || limit != nil && time > closes { cancel() }
    }

    private func updateShadow() {
        guard shadowUpdates > 0 else { return }
        shadowUpdates -= 1
        ring.invalidateShadow()
    }

    private func pointRow(_ point: CGPoint) {
        if let anchor = rowAnchor {
            guard hypot(point.x - anchor.x, point.y - anchor.y) > 5 else { return }
            rowAnchor = nil
        }
        rowHot = rowHit(point)
    }

    private var highlight: [Int?] { [state?.candidate, state?.window, state?.open, rowHot, state?.page] }

    func release() {
        guard held, state != nil else { return }
        tick()
        if let rowHot { return openApp(rowHot) }
        finish(state?.confirm(blocked: blocked))
    }

    private func stepSector(backwards: Bool) {
        limit = nil
        guard grip == nil else { return }
        rowHot = nil
        message = nil
        state?.step(backwards: backwards, blocked: blocked)
        refresh()
        announceHighlight()
    }

    private func announceHighlight() {
        if let rowHot, let links, let target {
            announce(links.apps[rowHot].announcement(rowHot, of: links.apps.count, in: items[target]))
            return
        }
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
        limit = nil
        guard grip == nil else {
            // Escape ends the drag first and leaves the dial open.
            if code == 53 { endGrip() }
            return
        }
        if rowKey(code, modifiers: modifiers, isRepeat: isRepeat) { return }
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
            if code == 126 {
                let wasOut = state?.window != nil
                state?.enterFan()
                // Beyond the fan, or past a workspace without apps, comes the row.
                if row != nil, wasOut || state?.window == nil {
                    state?.leaveFan()
                    chooseInRow(row.map { ($0.rows - 1) * $0.columns } ?? 0)
                }
            } else { state?.leaveFan() }
            guard before != highlight else { return }
            message = nil
            refresh()
            announceHighlight()
        case DialReviewKey.keyCode:
            guard DialReviewKey.isTrigger(code: code, modifiers: modifiers, isRepeat: isRepeat) else { return }
            recall()
        default: break
        }
    }

    private func chooseInRow(_ index: Int) {
        rowHot = index
        rowAnchor = local(pointer())
    }

    /// Keys for the row, and for changing links without the pointer. False if the key means something else.
    private func rowKey(_ code: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool) -> Bool {
        guard let links, let target else { return false }
        let plain = modifiers.intersection([.command, .control, .option, .shift]).isEmpty
        // kVK_Delete and kVK_ForwardDelete
        if code == 51 || code == 117 {
            guard plain, !isRepeat else { return true }
            if let rowHot { tryChange(.unlinkApp(links.apps[rowHot], items[target].id), refusal: links.apps[rowHot].refusal) }
            else if let state, let candidate = state.candidate, let window = state.window {
                let value = items[candidate].windows[window]
                tryChange(.unlinkWindow(value, items[candidate].id), refusal: value.refusal)
            }
            return true
        }
        guard let hot = rowHot, let row else { return false }
        let next: Int?
        switch code {
        case 36, 76, 49:
            openApp(hot)
            return true
        // kVK_ANSI_L
        case 37:
            if plain, !isRepeat { tryChange(.linkApp(links.apps[hot], items[target].id), refusal: links.apps[hot].refusal) }
            return true
        case 123: next = (hot + links.apps.count - 1) % links.apps.count
        case 124: next = (hot + 1) % links.apps.count
        case 126: next = hot >= row.columns ? hot - row.columns : hot
        case 125: next = hot / row.columns < row.rows - 1 ? min(hot + row.columns, links.apps.count - 1) : nil
        default: return false
        }
        message = nil
        if let next { chooseInRow(next) } else { rowHot = nil }
        refresh()
        announceHighlight()
        return true
    }

    private func tryChange(_ change: DialChange, refusal: DialRefusal?) {
        guard let refusal else { return apply(change) }
        message = refusal.text
        announce(refusal.text)
        refresh()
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
        links = nil
        row = nil
        rowHot = nil
        rowAnchor = nil
        grip = nil
        hubSince = nil
        message = nil
        needsReload = false
        settling = .zero
        limit = nil
        ghost.hide()
        ring.orderOut(nil)
        ring.contentView = nil
        items = []
        guard let choice else { return }
        if let window { windowAction?(choice.id, window) } else { action?(choice.id) }
    }
}

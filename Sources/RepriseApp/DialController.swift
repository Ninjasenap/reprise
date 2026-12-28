import AppKit
import RepriseCore
import SwiftUI

private final class DialPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var key: ((UInt16) -> Void)?
    var outside: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            key?(event.keyCode)
        } else if event.type == .scrollWheel, event.momentumPhase.isEmpty, (event.phase == .began || event.phase.isEmpty) {
            if abs(event.scrollingDeltaY) > 0.1 { key?(event.scrollingDeltaY > 0 ? 126 : 125) }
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
    private let detail = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
    private var clock = ContinuousClock.now
    private var lastMouse = CGPoint.zero
    private var timer: Task<Void, Never>?
    private var previewIndex: Int?
    private var previewFrame: CGRect?
    private var items: [DialItem] = []
    private var active = UUID()
    private var state: Krans?
    private var held = false
    private var mode: DialMode = .switchProject
    private var blocked: Int?
    private var onSelect: ((UUID) -> Void)?
    private var time: Duration { clock.duration(to: .now) }
    var visible: Bool { state != nil && ring.isVisible }

    private let pointer: () -> CGPoint

    init(pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }) {
        self.pointer = pointer
        for panel in [detail, ring] {
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.level = .popUpMenu
            panel.hasShadow = true
            panel.animationBehavior = .none
            panel.isExcludedFromWindowsMenu = true
            panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        }
        detail.ignoresMouseEvents = true
        ring.title = "Reprise · Krans"
        ring.outside = { [weak self] in self?.cancel() }
        ring.key = { [weak self] code in self?.key(code) }
    }

    func show(_ choices: [DialItem], active: UUID, held: Bool, screen: NSScreen,
              mode: DialMode = .switchProject, onSelect: @escaping (UUID) -> Void) {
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
        let bounds = RingGeometry.placement(near: point, in: visible, diameter: 392, previewWidth: 248)
        guard bounds.ring.width >= 300 else { NSSound.beep(); return }
        previewFrame = bounds.preview
        ring.setFrame(bounds.ring, display: false)
        clock = .now
        self.active = active
        self.mode = mode
        blocked = mode.blockedIndex(in: ids, active: active)
        self.items = choices
        self.onSelect = onSelect
        self.held = held
        ring.title = "Reprise · Krans · " + mode.actionName
        state = Krans(ids: ids, active: active, diameter: bounds.ring.width,
                      opening: local(lastMouse), delay: .milliseconds(source.project.options.previewDelay))
        refresh()
        ring.makeKeyAndOrderFront(nil)
        announce("\(mode.actionName). Aktivt projekt, \(source.project.name).")
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.visible == true else { return }
                self?.tick()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func local(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - ring.frame.minX, y: ring.frame.maxY - point.y)
    }

    private func refresh() {
        guard let state else { return }
        let view = KransView(items: items, active: active, state: state, mode: mode, select: { [weak self] i in
            guard let self else { return }
            let target = self.state?.click(i, blocked: self.blocked)
            guard self.state?.finished == true else { return }
            self.finish(target)
        }, changePage: { [weak self] in
            self?.state?.nextPage()
            self?.refresh()
        }, cancel: { [weak self] in self?.cancel() })
        if let host = ring.contentView as? NSHostingView<KransView> {
            host.rootView = view
        } else {
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            ring.contentView = host
        }
        updatePreview()
    }

    private func tick() {
        let p = pointer()
        if p != lastMouse {
            let previous = state?.candidate
            lastMouse = p
            state?.point(local(p), at: time)
            if previous != state?.candidate { refresh() }
        }
        updatePreview()
        if held && time > .seconds(20) { cancel() }
    }

    private func updatePreview() {
        let next = state?.preview(at: time, blocked: blocked)
        guard previewIndex != next else { return }
        previewIndex = next
        guard let next, let previewFrame else { detail.orderOut(nil); return }
        detail.contentView = NSHostingView(rootView: KompassView(item: items[next], mode: mode))
        detail.setFrame(previewFrame, display: true)
        detail.orderFrontRegardless()
    }

    func release() {
        guard held, state != nil else { return }
        tick()
        let id = state?.confirm(blocked: blocked)
        finish(id)
    }

    func key(_ code: UInt16) {
        guard state != nil else { return }
        switch code {
        case 53: cancel()
        case 36, 76, 49:
            let id = state?.confirm(blocked: blocked)
            finish(id)
        case 123...126:
            state?.step(backwards: code == 123 || code == 126, at: time, blocked: blocked)
            refresh()
            if let i = state?.candidate {
                let item = items[i]
                announce(mode.announcement(name: item.project.name, isActive: item.id == active,
                                           countLabel: item.countLabel))
            }
        default: break
        }
    }

    private func announce(_ text: String) {
        NSAccessibility.post(element: ring, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    func cancel() {
        state?.cancel()
        finish(nil)
    }

    private func finish(_ id: UUID?) {
        guard state != nil else { return }
        let action = onSelect
        let destination = id.flatMap { mode.allows($0, active: active) ? $0 : nil }
        state = nil
        held = false
        mode = .switchProject
        blocked = nil
        timer?.cancel()
        timer = nil
        onSelect = nil
        previewIndex = nil
        ring.orderOut(nil)
        detail.orderOut(nil)
        ring.contentView = nil
        detail.contentView = nil
        items = []
        if let destination { action?(destination) }
    }
}

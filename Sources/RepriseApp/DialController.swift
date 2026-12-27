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
              onSelect: @escaping (UUID) -> Void) {
        if visible {
            if !held { cancel() }
            return
        }
        guard !choices.isEmpty, choices.count <= 12, choices.contains(where: { $0.id == active }) else { return }
        let visible = screen.visibleFrame
        lastMouse = pointer()
        let point = held ? lastMouse : CGPoint(x: visible.midX, y: visible.midY)
        let bounds = RingGeometry.placement(near: point, in: visible, diameter: 392, previewWidth: 248)
        guard bounds.ring.width >= 300 else { NSSound.beep(); return }
        previewFrame = bounds.preview
        ring.setFrame(bounds.ring, display: false)
        clock = .now
        self.active = active
        self.items = choices
        self.onSelect = onSelect
        self.held = held
        state = Krans(ids: choices.map(\.id), active: active, diameter: bounds.ring.width, opening: local(lastMouse))
        refresh()
        ring.makeKeyAndOrderFront(nil)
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
        let view = KransView(items: items, active: active, state: state, select: { [weak self] i in
            guard let self else { return }
            let target = self.state?.click(i)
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
        let next = state?.preview(at: time)
        guard previewIndex != next else { return }
        previewIndex = next
        guard let next, let previewFrame else { detail.orderOut(nil); return }
        detail.contentView = NSHostingView(rootView: KompassView(item: items[next]))
        detail.setFrame(previewFrame, display: true)
        detail.orderFrontRegardless()
    }

    func release() {
        guard held, state != nil else { return }
        tick()
        let id = state?.confirm()
        finish(id)
    }

    func key(_ code: UInt16) {
        guard state != nil else { return }
        switch code {
        case 53: cancel()
        case 36, 76, 49:
            let id = state?.confirm()
            finish(id)
        case 123...126:
            state?.step(backwards: code == 123 || code == 126, at: time)
            refresh()
            if let i = state?.candidate {
                NSAccessibility.post(element: ring, notification: .announcementRequested, userInfo: [
                    .announcement: items[i].project.name + ", " + items[i].countLabel,
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ])
            }
        default: break
        }
    }

    func cancel() {
        state?.cancel()
        finish(nil)
    }

    private func finish(_ id: UUID?) {
        guard state != nil else { return }
        let action = onSelect
        state = nil
        held = false
        timer?.cancel()
        timer = nil
        onSelect = nil
        previewIndex = nil
        ring.orderOut(nil)
        detail.orderOut(nil)
        ring.contentView = nil
        detail.contentView = nil
        items = []
        if let id { action?(id) }
    }
}

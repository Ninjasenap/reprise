import AppKit
import RepriseCore
import RepriseMac

/// Previews numbered zones for one captured window and reports the confirmed index.
@MainActor
final class ZonePickerController {
    private static let bannerSize = ZonePickerBanner.panelSize
    private static let padding: CGFloat = 12

    private let overlay = ZoneOverlay()
    private var session: Session?

    var active: Bool { session != nil }

    func cancel() { close() }

    func show(template: ZoneTemplate, area: CGRect, display: String, labels: [String],
              valid: @escaping @MainActor () -> Bool,
              commit: @escaping @MainActor (Int) -> Void) -> Bool {
        guard let current = begin(template: template, area: area, display: display, labels: labels,
                                  valid: valid, commit: commit) else { return false }
        let size = Self.bannerSize
        let origin = CGPoint(x: (area.midX - size.width / 2).rounded(),
                             y: (area.maxY - Self.padding - size.height).rounded(.down))
        let banner = ZonePickerBanner(display: display, count: current.zones.count)
        banner.update(number: nil, label: nil)
        let panel = PickerPanel(frame: CGRect(origin: origin, size: size), content: banner)
        panel.onKey = { [weak self, weak current] event in
            guard let current, self?.session === current else { return }
            self?.key(event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat)
        }
        panel.onResign = { [weak self, weak current] in
            guard let current, self?.session === current else { return }
            self?.cancel()
        }
        current.banner = banner
        current.panel = panel

        overlay.show(zones: current.zones, selected: nil)
        panel.makeKeyAndOrderFront(nil)
        // Without key status the picker could neither be steered nor dismissed.
        guard session === current, check() else { return false }

        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { _ = self.check() }
        }
        current.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        announce("\(template.name) på \(display). Välj zon 1 till \(current.zones.count) och bekräfta med Retur.",
                 from: panel)
        return true
    }

    #if DEBUG
    /// Starts real picker state without panels, timer or accessibility notifications.
    func prepareForTesting(template: ZoneTemplate, area: CGRect, display: String, labels: [String],
                           valid: @escaping @MainActor () -> Bool,
                           commit: @escaping @MainActor (Int) -> Void) -> Bool {
        begin(template: template, area: area, display: display, labels: labels,
              valid: valid, commit: commit) != nil
    }
    #endif

    /// Shared by the panel and tests.
    func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool) {
        guard check(), let current = session else { return }
        switch current.keys.key(code, modifiers: modifiers, isRepeat: isRepeat) {
        case .ignored:
            break
        case .clear:
            select(nil, in: current)
        case .cancel:
            close()
        case .preview(let index):
            guard current.zones.indices.contains(index) else { return }
            select(index, in: current)
        case .confirm(let index):
            guard current.zones.indices.contains(index) else { return }
            let commit = current.commit
            close()
            commit(index)
        }
    }

    private func begin(template: ZoneTemplate, area: CGRect, display: String, labels: [String],
                       valid: @escaping @MainActor () -> Bool,
                       commit: @escaping @MainActor (Int) -> Void) -> Session? {
        close()
        guard Self.isUsable(area), area.width <= 65536, area.height <= 65536,
              area.size.width >= Self.bannerSize.width + 2 * Self.padding,
              area.size.height >= Self.bannerSize.height + 2 * Self.padding else { return nil }
        let zones = template.frames(in: area)
        // One point of slack absorbs floating point error at the outer edges.
        let bounds = area.insetBy(dx: -1, dy: -1)
        guard !zones.isEmpty, zones.count == template.widths.count * template.rows,
              zones.count == labels.count,
              zones.allSatisfy({ Self.isUsable($0) && bounds.contains($0) }),
              let keys = ZonePickerKeys(columns: template.widths.count, rows: template.rows),
              valid(), session == nil else { return nil }
        let current = Session(zones: zones, labels: labels, display: display, keys: keys,
                              valid: valid, commit: commit)
        session = current
        return current
    }

    /// Closes a stale session. The guard closure may itself cancel or replace the session.
    private func check() -> Bool {
        guard let current = session else { return false }
        let isValid = current.valid() && (current.panel?.isKeyWindow ?? true)
        guard session === current else { return false }
        if !isValid { close() }
        return isValid
    }

    private func select(_ index: Int?, in current: Session) {
        guard let panel = current.panel else { return }
        overlay.show(zones: current.zones, selected: index.map { current.zones[$0] })
        current.banner?.update(number: index.map { $0 + 1 }, label: index.map { current.labels[$0] })
        if let index {
            announce("Zon \(index + 1), \(current.labels[index]) på \(current.display). Tryck Retur för att flytta fönstret.",
                     from: panel)
        } else {
            announce("Ingen zon vald. Välj mellan 1 och \(current.zones.count).", from: panel)
        }
    }

    /// Clears state first so that key loss caused by ordering out cannot reenter.
    private func close() {
        guard let ended = session else { return }
        session = nil
        ended.timer?.invalidate()
        guard let panel = ended.panel else { return }
        panel.onKey = nil
        panel.onResign = nil
        panel.orderOut(nil)
        overlay.hide()
    }

    private func announce(_ message: String, from panel: NSPanel) {
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    private static func isUsable(_ rect: CGRect) -> Bool {
        !rect.isInfinite && rect.size.width >= 1 && rect.size.height >= 1
            && [rect.minX, rect.minY, rect.maxX, rect.maxY].allSatisfy(\.isFinite)
    }
}

@MainActor
private final class Session {
    let zones: [CGRect]
    let labels: [String]
    let display: String
    var keys: ZonePickerKeys
    let valid: @MainActor () -> Bool
    let commit: @MainActor (Int) -> Void
    var panel: PickerPanel?
    var banner: ZonePickerBanner?
    var timer: Timer?

    init(zones: [CGRect], labels: [String], display: String, keys: ZonePickerKeys,
         valid: @escaping @MainActor () -> Bool, commit: @escaping @MainActor (Int) -> Void) {
        self.zones = zones
        self.labels = labels
        self.display = display
        self.keys = keys
        self.valid = valid
        self.commit = commit
    }
}

/// Takes key status without activating the app or changing its main window.
private final class PickerPanel: NSPanel {
    var onKey: (@MainActor (NSEvent) -> Void)?
    var onResign: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect, content: NSView) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        title = "Välj zon"
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        contentView = content
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, isKeyWindow { onKey?(event) } else { super.sendEvent(event) }
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

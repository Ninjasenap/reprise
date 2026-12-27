import AppKit

/// Passive drag previews. Frames use AppKit's global screen coordinates.
@MainActor
public final class ZoneOverlay {
    private var panels: [ZonePanel] = []

    public init() {}

    public func show(zones: [CGRect], selected: CGRect?) {
        let target = selected.flatMap { zones.firstIndex(of: $0) }
        for (index, frame) in zones.enumerated() {
            if index == panels.count { panels.append(ZonePanel(number: index + 1)) }
            panels[index].present(frame, selected: target == index)
        }
        for panel in panels.dropFirst(zones.count) where panel.isVisible {
            panel.orderOut(nil)
        }
    }

    public func hide() {
        for panel in panels where panel.isVisible { panel.orderOut(nil) }
    }
}

private final class ZonePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let preview: ZonePreview

    init(number: Int) {
        preview = ZonePreview(frame: .zero)
        preview.number = number
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        contentView = preview
    }

    func present(_ rect: CGRect, selected: Bool) {
        guard !rect.isEmpty, !rect.isInfinite,
              rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else {
            if isVisible { orderOut(nil) }
            return
        }
        if preview.selected != selected {
            preview.selected = selected
            preview.needsDisplay = true
        }
        if frame != rect { setFrame(rect, display: true, animate: false) }
        if !isVisible { orderFrontRegardless() }
    }
}

private final class ZonePreview: NSView {
    var number = 0
    var selected = false

    private let charcoal = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1)
    private let peach = NSColor(srgbRed: 1, green: 0.83, blue: 0.62, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        dirtyRect.fill(using: .clear)
        let area = bounds.insetBy(dx: 6, dy: 6)
        guard !area.isEmpty else { return }
        let edge = NSBezierPath(roundedRect: area, xRadius: 16, yRadius: 16)
        let accent = selected ? peach : NSColor.white
        (selected ? peach : charcoal).withAlphaComponent(selected ? 0.22 : 0.15).setFill()
        edge.fill()
        charcoal.setStroke()
        edge.lineWidth = selected ? 7 : 3
        edge.stroke()
        accent.withAlphaComponent(selected ? 1 : 0.75).setStroke()
        edge.lineWidth = selected ? 4 : 1
        edge.stroke()

        let title = selected ? "✓  \(number)" : "\(number)"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 24, weight: .semibold),
            .foregroundColor: selected ? charcoal : accent
        ]
        let size = title.size(withAttributes: attributes)
        let badge = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                           width: size.width, height: size.height)
        let pill = NSBezierPath(roundedRect: badge.insetBy(dx: -18, dy: -10), xRadius: 24, yRadius: 24)
        (selected ? peach : charcoal).setFill()
        pill.fill()
        (selected ? charcoal : accent).setStroke()
        pill.stroke()
        title.draw(in: badge, withAttributes: attributes)
    }
}

import AppKit

/// Passive HUD content. The owner places it in the upper middle of the screen and handles all keys.
/// Return is available only when `number` is within 1...count. The Retur keycap is then solid and
/// filled with a bold action label. Otherwise it is hollow and dashed, and the heading is "Välj zon".
internal final class ZonePickerBanner: NSView {
    static let panelSize = NSSize(width: 404, height: 86)
    private static let ink = NSColor(srgbRed: 0.06, green: 0.06, blue: 0.07, alpha: 1)
    private static let orange = NSColor(srgbRed: 1.0, green: 0.62, blue: 0.26, alpha: 1)
    private static let textMinX: CGFloat = 74
    private static let textMaxX: CGFloat = 386

    private let display: String
    private let count: Int
    private var number: Int?
    private var label: String?

    init(display: String, count: Int) {
        self.display = display
        self.count = max(0, count)
        super.init(frame: NSRect(origin: .zero, size: Self.panelSize))
        wantsLayer = true
        layer?.backgroundColor = Self.ink.withAlphaComponent(0.97).cgColor
        layer?.cornerRadius = 18
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.24).cgColor
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        refreshAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { Self.panelSize }

    /// `number` is 1-based. Nil or an out of range value means that nothing is selected.
    func update(number: Int?, label: String?) {
        self.number = number.flatMap { $0 >= 1 && $0 <= count ? $0 : nil }
        self.label = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        refreshAccessibility()
        needsDisplay = true
    }

    private var heading: String {
        guard let number else { return "Välj zon" }
        guard let label, !label.isEmpty else { return "Zon \(number)" }
        return "Zon \(number) · \(label)"
    }

    private var rangeText: String { count > 1 ? "1 till \(count)" : "\(count)" }

    private func refreshAccessibility() {
        let parts = ["Zonväljare", display, heading].filter { !$0.isEmpty }
        setAccessibilityLabel(parts.joined(separator: ", "))
        let placement = number == nil
            ? "Retur blir tillgänglig när en zon är vald."
            : "Retur är tillgänglig och placerar fönstret i vald zon."
        setAccessibilityHelp(
            "Tryck \(rangeText) eller använd piltangenterna för att välja zon. \(placement) Esc avbryter.")
    }

    override func draw(_ dirtyRect: NSRect) {
        drawIcon(in: NSRect(x: 18, y: 22, width: 42, height: 42))
        drawTitleRow(midY: 28)
        drawHints(midY: 58)
    }

    private func drawIcon(in tile: NSRect) {
        Self.orange.setFill()
        NSBezierPath(roundedRect: tile, xRadius: 11, yRadius: 11).fill()
        let style = NSImage.SymbolConfiguration(pointSize: 21, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [Self.ink]))
        guard let icon = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(style) else { return }
        let rect = NSRect(x: tile.midX - icon.size.width / 2, y: tile.midY - icon.size.height / 2,
                          width: icon.size.width, height: icon.size.height)
        icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// The heading has priority. The display name truncates and keeps at most 56 points reserved.
    private func drawTitleRow(midY: CGFloat) {
        let title = text(heading, size: 15, weight: .semibold, color: .white)
        let name = text(display, size: 12, weight: .medium, color: NSColor(white: 1, alpha: 0.74))
        let available = Self.textMaxX - Self.textMinX - 12
        let nameWidth = width(name)
        let titleWidth = min(width(title), available - min(nameWidth, 56))
        let shownWidth = min(nameWidth, available - titleWidth)
        draw(title, x: Self.textMinX, midY: midY, width: titleWidth)
        draw(name, x: Self.textMaxX - shownWidth, midY: midY, width: shownWidth)
    }

    private func drawHints(midY: CGFloat) {
        let hints: [(key: String, action: String?)] = [
            (rangeText, nil), ("Pilar", nil), ("Retur", "Placera"), ("Esc", "Avbryt")
        ]
        // Measured in the heaviest weight so the row never shifts when Return becomes available.
        let measured = hints.map { hint in
            (key: width(text(hint.key, size: 11, weight: .semibold, color: .white)) + 12,
             action: hint.action.map { width(text($0, size: 11, weight: .semibold, color: .white)) + 6 } ?? 0)
        }
        let total = measured.reduce(0) { $0 + $1.key + $1.action }
        let gap = max(4, min(14, (Self.textMaxX - Self.textMinX - total) / CGFloat(hints.count - 1)))
        var x = Self.textMinX
        for (hint, size) in zip(hints, measured) {
            let isReturn = hint.key == "Retur"
            let ready = isReturn && number != nil
            let waiting = isReturn && number == nil
            let cap = NSRect(x: x, y: midY - 10, width: size.key, height: 20).insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: cap, xRadius: 5, yRadius: 5)
            if !waiting {
                (ready ? Self.orange : NSColor(white: 1, alpha: 0.13)).setFill()
                path.fill()
            }
            if waiting { path.setLineDash([3, 2], count: 2, phase: 0) }
            (ready ? Self.orange : NSColor(white: 1, alpha: waiting ? 0.55 : 0.36)).setStroke()
            path.stroke()
            let color = ready ? Self.ink : NSColor(white: 1, alpha: waiting ? 0.7 : 0.94)
            let key = text(hint.key, size: 11, weight: ready ? .semibold : .medium, color: color)
            draw(key, x: x + (size.key - width(key)) / 2, midY: midY, width: width(key))
            if let action = hint.action {
                let caption = text(action, size: 11, weight: ready ? .semibold : .regular,
                                   color: ready ? .white : NSColor(white: 1, alpha: waiting ? 0.7 : 0.82))
                draw(caption, x: x + size.key + 6, midY: midY, width: width(caption))
            }
            x += size.key + size.action + gap
        }
    }

    private func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style
        ])
    }

    private func width(_ string: NSAttributedString) -> CGFloat { ceil(string.size().width) }

    private func draw(_ string: NSAttributedString, x: CGFloat, midY: CGFloat, width: CGFloat) {
        let height = ceil(string.size().height)
        string.draw(in: NSRect(x: x, y: midY - height / 2, width: width, height: height))
    }
}

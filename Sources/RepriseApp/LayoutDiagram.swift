import AppKit
import RepriseCore

/// A static preview of a zone template on a screen with the given usable size.
/// Column widths are to scale. The height is illustrative.
@MainActor
final class LayoutDiagram: NSView {
    private let diagramSize: NSSize
    private static let locale = Locale(identifier: "sv_SE")
    // Applying alpha to labelColor at construction can resolve the wrong appearance.
    private static let outline = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor(srgbRed: dark ? 0.79 : 0.27, green: dark ? 0.80 : 0.30,
                       blue: dark ? 0.84 : 0.36, alpha: 1)
    }
    private static let tint = NSColor(name: nil) { _ in
        NSColor.controlBackgroundColor.blended(withFraction: 0.1, of: .controlAccentColor) ?? .controlBackgroundColor
    }

    override var intrinsicContentSize: NSSize { diagramSize }

    init(template: ZoneTemplate, width: CGFloat, height: CGFloat, compact: Bool = false) {
        diagramSize = NSSize(width: 440, height: compact ? 92 : 145)
        super.init(frame: NSRect(origin: .zero, size: diagramSize))
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            setContentHuggingPriority(.required, for: axis)
            setContentCompressionResistancePriority(.required, for: axis)
        }

        // The whole diagram is one accessible image, so its parts are not announced separately.
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityChildren([])

        let zones = template.frames(in: CGRect(x: 0, y: 0, width: width, height: height))
        guard !zones.isEmpty else {
            let message = "Layouten kan inte förhandsvisas med skärmens mått"
            addLabel(message, font: .systemFont(ofSize: 13), in: bounds)
            setAccessibilityLabel("Zondiagram. \(message).")
            return
        }

        let canvas = compact ? NSRect(x: 4, y: 22, width: 432, height: 66)
                             : NSRect(x: 4, y: 45, width: 432, height: 96)
        let cells = template.frames(in: canvas)
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: compact ? 16 : 18, weight: .semibold)
        for (index, cell) in cells.enumerated() {
            addCell(in: cell.insetBy(dx: 3, dy: 3))
            addLabel("\(index + 1)", font: numberFont, in: cell)
        }

        // Built-in thirds are equal, although their stored percentages are rounded.
        let percentages = template.presetLayout == .thirds
            ? template.widths.map { _ in "33,3\u{a0}%" }
            : template.widths.map { "\($0)\u{a0}%" }
        for (cell, percentage) in zip(cells, percentages) {
            addLabel(percentage, font: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold),
                     in: NSRect(x: cell.minX, y: compact ? 2 : 24, width: cell.width, height: 18))
        }

        let rows = template.rows == 1 ? "1 rad" : "\(template.rows) rader"
        let summary = "Användbar bredd \(Self.points(width)) · \(rows)"
        if !compact {
            addLabel(summary, font: .systemFont(ofSize: 12),
                     in: NSRect(x: canvas.minX, y: 2, width: canvas.width, height: 18))
        }

        let columns = zip(zones, percentages)
            .enumerated()
            .map { index, pair in "Kolumn \(index + 1) är \(Self.points(pair.0.width)) bred (\(pair.1))" }
            .joined(separator: ". ")
        setAccessibilityLabel("Zondiagram. \(summary). \(columns).")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    private func addCell(in frame: NSRect) {
        let box = NSBox(frame: frame)
        box.setAccessibilityElement(false)
        box.boxType = .custom
        box.titlePosition = .noTitle
        box.cornerRadius = 8
        box.borderWidth = 1.25
        box.borderColor = Self.outline
        box.fillColor = Self.tint
        addSubview(box)
    }

    private func addLabel(_ text: String, font: NSFont, in area: NSRect) {
        let label = NSTextField(labelWithString: text)
        label.setAccessibilityElement(false)
        label.font = font
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        let height = min(ceil(label.intrinsicContentSize.height), area.height)
        label.frame = NSRect(x: area.minX, y: area.midY - height / 2, width: area.width, height: height)
        addSubview(label)
    }

    /// Formats without integer conversion, which would trap on very large values.
    private static func points(_ value: CGFloat) -> String {
        let number = Double(value).formatted(
            .number.grouping(.never).precision(.fractionLength(0...3)).locale(locale)
        )
        return "\(number) punkter"
    }
}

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
        // A 10 % cell in a 200 pt canvas leaves 14 pt inside its border, enough for an 11 pt number.
        let independent = template.hasIndependentSplits
        let canvasHeight: CGFloat = independent ? 200 : (compact ? 66 : 96)
        diagramSize = NSSize(width: 440, height: canvasHeight + (compact ? 26 : 49))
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

        let canvas = NSRect(x: 4, y: compact ? 22 : 45, width: 432, height: canvasHeight)
        let cells = template.frames(in: canvas)
        let tight = independent && cells.contains { $0.height < 30 }
        let numberSize: CGFloat = tight ? 11 : (compact ? 16 : 18)
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: numberSize, weight: .semibold)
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

        let rows = independent ? "\(template.zoneCount) zoner"
            : (template.rows == 1 ? "1 rad" : "\(template.rows) rader")
        let summary = "Användbar bredd \(Self.points(width)) · \(rows)"
        if !compact {
            let caption = independent
                ? "Bredd \(Self.points(width)) · Höjder \(template.heightText.replacingOccurrences(of: ";", with: " · "))\u{a0}%"
                : summary
            addLabel(caption, font: .systemFont(ofSize: independent ? 11 : 12),
                     in: NSRect(x: canvas.minX, y: 2, width: canvas.width, height: 18))
        }

        let columns = zip(zones, percentages)
            .enumerated()
            .map { index, pair -> String in
                let column = "Kolumn \(index + 1) är \(Self.points(pair.0.width)) bred (\(pair.1))"
                guard independent else { return column }
                return "\(column). \(Self.heightDescription(column: index, template: template, zones: zones))"
            }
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
        box.cornerRadius = min(8, frame.height / 3)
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

    /// Describes one column from top to bottom, using the same zone numbers as the diagram.
    private static func heightDescription(column: Int, template: ZoneTemplate, zones: [CGRect]) -> String {
        let columnIndices = template.columnIndices
        let indices = columnIndices.indices.filter { columnIndices[$0] == column }
        let parts = zip(indices, template.heights[column]).map { zone, percentage in
            "zon \(zone + 1) är \(points(zones[zone].height)) hög (\(percentage)\u{a0}%)"
        }
        return "Uppifrån och ned gäller att " + parts.joined(separator: ", ")
    }

    /// Formats without integer conversion, which would trap on very large values.
    private static func points(_ value: CGFloat) -> String {
        let number = Double(value).formatted(
            .number.grouping(.never).precision(.fractionLength(0...3)).locale(locale)
        )
        return "\(number) punkter"
    }
}

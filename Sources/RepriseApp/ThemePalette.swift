import AppKit
import SwiftUI

extension ThemeColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    init?(_ color: Color) {
        guard let value = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(red: value.redComponent, green: value.greenComponent, blue: value.blueComponent)
    }
}

/// Colors resolved for drawing. Every text color is checked against its actual fill,
/// including both ends of a gradient.
struct DialPalette: Equatable {
    let isDark: Bool
    let base: ThemeColor
    let panel: ThemeColor
    let paper: ThemeColor
    let quiet: ThemeColor
    let stroke: ThemeColor
    /// The candidate color when it is readable as text, otherwise the text color.
    let accent: ThemeColor
    let sectorFill: [ThemeColor]
    let activeFill: [ThemeColor]
    let candidateFill: [ThemeColor]
    let onActive: ThemeColor
    let onCandidate: ThemeColor
    /// The check on the active workspace's mark, whose disc has the color of the text there.
    let activeCheck: ThemeColor
    let zones: [ThemeColor]
    let zoneInks: [ThemeColor]
    private let flat: Bool

    init(theme: DialTheme, highContrast: Bool) {
        let colors = theme.colors
        let dark = colors[.background].luminance < colors[.text].luminance
        let strongest = dark ? ThemeColor.white : .black
        let opposite = dark ? ThemeColor.black : .white
        let minimum = highContrast ? 7.0 : 4.5

        func adjusted(_ color: ThemeColor) -> ThemeColor {
            highContrast ? color.stretched(by: 1.65) : color
        }
        // Stretching alone can bring two colors on the same side of gray closer together,
        // so high contrast also enforces measured minimums.
        func surface(_ role: ThemeRole) -> ThemeColor {
            let color = adjusted(colors[role])
            return highContrast && color.contrast(with: strongest) < minimum ? opposite : color
        }
        let base = surface(.background), panel = surface(.panel)
        func foreground(_ role: ThemeRole, minimum: Double) -> ThemeColor {
            let color = adjusted(colors[role])
            let lowest = min(color.contrast(with: base), color.contrast(with: panel))
            return highContrast && lowest < minimum ? strongest : color
        }
        let paper = foreground(.text, minimum: minimum)
        let active = adjusted(colors[.active]), candidate = adjusted(colors[.candidate])

        func ink(_ fills: [ThemeColor]) -> ThemeColor {
            Self.ink(on: fills, preferring: [paper, base], minimum: minimum)
        }
        // Shade away from the label color so a gradient never lowers its contrast.
        func shaded(_ fill: ThemeColor, by amount: Double) -> [ThemeColor] {
            if highContrast { return [fill, fill] }
            let label = ink([fill])
            let away = label.luminance > fill.luminance ? ThemeColor.black : .white
            return [fill.mixed(with: away, by: amount), fill]
        }

        if theme.id == DialTheme.reprise.id, !highContrast {
            // Preserve the original dial's exact gradients.
            sectorFill = [ThemeColor(0x3D424F), panel]
            activeFill = [ThemeColor(0x1A66D9), active]
            candidateFill = [ThemeColor(0xFFECD1), candidate]
        } else {
            sectorFill = highContrast ? [panel, panel] : [panel.mixed(with: opposite, by: 0.09), panel]
            activeFill = shaded(active, by: 0.08)
            candidateFill = shaded(candidate, by: 0.2)
        }
        let original = theme.id == DialTheme.reprise.id
        let zones = original
            ? [ThemeColor(0x85BAFF), ThemeColor(0xFFD19C), ThemeColor(0xBDB3F0)].map(adjusted)
            : [adjusted(colors[.active].mixed(with: .white, by: 0.45)), candidate,
               adjusted(colors[.secondary].mixed(with: colors[.active], by: 0.3))]

        isDark = dark
        self.base = base
        self.panel = panel
        self.paper = paper
        quiet = foreground(.secondary, minimum: minimum)
        stroke = foreground(.outline, minimum: 3)
        accent = min(candidate.contrast(with: base), candidate.contrast(with: panel)) >= minimum ? candidate : paper
        onActive = ink(activeFill)
        onCandidate = ink(candidateFill)
        activeCheck = ink([onActive])
        self.zones = zones
        zoneInks = zones.map { ink([$0]) }
        flat = highContrast
    }

    /// Keep the theme's own colors when readable. Black or white always reaches at least
    /// 4.5:1 on any solid color, so the fallback is safe for custom themes too.
    static func ink(on fills: [ThemeColor], preferring preferred: [ThemeColor], minimum: Double) -> ThemeColor {
        func lowest(_ color: ThemeColor) -> Double {
            fills.map { color.contrast(with: $0) }.min() ?? 1
        }
        if let match = preferred.first(where: { lowest($0) >= minimum }) { return match }
        return lowest(.black) > lowest(.white) ? .black : .white
    }

    /// The system gradient lightens its top edge, so use it only beneath dark numbers.
    func zoneFill(_ index: Int) -> AnyShapeStyle {
        let position = index % zones.count
        let fill = zones[position]
        return !flat && zoneInks[position].luminance < fill.luminance
            ? AnyShapeStyle(fill.color.gradient) : AnyShapeStyle(fill.color)
    }

    func zoneInk(_ index: Int) -> Color { zoneInks[index % zoneInks.count].color }
}

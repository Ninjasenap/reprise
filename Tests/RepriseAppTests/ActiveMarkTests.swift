import AppKit
import RepriseCore
import SwiftUI
import Testing
@testable import RepriseApp

/// The active workspace is marked by a shape, a check in a disc beside its icon, and never by colour alone.
@MainActor
struct ActiveMarkTests {
    private static let diameters: [CGFloat] = [300, 340, 392, 440]
    /// Short and long names, on one line and on two.
    private static let names = [
        "Kod", "Kommunikation", "Systemförvaltning", "Ekonomi och budget", "Visual Studio Code",
        "Planering för region A kvartalsrapport", String(repeating: "W", count: 40),
    ]
    /// The widest and the narrowest icon that a workspace can show, and one between them.
    private static let symbols = ["bubble.left.and.bubble.right.fill", "music.note", "folder.fill"]

    private func iconSize(sectors: Int, diameter: CGFloat) -> CGFloat {
        (sectors > 6 ? 22 : 26) * min(1, diameter / 400)
    }

    // MARK: Placement

    @Test func theMarkIsLargeEnoughToReadOnEveryRing() {
        #expect(KransView.markSize(diameter: 300) == 14)
        #expect(KransView.markSize(diameter: 392) == 18)
        #expect(KransView.markSize(diameter: 440) == 18)
        for diameter in stride(from: 300 as CGFloat, through: 440, by: 4) {
            let size = KransView.markSize(diameter: diameter)
            // Never smaller than the marks on the row of apps, and never taller than the icon beside it.
            #expect(size >= 14 && size <= 30 * min(1, diameter / 400), "\(diameter)")
        }
    }

    /// Every page holds one to eight sectors, since nine or more workspaces are shown six at a time.
    @Test func theMarkStaysInsideItsSectorAndClearOfIconAndName() {
        var least = CGFloat.infinity
        for diameter in Self.diameters {
            for sectors in 1...8 {
                let short = SectorName.labels(Self.names)
                for sector in 0..<sectors {
                    for (name, short) in zip(Self.names, short) {
                        let fitted = KransView.label(name, short: short, sector: sector, sectors: sectors,
                                                     diameter: diameter)
                        for symbol in Self.symbols {
                            let icon = KransView.iconWidth(symbol, size: iconSize(sectors: sectors, diameter: diameter))
                            let mark = KransView.mark(sector: sector, sectors: sectors, diameter: diameter, icon: icon,
                                                      label: fitted.label, shift: fitted.shift)
                            let context: Comment = "\(Int(diameter)) pt, sector \(sector) of \(sectors), \(name), \(symbol)"
                            least = min(least, mark.clearance)
                            // Clear of the sector's outline, also when a neighbour has its thick one.
                            #expect(mark.clearance >= 4, context)

                            // The same centre line as the icon, and beside it.
                            let scale = min(1, diameter / 400)
                            let angle = 2 * CGFloat.pi * CGFloat(sector) / CGFloat(sectors) - .pi / 2
                            let middle = CGPoint(x: 0.353 * diameter * cos(angle) + fitted.shift,
                                                 y: 0.353 * diameter * sin(angle))
                            let rows = CGFloat(fitted.label.lines.count) * DialText.lineHeight(fitted.label.size)
                            let top = middle.y - (30 * scale + 4 + rows) / 2
                            #expect(abs(mark.centre.y - (top + 15 * scale)) < 0.01, context)
                            #expect(abs(mark.centre.x - middle.x) >= icon / 2 + mark.size / 2 + 2 - 0.01, context)
                            #expect((mark.centre.x > middle.x) == mark.trailing, context)
                            // Above the name, with more than the gap between the icon and the name.
                            #expect(mark.centre.y + mark.size / 2 + 4 <= top + 30 * scale + 4, context)
                        }
                    }
                }
            }
        }
        // The tightest place is eight sectors on the smallest ring, with the widest icon above a name of two lines.
        #expect(least < 8)
    }

    @Test func alikeSectorsKeepTheMarkOnTheRight() {
        for sectors in [1, 2, 4, 6, 8] {
            let label = DialLabel(lines: ["Kod"], size: 16, whole: true)
            for sector in [0, sectors / 2] where sector < sectors {
                // Straight up and straight down have as much room on both sides.
                let mark = KransView.mark(sector: sector, sectors: sectors, diameter: 440, icon: 36, label: label, shift: 0)
                #expect(mark.trailing, "sector \(sector) of \(sectors)")
            }
        }
    }

    @Test func iconWidthsMatchWhatIsDrawn() throws {
        for symbol in Self.symbols + ["briefcase.fill", "chevron.left.forwardslash.chevron.right"] {
            for size in [26, 19.5, 16.5] as [CGFloat] {
                let renderer = ImageRenderer(content: Image(systemName: symbol).font(.system(size: size, weight: .medium)))
                renderer.scale = 1
                let drawn = CGFloat(try #require(renderer.cgImage).width)
                #expect(abs(KransView.iconWidth(symbol, size: size) - drawn) <= 1.5, "\(symbol) at \(size)")
            }
        }
    }

    // MARK: Drawing

    private struct Drawn {
        let image: NSBitmapImageRep
        let marks: [KransView.Mark]
        let palette: DialPalette
    }

    private func render(_ names: [String], active index: Int, diameter: CGFloat, theme: DialTheme,
                        highContrast: Bool, hovering: Int? = nil) throws -> Drawn {
        var book = try ProjectBook(names: names)
        try book.select(book.projects[index].id)
        var options = book.projects[index].options
        options.highContrast = highContrast
        try book.setOptions(options, for: book.active)
        let items = book.projects.map { DialItem(project: $0) }
        var state = Krans(ids: items.map(\.id), active: book.active, diameter: diameter,
                          opening: CGPoint(x: diameter / 2, y: diameter / 2))
        if let hovering {
            let angle = 2 * Double.pi * Double(hovering) / Double(names.count) - .pi / 2
            state.point(CGPoint(x: diameter * (0.5 + 0.35 * cos(angle)), y: diameter * (0.5 + 0.35 * sin(angle))),
                        at: .zero)
            try #require(state.candidate == hovering)
        }
        let view = KransView(items: items, active: book.active, state: state, theme: theme,
                             select: { _ in }, changePage: {}, cancel: {})
        let renderer = ImageRenderer(content: view.frame(width: diameter, height: diameter))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        try #require(image.width == Int(diameter) && image.height == Int(diameter))
        let short = SectorName.labels(names)
        let marks = names.indices.map { sector in
            let fitted = KransView.label(names[sector], short: short[sector], sector: sector, sectors: names.count,
                                         diameter: diameter)
            let icon = KransView.iconWidth(items[sector].project.icon,
                                           size: iconSize(sectors: names.count, diameter: diameter))
            return KransView.mark(sector: sector, sectors: names.count, diameter: diameter, icon: icon,
                                  label: fitted.label, shift: fitted.shift)
        }
        return Drawn(image: NSBitmapImageRep(cgImage: image), marks: marks, palette: view.palette)
    }

    private func luminance(_ color: NSColor) -> Double {
        ThemeColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent).luminance
    }

    /// The shares of a disc that are as light as the mark's disc and as its check, by lightness alone.
    private func shares(_ drawn: Drawn, _ mark: KransView.Mark, centre: CGPoint, scale: CGFloat = 1)
        throws -> (disc: Double, check: Double) {
        let palette = drawn.palette
        let disc = palette.onActive.luminance, check = palette.activeCheck.luminance
        let radius = (mark.size / 2 - 1.5) * scale
        var total = 0.0, light = 0.0, dark = 0.0
        for dy in stride(from: -radius, through: radius, by: 1) {
            for dx in stride(from: -radius, through: radius, by: 1) where hypot(dx, dy) <= radius {
                let x = Int((centre.x + dx).rounded(.down)), y = Int((centre.y + dy).rounded(.down))
                let color = try #require(drawn.image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                let value = luminance(color)
                total += 1
                // Nearer the one than the other, since the edges of the check are blends of the two.
                if abs(value - disc) < abs(value - check) { light += 1 } else { dark += 1 }
            }
        }
        return (light / total, dark / total)
    }

    private func place(_ mark: KransView.Mark, diameter: CGFloat) -> CGPoint {
        CGPoint(x: diameter / 2 + mark.centre.x, y: diameter / 2 + mark.centre.y)
    }

    @Test(arguments: [false, true])
    func everyThemeDrawsACheckOnlyOnTheActiveWorkspace(highContrast: Bool) throws {
        let names = ["North", "East", "South", "West"]
        for theme in DialTheme.presets {
            for (active, hovering) in [(0, nil), (1, 3), (2, 2)] as [(Int, Int?)] {
                let drawn = try render(names, active: active, diameter: 392, theme: theme,
                                       highContrast: highContrast, hovering: hovering)
                let context: Comment = "\(theme.name), active \(active)"
                // The disc and its check differ in lightness from each other and from the sector, so no hue is needed.
                #expect(drawn.palette.activeCheck.contrast(with: drawn.palette.onActive) >= 4.5, context)
                for fill in drawn.palette.activeFill {
                    #expect(drawn.palette.onActive.contrast(with: fill) >= 4.5, context)
                }
                for sector in names.indices {
                    let found = try shares(drawn, drawn.marks[sector], centre: place(drawn.marks[sector], diameter: 392))
                    if sector == active {
                        #expect(found.disc > 0.5, "\(context): disc \(found.disc)")
                        #expect(found.check > 0.08 && found.check < 0.5, "\(context): check \(found.check)")
                    } else {
                        // An even sector fill is all on one side, whichever it is.
                        #expect(min(found.disc, found.check) < 0.02, "\(context), sector \(sector): \(found)")
                    }
                }
            }
        }
    }

    @Test(arguments: [2, 3, 5, 6, 7, 8])
    func theCheckIsDrawnWhereItIsPlacedAtEverySectorCount(sectors: Int) throws {
        let names = Array(["Kod", "Kommunikation", "Ekonomi och budget", "Musik", "Systemförvaltning", "Hem", "Foto",
                           "Visual Studio Code"].prefix(sectors))
        for diameter in [300, 440] as [CGFloat] {
            for active in names.indices {
                let drawn = try render(names, active: active, diameter: diameter, theme: .reprise, highContrast: false)
                let found = try shares(drawn, drawn.marks[active], centre: place(drawn.marks[active], diameter: diameter))
                let context: Comment = "\(Int(diameter)) pt, \(names[active]) of \(sectors): \(found)"
                #expect(found.disc > 0.5, context)
                #expect(found.check > 0.08 && found.check < 0.5, context)
                #expect(drawn.marks[active].clearance >= 4, context)
            }
        }
    }

    @Test(arguments: [false, true])
    func theThemePreviewShowsTheCheckThatItsCaptionPromises(highContrast: Bool) throws {
        #expect(ThemeSettingsView.previewCaption == "Aktiv arbetsyta har även en bock. Markerat val har även en kraftig kontur.")
        let names = ThemePreview.names
        let renderer = ImageRenderer(content: ThemePreview(theme: .reprise, highContrast: highContrast))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        try #require(image.width == 648 && image.height == 472)
        let short = SectorName.labels(names)
        let fitted = KransView.label(names[0], short: short[0], sector: 0, sectors: names.count, diameter: 392)
        let project = try #require(try ProjectBook(names: names).projects.first)
        let mark = KransView.mark(sector: 0, sectors: names.count, diameter: 392,
                                  icon: KransView.iconWidth(project.icon, size: iconSize(sectors: 4, diameter: 392)),
                                  label: fitted.label, shift: fitted.shift)
        let drawn = Drawn(image: NSBitmapImageRep(cgImage: image), marks: [mark],
                          palette: DialPalette(theme: .reprise, highContrast: highContrast))
        // The ring is 392 points at 146 from the left, drawn at 0.6 of its size in the middle of the preview.
        let centre = CGPoint(x: 2 * (162 + 0.6 * (146 + 196 + mark.centre.x - 270)),
                             y: 2 * (118 + 0.6 * (196 + mark.centre.y - 196)))
        let found = try shares(drawn, mark, centre: centre, scale: 1.2)
        #expect(found.disc > 0.5, "\(found)")
        #expect(found.check > 0.08 && found.check < 0.5, "\(found)")
    }
}

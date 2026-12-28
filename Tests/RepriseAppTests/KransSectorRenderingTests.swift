import AppKit
import RepriseCore
import SwiftUI
import Testing
@testable import RepriseApp

@MainActor
struct KransSectorRenderingTests {
    private func render(hovering index: Int?, mode: DialMode, highContrast: Bool) throws -> NSBitmapImageRep {
        var book = try ProjectBook(names: ["North", "East", "South", "West"])
        try book.select(book.projects[1].id)
        var options = book.projects[1].options
        options.highContrast = highContrast
        try book.setOptions(options, for: book.active)

        let items = book.projects.map { DialItem(project: $0, apps: []) }
        var state = Krans(ids: items.map(\.id), active: book.active, diameter: 392,
                          opening: CGPoint(x: 196, y: 196))
        if let index { state.point(CGPoint(x: index == 1 ? 332 : 60, y: 196), at: .zero) }
        try #require(state.candidate == index)

        let view = KransView(items: items, active: book.active, state: state, mode: mode,
                             select: { _ in }, changePage: {}, cancel: {})
            .frame(width: 392, height: 392)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        try #require(image.width == 392 && image.height == 392)
        return NSBitmapImageRep(cgImage: image)
    }

    /// Color at an offset from the dial's center.
    private func pixel(_ image: NSBitmapImageRep, _ x: Double, _ y: Double) throws -> NSColor {
        try #require(image.colorAt(x: Int(196 + x), y: Int(196 + y))?.usingColorSpace(.sRGB))
    }

    private func gray(_ color: NSColor) throws -> CGFloat {
        try #require(color.usingColorSpace(.genericGray)).whiteComponent
    }

    /// Peak paleness across East's outer edge (radius ~190.5) at one angle.
    private func eastRimPeak(_ image: NSBitmapImageRep, degrees: Double) throws -> CGFloat {
        let angle = degrees * .pi / 180
        return try stride(from: 188.0, through: 192.0, by: 0.5).map { radius in
            let color = try pixel(image, radius * cos(angle), radius * sin(angle))
            return min(color.redComponent, color.greenComponent, color.blueComponent) * color.alphaComponent
        }.max() ?? 0
    }

    @Test(arguments: [false, true])
    func activeStaysBlueAndOnlyAllowedHoverHighlights(highContrast: Bool) throws {
        let cases: [(hover: Int?, mode: DialMode)] = [
            (nil, .switchProject), (3, .switchProject), (1, .switchProject),
            (1, .moveWindow), // Blocked: East is already the active workspace.
            (3, .moveWindow), // Allowed destination.
        ]
        for (index, mode) in cases {
            let image = try render(hovering: index, mode: mode, highContrast: highContrast)
            let context: Comment = "hover: \(String(describing: index)), mode: \(String(describing: mode))"

            // Interior samples avoid labels, the checkmark and radial strokes.
            for (x, y) in [(100.0, -48.0), (100, 48), (160, -56), (160, 56)] {
                let active = try pixel(image, x, y)
                let west = try pixel(image, -x, y)
                let ordinary = try pixel(image, y, x)
                for color in [active, west, ordinary] { try #require(color.alphaComponent > 0.9) }
                let (activeGray, westGray, ordinaryGray) = try (gray(active), gray(west), gray(ordinary))

                #expect(active.blueComponent > active.redComponent + 0.18, context)
                #expect(active.blueComponent > active.greenComponent + 0.1, context)
                #expect(activeGray > ordinaryGray + 0.06, context)
                // Contrast darkens the neutral fill, proving the option took effect.
                #expect((ordinary.redComponent < 0.12) == highContrast, context)

                if index == 3 {
                    // High contrast can clip peach to white, so only normal contrast needs a warm margin.
                    #expect(west.redComponent > 0.9 && west.greenComponent > 0.6, context)
                    #expect(west.redComponent > west.blueComponent + (highContrast ? -0.02 : 0.1), context)
                    #expect(westGray > activeGray + 0.1, context)
                    #expect(westGray > ordinaryGray + 0.3, context)
                } else {
                    #expect(westGray < activeGray, context)
                }
            }

            // Compare the pale outline only over East's darker blue fill.
            let outlined = index == 1 && mode == .switchProject
            for degrees in [-32.0, -22.0, 22.0, 32.0] {
                let peak = try eastRimPeak(image, degrees: degrees)
                #expect(outlined ? peak > 0.7 : peak < 0.55, context)
            }
        }
    }
}

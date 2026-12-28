import CoreGraphics

/// One explicit zone choice for a shared window in one workspace. Lives only as
/// long as the link. It names a display and layout, never a window or a frame.
package struct SharedZone: Equatable, Sendable {
    package let display: String
    package let template: ZoneTemplate
    package let index: Int

    package init?(display: String?, template: ZoneTemplate, index: Int) {
        guard let display, !display.isEmpty,
              (0..<(template.zoneCount)).contains(index) else { return nil }
        self.display = display
        self.template = template
        self.index = index
    }

    /// A different display or an edited layout needs a new choice. Never guess a replacement.
    package func destination(display: String?, template: ZoneTemplate, area: CGRect) -> CGRect? {
        guard display == self.display, template == self.template else { return nil }
        let frames = template.frames(in: area)
        return frames.indices.contains(index) ? frames[index] : nil
    }
}

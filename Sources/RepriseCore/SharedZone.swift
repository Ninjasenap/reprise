import CoreGraphics

/// The zone of a linked window in one workspace. It names a display and layout, never a window or a frame.
package struct SharedZone: Equatable, Sendable {
    package let display: String
    package let template: ZoneTemplate
    package let index: Int
    /// Chosen from a quick layout instead of the workspace's own. Later layout edits do not affect it.
    package let fixed: Bool

    package init?(display: String?, template: ZoneTemplate, index: Int, fixed: Bool = false) {
        guard let display, !display.isEmpty,
              (0..<(template.zoneCount)).contains(index) else { return nil }
        self.display = display
        self.template = template
        self.index = index
        self.fixed = fixed
    }

    /// The zone number follows new widths and heights as long as every column has as many zones as before.
    /// Any other layout or display needs a new choice. Never guess a replacement.
    package func destination(display: String?, template: ZoneTemplate, area: CGRect) -> CGRect? {
        guard display == self.display, let layout = layout(for: template) else { return nil }
        let frames = layout.frames(in: area)
        return frames.indices.contains(index) ? frames[index] : nil
    }

    /// The layout that the zone number refers to, or nil if the workspace's layout has another structure.
    package func layout(for template: ZoneTemplate) -> ZoneTemplate? {
        if fixed { return self.template }
        return template.heights.map(\.count) == self.template.heights.map(\.count) ? template : nil
    }
}

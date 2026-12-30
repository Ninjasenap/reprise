import AppKit

/// The texts in the middle of the dial, fitted to the circle they stand in. Their sizes follow the ring as the
/// sector names do. Every line gets the width the circle has at its own height. A line that does not fit there is
/// left out, the least needed one first, and the rest is centred again. The name and the page button always stay.
@MainActor
struct DialHub: Equatable {
    enum Part: Hashable { case caption, title, detail, hint, page }

    /// What the middle should say, before it is fitted.
    struct Content: Hashable {
        /// The action, or the workspace of a highlighted app.
        var caption: String
        /// The workspace, or the highlighted app.
        var name: String
        /// The number of links, or the app's zone and state. Empty for nothing.
        var detail: String = ""
        /// One hint in its wordings, the longest first.
        var hints: [String] = []
        /// The page button's text, when there are more workspaces than one ring holds.
        var page: String? = nil
        /// An app is highlighted. Its workspace above and its zone below are shortened before they are left out.
        var app = false
    }

    struct Line: Equatable {
        let part: Part
        let text: String
        /// The size it is drawn in.
        let size: CGFloat
        let tracking: CGFloat
        /// From the middle of the hub, with y down.
        let frame: CGRect
        /// How wide the text is in that size.
        let width: CGFloat
        /// The name as it was divided. Nil for other lines, and for a name that only a smaller block can hold.
        var label: DialLabel? = nil
        /// Whether all of it is shown.
        var whole: Bool { part == .title ? label != nil : width <= frame.width }
        /// From the middle of the hub to the point of the line that is farthest out. The page button has round ends.
        var reach: CGFloat {
            let far = max(abs(frame.minY), abs(frame.maxY))
            guard part == .page else { return hypot(frame.width / 2, far) }
            let end = frame.height / 2
            return hypot(max(0, frame.width / 2 - end), far - end) + end
        }
    }

    let lines: [Line]
    let spacing: CGFloat
    let metrics: Metrics

    func line(_ part: Part) -> Line? { lines.first { $0.part == part } }

    /// The hub's diameter as a share of the ring's.
    nonisolated static let share: CGFloat = 0.405
    nonisolated static let pageSymbol = "arrow.right.circle"

    /// Sizes for one ring. A ring of 400 points or more has the full sizes.
    struct Metrics: Hashable {
        let diameter: CGFloat
        var scale: CGFloat { min(1, diameter / 400) }
        /// The texts stay this far inside the hub's edge.
        var radius: CGFloat { diameter * (DialHub.share / 2 - 0.012) }
        var caption: CGFloat { max(10, (12 * scale).rounded()) }
        var tracking: CGFloat { 1.2 * scale }
        var title: CGFloat { (25 * scale).rounded() }
        var titleLeast: CGFloat { max(11, (13 * scale).rounded()) }
        /// A name that cannot be divided in two is set in a block of three lines.
        var block: CGFloat { max(12, (20 * scale).rounded()) }
        var blockLeast: CGFloat { 9 }
        var detail: CGFloat { max(10, (14 * scale).rounded()) }
        var hint: CGFloat { max(10, (12 * scale).rounded()) }
        var page: CGFloat { max(10, (12 * scale).rounded()) }
        var pagePadding: CGSize { CGSize(width: max(5, (8 * scale).rounded()), height: max(2, (4 * scale).rounded())) }
        var pageGap: CGFloat { 4 }
        var spacing: CGFloat { max(2, (5 * scale).rounded()) }

        func size(_ part: Part) -> CGFloat {
            switch part {
            case .caption: caption
            case .title: title
            case .detail: detail
            case .hint: hint
            case .page: page
            }
        }

        /// A text may be set one point smaller before it counts as too long. More than that would show as a jump
        /// between two workspaces.
        func least(_ part: Part) -> CGFloat { max(9, size(part) - 1) }
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }

    static func weight(_ part: Part) -> NSFont.Weight { part == .caption || part == .title ? .semibold : .medium }

    static func width(_ text: String, _ part: Part, size: CGFloat, tracking: CGFloat = 0) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font(size, weight(part))]).width)
            + tracking * CGFloat(text.count)
    }

    private struct Key: Hashable {
        let content: Content
        let diameter: CGFloat
    }
    private static var known: [Key: DialHub] = [:]

    static func fit(_ content: Content, diameter: CGFloat) -> DialHub {
        let key = Key(content: content, diameter: diameter)
        if let hub = known[key] { return hub }
        if known.count > 300 { known.removeAll() }
        let hub = compute(content, Metrics(diameter: diameter))
        known[key] = hub
        return hub
    }

    private static func compute(_ content: Content, _ metrics: Metrics) -> DialHub {
        var parts: [Part] = [.title]
        if !content.caption.isEmpty { parts.insert(.caption, at: 0) }
        if !content.detail.isEmpty { parts.append(.detail) }
        if !content.hints.isEmpty { parts.append(.hint) }
        if content.page != nil { parts.append(.page) }
        // Left out to show the whole name, in this order. Then what is left out only when it has no room itself.
        let optional: [Part] = content.app ? [.caption] : [.hint, .detail]
        let needed: [Part] = content.app ? [.detail] : [.caption]
        let free = 1 + optional.filter(parts.contains).count
        var tries = [attempt(parts, content, metrics)]
        for part in optional + needed where parts.contains(part) {
            parts.removeAll { $0 == part }
            tries.append(attempt(parts, content, metrics))
        }
        let best = tries.prefix(free).first { $0.fits && $0.whole } ?? tries.first { $0.fits } ?? tries[tries.count - 1]
        return best.hub
    }

    private static func height(_ part: Part, _ metrics: Metrics) -> CGFloat {
        DialText.lineHeight(metrics.size(part)) + (part == .page ? 2 * metrics.pagePadding.height : 0)
    }

    /// Top and bottom of every line when the lines are centred as one group.
    private static func stack(_ heights: [CGFloat], _ spacing: CGFloat) -> [(top: CGFloat, bottom: CGFloat)] {
        var y = -(heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))) / 2
        return heights.map { height in
            defer { y += height + spacing }
            return (y, y + height)
        }
    }

    /// How wide the circle is across a whole line.
    private static func room(_ line: (top: CGFloat, bottom: CGFloat), _ metrics: Metrics) -> CGFloat {
        let far = max(abs(line.top), abs(line.bottom)), radius = metrics.radius
        return far < radius ? (2 * (radius * radius - far * far).squareRoot()).rounded(.down) : 0
    }

    private static func attempt(_ parts: [Part], _ content: Content,
                                _ metrics: Metrics) -> (hub: DialHub, fits: Bool, whole: Bool) {
        let title = parts.firstIndex(of: .title) ?? 0
        func heights(_ name: CGFloat) -> [CGFloat] { parts.map { $0 == .title ? name : height($0, metrics) } }
        // The room for a name of one line and of two, in the full size. A smaller name stands nearer the middle,
        // where the circle is wider.
        let rooms = [1, 2].map { lines in
            room(stack(heights(CGFloat(lines) * DialText.lineHeight(metrics.title)), metrics.spacing)[title], metrics)
        }
        let label = DialText.fit(content.name, widths: rooms, size: metrics.title, least: metrics.titleLeast)
        let name = label.whole ? CGFloat(label.lines.count) * DialText.lineHeight(label.size)
            : 3 * DialText.lineHeight(metrics.block)
        let places = stack(heights(name), metrics.spacing)
        var fits = true
        let lines = zip(parts, places).map { part, place -> Line in
            let room = room(place, metrics), height = place.bottom - place.top
            func frame(_ width: CGFloat) -> CGRect { CGRect(x: -width / 2, y: place.top, width: width, height: height) }
            switch part {
            case .title:
                guard label.whole else {
                    return Line(part: part, text: content.name, size: metrics.block, tracking: 0, frame: frame(room),
                                width: width(content.name, part, size: metrics.block))
                }
                let width = label.lines.map { DialText.width($0, DialText.font(label.size)) }.max() ?? 0
                return Line(part: part, text: content.name, size: label.size, tracking: 0, frame: frame(max(width, 1)),
                            width: width, label: label)
            case .page:
                let text = content.page ?? "", size = metrics.page
                let width = width(text, part, size: size) + metrics.pageGap + 2 * metrics.pagePadding.width
                    + ceil(KransView.iconWidth(pageSymbol, size: size))
                let line = Line(part: part, text: text, size: size, tracking: 0, frame: frame(width), width: width)
                if line.reach > metrics.radius { fits = false }
                return line
            case .caption, .detail, .hint:
                let texts = part == .hint ? content.hints : [part == .caption ? content.caption : content.detail]
                let tracking = part == .caption && !content.app ? metrics.tracking : 0
                let sizes = Array(stride(from: metrics.size(part), through: metrics.least(part), by: -0.5))
                for text in texts {
                    for size in sizes {
                        let width = width(text, part, size: size, tracking: tracking * size / metrics.size(part))
                        guard width <= room else { continue }
                        return Line(part: part, text: text, size: size, tracking: tracking * size / metrics.size(part),
                                    frame: frame(room), width: width)
                    }
                }
                // A name or a state is shortened where it stands, as long as most of it shows.
                let text = texts[texts.count - 1], size = sizes[sizes.count - 1]
                let width = width(text, part, size: size)
                if !content.app || room < min(width, 6 * size) { fits = false }
                return Line(part: part, text: text, size: size, tracking: 0, frame: frame(room), width: width)
            }
        }
        return (DialHub(lines: lines, spacing: metrics.spacing, metrics: metrics), fits, label.whole)
    }
}

import AppKit
import RepriseCore
import SwiftUI

enum DialMode: Equatable {
    case switchProject, moveWindow, recallProject

    func allows(_ id: UUID, active: UUID) -> Bool {
        self != .moveWindow || id != active
    }

    /// Index of the item that stays visible but cannot be chosen.
    func blockedIndex(in ids: [UUID], active: UUID) -> Int? {
        ids.firstIndex { !allows($0, active: active) }
    }

    func hasTarget(in ids: [UUID], active: UUID) -> Bool {
        ids.contains { allows($0, active: active) }
    }

    var actionName: String {
        switch self {
        case .switchProject: "Byt arbetsyta"
        case .moveWindow: "Flytta fönster"
        case .recallProject: "Granska arbetsyta"
        }
    }

    func hubLabel(isActive: Bool) -> String {
        switch self {
        case .switchProject: isActive ? actionName.uppercased() : "BYT TILL"
        case .moveWindow: isActive ? actionName.uppercased() : "FLYTTA TILL"
        case .recallProject: "GRANSKA"
        }
    }

    func hubDetail(isActive: Bool, countLabel: String) -> String {
        self == .moveWindow && isActive ? "Välj arbetsyta" : countLabel
    }

    func sectorLabel(name: String, isActive: Bool) -> String {
        switch self {
        case .switchProject: isActive ? name : "Byt till \(name)"
        case .moveWindow: isActive ? name : "Flytta fönstret till \(name)"
        case .recallProject: "Granska arbetsytan \(name)"
        }
    }

    func sectorValue(isActive: Bool, isHot: Bool, countLabel: String) -> String {
        if isActive {
            return self == .moveWindow ? "Aktiv arbetsyta, kan inte väljas" : "Aktiv arbetsyta"
        }
        return isHot ? "Markerad" : countLabel
    }

    /// What VoiceOver reads when the dial opens.
    func opening(active name: String, offersReview: Bool) -> String {
        "\(actionName). Aktiv arbetsyta, \(name)." + (offersReview ? " Tryck R för att granska markerad arbetsyta." : "")
    }

    func announcement(name: String, isActive: Bool, countLabel: String) -> String {
        let label = sectorLabel(name: name, isActive: isActive)
        return isActive ? "\(label), aktiv arbetsyta, \(countLabel)" : "\(label), \(countLabel)"
    }
}

/// Selection rules for a dial with an optional blocked item.
extension Krans {
    private func isOnBlocked(_ blocked: Int?) -> Bool {
        blocked != nil && candidate == blocked
    }

    mutating func step(backwards: Bool, blocked: Int?) {
        step(backwards: backwards)
        if isOnBlocked(blocked) { step(backwards: backwards) }
    }

    /// A click on the blocked item is ignored and leaves the dial open.
    mutating func click(_ index: Int, window: Int? = nil, blocked: Int?) -> Choice? {
        index == blocked ? nil : click(index, window: window)
    }

    /// Confirming on the blocked item ends the dial without a selection.
    mutating func confirm(blocked: Int?) -> Choice? {
        guard !finished else { return nil }
        if isOnBlocked(blocked) {
            cancel()
            return nil
        }
        return confirm()
    }
}

struct DialItem: Identifiable {
    let project: ProjectBook.Project
    /// The workspace's fan, in order.
    var windows: [DialWindow] = []
    var display: String? = nil
    var snapshot = false
    var template: ZoneTemplate { project.template(for: display) }
    var id: UUID { project.id }
    /// Open windows for a written review. A window is never both pinned and shared.
    var apps: [String] {
        windows.filter { !$0.closed }.map { ($0.pinned ? "Fäst · " : $0.shared ? "Delat · " : "") + $0.app }
    }
    var countLabel: String {
        if snapshot {
            if windows.isEmpty { return "Inga kopplingar" }
            return windows.count == 1 ? "1 koppling" : "\(windows.count) kopplingar"
        }
        return windows.isEmpty ? "Inga fönster" : "\(windows.count) fönster"
    }
}

private struct Slice: Shape {
    /// The radii as shares of the diameter, and the angle left open at each side.
    static let outer: CGFloat = 0.486
    static let inner: CGFloat = 0.217
    static let gap: CGFloat = 0.007

    let centre: Double
    let spread: Double
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let start = Angle.radians(centre - spread / 2 + Self.gap)
        let end = Angle.radians(centre + spread / 2 - Self.gap)
        var path = Path()
        path.addArc(center: c, radius: rect.width * Self.outer, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: c, radius: rect.width * Self.inner, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

/// Keep the current workspace legible even when it is a disabled move destination.
struct SectorButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.94 : 1)
    }
}

struct KransView: View {
    let items: [DialItem]
    let active: UUID
    let state: Krans
    var mode: DialMode = .switchProject
    /// Overrides the saved theme, for previews and tests.
    var theme: DialTheme? = nil
    /// Offers R for the highlighted workspace.
    var allowsRecall = false
    /// An app is being dragged, so the middle tells where it would be linked.
    var isLinking = false
    /// The row of open apps is shown above the ring, so an app can be dragged from it to a workspace.
    var canLinkApps = false
    let select: (Int) -> Void
    let changePage: () -> Void
    let cancel: () -> Void

    var palette: DialPalette {
        DialPalette(theme: theme ?? ThemeLibrary.shared.current,
                    highContrast: items.first { $0.id == active }?.project.options.highContrast == true)
    }

    /// The highlighted app.
    var window: (index: Int, value: DialWindow)? {
        guard let index = state.candidate, let window = state.window, items[index].windows.indices.contains(window)
        else { return nil }
        return (window, items[index].windows[window])
    }

    var recallHint: String? {
        guard mode == .switchProject, allowsRecall, state.candidate != nil, window == nil else { return nil }
        return Self.recallHints[0]
    }

    /// The hint for R, and what remains of it in a small ring.
    static let recallHints = ["R · Granska arbetsyta", "R · Granska"]

    /// What VoiceOver reads for the hint.
    static let recallHintSpoken = "Tryck R för att granska arbetsytan"

    /// A workspace without links or saved resources says how it gets its first app. Only while the row of open apps
    /// is there to drag from, and not during a drag, when the label at the pointer says more.
    var linkHint: String? {
        guard mode == .switchProject, canLinkApps, !isLinking, window == nil, let target, target.windows.isEmpty,
              !target.project.options.resources.hasContent else { return nil }
        return Self.linkHints[0]
    }

    static let linkHints = ["Dra en app till arbetsytan", "Dra hit en app"]
    /// VoiceOver also gets the way without a pointer.
    static let linkHintSpoken = "Dra en app från raden ovanför till arbetsytan, eller gå till raden med pil upp och tryck L"

    /// A hint in its wordings, the longest first, and what VoiceOver reads for it. An empty workspace has nothing to
    /// review, so its first app comes before R.
    var hubHint: (texts: [String], spoken: String)? {
        if linkHint != nil { return (Self.linkHints, Self.linkHintSpoken) }
        return recallHint == nil ? nil : (Self.recallHints, Self.recallHintSpoken)
    }

    private func hubLabel(_ target: DialItem) -> String {
        guard window == nil else { return target.project.name }
        return isLinking && state.candidate != nil ? "KOPPLA TILL" : mode.hubLabel(isActive: target.id == active)
    }

    private var target: DialItem? {
        if let index = state.candidate { return items[index] }
        return items.first { $0.id == active }
    }

    /// What the middle says now. Nil without any workspace to name.
    var hub: DialHub.Content? { target.map(hubContent) }

    /// What the middle says about `target`, before it is fitted to the ring.
    func hubContent(_ target: DialItem) -> DialHub.Content {
        DialHub.Content(
            caption: hubLabel(target),
            name: window?.value.name ?? target.project.name,
            detail: window?.value.detail ?? mode.hubDetail(isActive: target.id == active, countLabel: target.countLabel),
            hints: hubHint?.texts ?? [],
            page: state.hasOverflow ? "Sida \(state.page + 1) av 2" : nil,
            app: window != nil)
    }

    var body: some View {
        let ink = palette
        GeometryReader { proxy in
            let d = proxy.size.width
            let spread = 2 * Double.pi / Double(state.indices.count)
            let labels = SectorName.labels(items.map(\.project.name))
            ZStack {
                Circle().fill(ink.base.color).overlay(Circle().strokeBorder(ink.stroke.color, lineWidth: 1))
                ForEach(Array(state.indices), id: \.self) { i in
                    let angle = Double(i - state.indices.lowerBound) * spread - .pi / 2
                    sector(i, label: labels[i], angle: angle, spread: spread, diameter: d, ink: ink)
                }
                if let target {
                    let hub = DialHub.fit(hubContent(target), diameter: d)
                    VStack(spacing: hub.spacing) {
                        ForEach(hub.lines, id: \.part) { hubLine($0, in: hub, ink: ink) }
                    }
                    .frame(width: d * DialHub.share, height: d * DialHub.share)
                    .background(LinearGradient(colors: [ink.panel.color, ink.base.color],
                                               startPoint: .top, endPoint: .bottom), in: Circle())
                    .overlay(Circle().stroke(ink.stroke.color, lineWidth: 1))
                    .accessibilityElement(children: .contain)
                }
            }
            .foregroundStyle(ink.paper.color)
        }
        .environment(\.colorScheme, ink.isDark ? .dark : .light)
        .accessibilityAction(.escape, cancel)
    }

    /// One line in the middle, in the place and size that `DialHub` measured for it.
    @ViewBuilder
    private func hubLine(_ line: DialHub.Line, in hub: DialHub, ink: DialPalette) -> some View {
        let font = Font.system(size: line.size, weight: line.part == .caption || line.part == .title ? .semibold : .medium,
                               design: DialText.design)
        let box = line.frame.size
        switch line.part {
        case .caption:
            Text(verbatim: line.text).font(font).tracking(line.tracking).foregroundStyle(ink.accent.color)
                .lineLimit(1).minimumScaleFactor(0.9).truncationMode(.middle)
                .frame(width: box.width, height: box.height)
        case .title:
            if let label = line.label {
                DialLabelText(label: label).accessibilityElement().accessibilityLabel(line.text)
            } else {
                Text(verbatim: line.text).font(font).multilineTextAlignment(.center)
                    .lineLimit(3).minimumScaleFactor(hub.metrics.blockLeast / line.size).truncationMode(.middle)
                    .frame(width: box.width, height: box.height)
            }
        case .detail:
            Text(verbatim: line.text).font(font).foregroundStyle(ink.quiet.color)
                .lineLimit(1).minimumScaleFactor(0.9)
                .frame(width: box.width, height: box.height)
        case .hint:
            Text(verbatim: line.text).font(font).foregroundStyle(ink.quiet.color)
                .lineLimit(1).minimumScaleFactor(0.9)
                .frame(width: box.width, height: box.height)
                .accessibilityLabel(hubHint?.spoken ?? line.text)
        case .page:
            Button(action: changePage) {
                HStack(spacing: hub.metrics.pageGap) {
                    Image(systemName: DialHub.pageSymbol)
                    Text(verbatim: line.text).lineLimit(1).fixedSize()
                }
                .font(font)
                .frame(width: box.width, height: box.height)
                .background(ink.panel.color, in: Capsule())
                .contentShape(Capsule())
            }.buttonStyle(.plain).accessibilityLabel("Visa nästa grupp")
        }
    }

    private static let iconHeight: CGFloat = 30
    private static let iconGap: CGFloat = 4
    /// Where a sector's icon and name are centred, as a share of the diameter.
    private static let labelRadius: CGFloat = 0.353

    /// The name in a sector, measured where it is drawn, and how far sideways the sector's content moves to give a
    /// long name more room.
    static func label(_ name: String, short: String, sector: Int, sectors: Int,
                      diameter: CGFloat) -> (label: DialLabel, shift: CGFloat) {
        // Smaller rings have smaller names.
        let compact = sectors > 6, scale = min(1, diameter / 400), full: CGFloat = compact ? 14 : 16
        let size = max(12, (full * scale).rounded()), least = max(10, size - 4)
        let iconHeight = iconHeight * scale
        let ring = RingGeometry(count: sectors, diameter: diameter)
        let angle = 2 * CGFloat.pi * CGFloat(sector) / CGFloat(sectors) - .pi / 2
        let centre = CGPoint(x: labelRadius * diameter * cos(angle), y: labelRadius * diameter * sin(angle))
        func fit(_ shift: CGFloat) -> DialLabel {
            let widths = [1, 2].map { lines -> CGFloat in
                // The icon above pushes the name down.
                ring.room(in: sector, around: CGPoint(x: centre.x + shift, y: centre.y + (iconHeight + iconGap) / 2),
                          height: CGFloat(lines) * DialText.lineHeight(size))
            }
            return DialText.fit(name, short: short, widths: widths, size: size, least: least)
        }
        var best = (label: fit(0), shift: CGFloat(0))
        // Larger is better, but a hyphen costs as much as in `DialText`. Then fewer lines. The smallest move wins.
        func rank(_ label: DialLabel) -> (Int, CGFloat, Int) {
            (label.whole ? 1 : 0, label.size - (label.hyphenated ? DialText.near : 0), -label.lines.count)
        }
        for step in 1...4 where rank(best.label) < (1, size, -1) {
            for shift in [CGFloat(step), -CGFloat(step)].map({ $0 * diameter * 0.012 }) {
                let label = fit(shift)
                if rank(label) > rank(best.label) { best = (label, shift) }
            }
        }
        return best
    }

    /// The check that marks the active workspace. It is a shape, so that the workspace is never told from the others
    /// by its colour alone.
    struct Mark: Equatable {
        /// The disc's diameter.
        let size: CGFloat
        /// True to the right of the icon, false to the left.
        let trailing: Bool
        /// The disc's centre, from the ring's centre with y down.
        let centre: CGPoint
        /// From the disc to the nearest edge of its sector.
        let clearance: CGFloat
    }

    /// Between the icon and the mark.
    private static let markGap: CGFloat = 2
    private static var widths: [String: CGFloat] = [:]

    /// 18 points on a full ring and never under 14, the least for the marks on the row of apps.
    static func markSize(diameter: CGFloat) -> CGFloat { max(14, (18 * min(1, diameter / 400)).rounded()) }

    /// How wide a workspace's icon is drawn.
    static func iconWidth(_ symbol: String, size: CGFloat) -> CGFloat {
        let key = "\(symbol) \(size)"
        if let width = widths[key] { return width }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .medium))
        let width = image?.size.width ?? size * 1.4
        widths[key] = width
        return width
    }

    /// Where the active workspace's mark is drawn: beside the icon and level with its middle, which is above the
    /// name whatever its length. `icon` is the icon's width. The side with more room to the sector's edges is used,
    /// and the right one when they are alike.
    static func mark(sector: Int, sectors: Int, diameter: CGFloat, icon: CGFloat, label: DialLabel,
                     shift: CGFloat) -> Mark {
        let scale = min(1, diameter / 400), size = markSize(diameter: diameter)
        let spread = 2 * CGFloat.pi / CGFloat(max(1, sectors)), angle = CGFloat(sector) * spread - .pi / 2
        let content = iconHeight * scale + iconGap + CGFloat(label.lines.count) * DialText.lineHeight(label.size)
        let middle = labelRadius * diameter * cos(angle) + shift
        let y = labelRadius * diameter * sin(angle) - content / 2 + iconHeight * scale / 2
        func place(_ trailing: Bool) -> Mark {
            let centre = CGPoint(x: middle + (trailing ? 1 : -1) * (icon / 2 + markGap + size / 2), y: y)
            let radius = hypot(centre.x, centre.y)
            let turn = abs(remainder(atan2(centre.y, centre.x) - angle, 2 * .pi))
            // The distance to a straight side. A single sector has none.
            let side = sectors > 1 ? radius * sin(spread / 2 - Slice.gap - turn) : .infinity
            let edge = min(radius - Slice.inner * diameter, Slice.outer * diameter - radius, side)
            return Mark(size: size, trailing: trailing, centre: centre, clearance: edge - size / 2)
        }
        let right = place(true), left = place(false)
        return left.clearance > right.clearance + 0.5 ? left : right
    }

    private func sector(_ index: Int, label: String, angle: Double, spread: Double, diameter d: CGFloat,
                        ink: DialPalette) -> some View {
        let item = items[index]
        let active = item.id == active
        let enabled = mode.allows(item.id, active: self.active)
        let hot = enabled && state.candidate == index
        let slice = Slice(centre: angle, spread: spread)
        let x = cos(angle), y = sin(angle)
        let compact = state.indices.count > 6
        let fill = active ? ink.activeFill : (hot ? ink.candidateFill : ink.sectorFill)
        let foreground = active ? ink.onActive : (hot ? ink.onCandidate : ink.paper)
        let iconSize = (compact ? 22 : 26) * min(1, d / 400)
        return Button { select(index) } label: {
            ZStack {
                slice.fill(LinearGradient(colors: fill.map(\.color),
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                slice.stroke(hot ? ink.paper.color : ink.stroke.color, lineWidth: hot ? 2.8 : 0.75)
                let name = Self.label(item.project.name, short: label, sector: index - state.indices.lowerBound,
                                      sectors: state.indices.count, diameter: d)
                let mark = active ? Self.mark(sector: index - state.indices.lowerBound, sectors: state.indices.count,
                                              diameter: d, icon: Self.iconWidth(item.project.icon, size: iconSize),
                                              label: name.label, shift: name.shift) : nil
                VStack(spacing: Self.iconGap) {
                    Image(systemName: item.project.icon)
                        .font(.system(size: iconSize, weight: .medium))
                        .frame(height: Self.iconHeight * min(1, d / 400))
                        // An overlay, so that the icon and the name stay where they are without it.
                        .overlay(alignment: mark?.trailing == false ? .leading : .trailing) {
                            if let mark {
                                DialMark(symbol: "checkmark", size: mark.size, fill: ink.onActive, sign: ink.activeCheck)
                                    .offset(x: (mark.trailing ? 1 : -1) * (mark.size + Self.markGap))
                                    .accessibilityHidden(true)
                            }
                        }
                    DialLabelText(label: name.label)
                }
                .foregroundStyle(foreground.color)
                .position(x: d * (0.5 + Self.labelRadius * x) + name.shift, y: d * (0.5 + Self.labelRadius * y))
            }.contentShape(slice)
        }
        .accessibilityLabel(mode.sectorLabel(name: item.project.name, isActive: active))
        .accessibilityValue(mode.sectorValue(isActive: active, isHot: hot, countLabel: item.countLabel))
        .disabled(!enabled)
        .accessibilityAddTraits(hot ? .isSelected : [])
        .buttonStyle(SectorButtonStyle())
        .zIndex(hot ? 1 : 0)
        .focusable(false)
    }
}

extension ZoneLayout {
    var label: String {
        switch self {
        case .focus: "30 / 40 / 30"
        case .halves: "Halvor"
        case .thirds: "Tredjedelar"
        }
    }
}

import AppKit
import RepriseCore
import SwiftUI

/// The area between two radii and two angles with rounded corners, in the ring's coordinates.
private struct Wedge: Shape {
    let centre: CGPoint
    let inner: CGFloat
    let outer: CGFloat
    let angles: ClosedRange<CGFloat>
    /// The margin to the area's edges, equal on all sides.
    var inset: CGFloat = 0
    let corner: CGFloat

    func path(in rect: CGRect) -> Path {
        let core = inset + corner, low = inner + core, high = outer - core
        guard high > low, low > 0 else { return Path() }
        // The sides are parallel to the area's own, so the margin is the same all the way out.
        func angle(_ edge: CGFloat, _ radius: CGFloat, _ sign: CGFloat) -> Angle {
            .radians(edge + sign * asin(min(1, core / radius)))
        }
        var path = Path()
        path.addArc(center: centre, radius: high, startAngle: angle(angles.lowerBound, high, 1),
                    endAngle: angle(angles.upperBound, high, -1), clockwise: false)
        path.addArc(center: centre, radius: low, startAngle: angle(angles.upperBound, low, -1),
                    endAngle: angle(angles.lowerBound, low, 1), clockwise: true)
        path.closeSubpath()
        return path.union(path.strokedPath(StrokeStyle(lineWidth: 2 * corner, lineJoin: .round)))
    }
}

/// All rows of a fan as one surface just outside the ring.
private struct FanPlate: Shape {
    let fan: DialFan
    let diameter: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let first = fan.rows.first, let last = fan.rows.last else { return Path() }
        return Wedge(centre: CGPoint(x: diameter / 2, y: diameter / 2), inner: first.inner - 3, outer: last.outer,
                     angles: (fan.direction - fan.half)...(fan.direction + fan.half), corner: 16).path(in: rect)
    }
}

/// The highlighted workspace's apps. Uses the ring's coordinates and draws outside its own frame.
struct DialFanView: View {
    let item: DialItem
    let fan: DialFan
    let diameter: CGFloat
    /// The highlighted app.
    let window: Int?
    /// False when the apps cannot be chosen.
    let choosable: Bool
    let ink: DialPalette
    /// The icons can be chosen from the first frame. The movement is decoration.
    var animates = false
    /// The app being dragged out of the fan.
    var lifted: Int?
    /// Other workspaces for VoiceOver, and what to do there. Empty when links cannot be changed here.
    var workspaces: [DialItem] = []
    var change: (DialChange) -> Void = { _ in }
    let select: (Int) -> Void

    @State private var spread: CGFloat = 1

    /// Shortened like the workspaces, with the window number kept whole.
    static func labels(_ windows: [DialWindow]) -> [String] {
        let apps = windows.reduce(into: [String]()) { if !$0.contains($1.app) { $0.append($1.app) } }
        let short = Dictionary(zip(apps, SectorName.labels(apps)), uniquingKeysWith: { first, _ in first })
        return windows.map { (short[$0.app] ?? $0.app) + ($0.number.map { " \($0)" } ?? "") }
    }

    static func fit(_ name: String, short: String, in room: CGSize) -> DialLabel {
        DialText.fit(name, short: short, widths: [room.width, room.width], size: 14, least: 12)
    }

    var body: some View {
        let labels = Self.labels(item.windows)
        ZStack(alignment: .topLeading) {
            FanPlate(fan: fan, diameter: diameter).fill(ink.base.color)
            FanPlate(fan: fan, diameter: diameter)
                .stroke(ink.stroke.color, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
            ForEach(item.windows.indices, id: \.self) { index in
                app(index, label: item.windows[index].name, short: labels[index]).zIndex(index == window ? 1 : 0)
            }
        }
        .frame(width: diameter, height: diameter, alignment: .topLeading)
        .foregroundStyle(ink.paper.color)
        .onAppear {
            guard animates else { return }
            spread = 0
            withAnimation(.spring(duration: 0.24, bounce: 0.25)) { spread = 1 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Appar i \(item.project.name)")
    }

    @ViewBuilder
    private func app(_ index: Int, label: String, short: String) -> some View {
        if let row = fan.row(of: index), let angles = fan.angles(of: index), let point = fan.position(of: index) {
            let value = item.windows[index], hot = index == window
            let centre = CGPoint(x: diameter / 2, y: diameter / 2)
            let wedge = Wedge(centre: centre, inner: row.inner, outer: row.outer, angles: angles, corner: 1)
            // Upright like the icon and its name, which it always holds, also where the fan points sideways.
            let card = RoundedRectangle(cornerRadius: fan.name == nil ? fan.icon * 0.27 : 20, style: .continuous)
            // Starts at the ring and moves out to its place.
            let start = 0.72 + 0.28 * spread
            Button { select(index) } label: {
                ZStack(alignment: .topLeading) {
                    Color.clear
                    VStack(spacing: DialFanLevel.nameGap) {
                        icon(value, hot: hot)
                        if let name = fan.name {
                            DialLabelText(label: Self.fit(label, short: short, in: name))
                                .frame(width: name.width, height: name.height, alignment: .top)
                                .foregroundStyle(hot ? ink.onCandidate.color : ink.paper.color)
                        }
                    }
                    .frame(width: fan.name.map { $0.width + 6 } ?? fan.icon + 2,
                           height: fan.name.map { fan.icon + DialFanLevel.nameGap + $0.height + 6 } ?? fan.icon + 2)
                    .background {
                        if hot {
                            card.fill(LinearGradient(colors: ink.candidateFill.map(\.color), startPoint: .topLeading,
                                                     endPoint: .bottomTrailing))
                                .overlay(card.strokeBorder(ink.paper.color, lineWidth: 2.5))
                        }
                    }
                    .position(x: centre.x + (point.x - centre.x) * start, y: centre.y + (point.y - centre.y) * start)
                    .opacity((0.35 + 0.65 * min(spread, 1)) * (index == lifted ? 0.3 : 1))
                }
                .contentShape(wedge)
            }
            // Information that cannot be chosen is still shown in full.
            .buttonStyle(SectorButtonStyle())
            .focusable(false)
            .disabled(!choosable)
            .accessibilityLabel(value.announcement(index, of: item.windows.count))
            .accessibilityAddTraits(hot ? .isSelected : [])
            .accessibilityActions {
                if !workspaces.isEmpty, value.refusal == nil {
                    Button("Koppla loss från \(item.project.name)") { change(.unlinkWindow(value, item.id)) }
                    ForEach(workspaces.filter { $0.id != item.id }) { other in
                        Button("Koppla till \(other.project.name)") { change(.linkWindow(value, other.id)) }
                    }
                }
            }
        }
    }

    private func icon(_ value: DialWindow, hot: Bool) -> some View {
        let size = fan.icon, badge = max(13, size * 0.32)
        return Group {
            if let image = value.icon {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "macwindow").resizable().scaledToFit().padding(size * 0.12)
                    .foregroundStyle(hot ? ink.onCandidate.color : ink.paper.color)
            }
        }
        .frame(width: size, height: size)
        .opacity(value.closed ? 0.4 : 1)
        .overlay(alignment: .bottomTrailing) {
            if let zone = value.zone {
                Text(verbatim: "\(zone)").font(.system(size: badge * 0.74, weight: .bold, design: DialText.design)).monospacedDigit()
                    .foregroundStyle(ink.zoneInk(zone - 1)).padding(.horizontal, 2)
                    .frame(minWidth: badge, minHeight: badge)
                    .background(ink.zoneFill(zone - 1), in: RoundedRectangle(cornerRadius: badge * 0.25))
                    .overlay(RoundedRectangle(cornerRadius: badge * 0.25).strokeBorder(ink.base.color, lineWidth: 1))
            }
        }
        .overlay(alignment: .topLeading) {
            if let number = value.number {
                Text(verbatim: "#\(number)").font(.system(size: badge * 0.66, weight: .bold, design: DialText.design)).monospacedDigit()
                    .foregroundStyle(ink.base.color).padding(.horizontal, 3).frame(minHeight: badge)
                    .background(ink.paper.color, in: Capsule())
                    .overlay(Capsule().strokeBorder(ink.base.color, lineWidth: 1))
            }
        }
        .overlay(alignment: .topTrailing) {
            if value.closed || value.pinned {
                Image(systemName: value.closed ? "power" : "pin.fill").font(.system(size: badge * 0.6, weight: .heavy))
                    .foregroundStyle(ink.paper.color).frame(width: badge, height: badge)
                    .background(ink.panel.color, in: Circle())
                    .overlay(Circle().strokeBorder(ink.paper.color, lineWidth: 1))
            }
        }
        // Leaves room for the outline around it.
        .scaleEffect(hot && fan.name == nil ? 0.94 : 1)
    }
}

/// The row of apps with its place in the dial's view.
struct DialRow {
    let view: DialRowView
    let origin: CGPoint
}

/// The ring, the open fan and the row of open apps.
struct DialView: View {
    let ring: KransView
    var row: DialRow?
    /// The app being dragged out of a workspace's fan.
    var lifted: (workspace: Int, window: Int)?
    var change: ((DialChange) -> Void)?
    /// The ring's place in the view, with y down.
    let frame: CGRect
    var animates = false
    let selectWindow: (Int, Int) -> Void

    var body: some View {
        let state = ring.state
        ZStack(alignment: .topLeading) {
            Color.clear
            Group {
                if let open = state.open, !ring.items[open].windows.isEmpty {
                    DialFanView(item: ring.items[open], fan: state.fan(of: open), diameter: frame.width,
                                window: state.window, choosable: state.choosesWindows, ink: ring.palette,
                                animates: animates,
                                lifted: lifted?.workspace == open ? lifted?.window : nil,
                                workspaces: change == nil ? [] : ring.items,
                                change: change ?? { _ in }) { selectWindow(open, $0) }
                        .id(open)
                }
                ring.frame(width: frame.width, height: frame.height)
            }
            .offset(x: frame.minX, y: frame.minY)
            if let row { row.view.offset(x: row.origin.x, y: row.origin.y) }
        }
        .environment(\.colorScheme, ring.palette.isDark ? .dark : .light)
    }
}

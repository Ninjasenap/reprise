import AppKit
import RepriseCore
import SwiftUI

/// The area between two radii and two angles, in the ring's coordinates.
private struct Wedge: Shape {
    let centre: CGPoint
    let inner: CGFloat
    let outer: CGFloat
    let angles: ClosedRange<CGFloat>

    func path(in rect: CGRect) -> Path {
        let start = Angle.radians(angles.lowerBound), end = Angle.radians(angles.upperBound)
        var path = Path()
        path.addArc(center: centre, radius: outer, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: centre, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

/// All rows of a fan as one surface that starts at the ring.
private struct FanPlate: Shape {
    let fan: DialFan
    let diameter: CGFloat

    func path(in rect: CGRect) -> Path {
        fan.rows.enumerated().reduce(Path()) { plate, item in
            let (index, row) = item
            let wedge = Wedge(centre: CGPoint(x: diameter / 2, y: diameter / 2),
                              // Rows overlap slightly so that no seam shows.
                              inner: index == 0 ? RingGeometry.outerRadius(diameter) : row.inner - 1, outer: row.outer,
                              angles: (fan.direction - row.half)...(fan.direction + row.half)).path(in: rect)
            return plate.union(wedge)
        }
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
    let select: (Int) -> Void

    @State private var spread: CGFloat = 1

    /// Shortened like the workspaces, with the window number kept whole.
    static func labels(_ windows: [DialWindow]) -> [String] {
        let apps = windows.reduce(into: [String]()) { if !$0.contains($1.app) { $0.append($1.app) } }
        let short = Dictionary(zip(apps, SectorName.labels(apps)), uniquingKeysWith: { first, _ in first })
        return windows.map { (short[$0.app] ?? $0.app) + ($0.number.map { " \($0)" } ?? "") }
    }

    var body: some View {
        let labels = Self.labels(item.windows)
        ZStack(alignment: .topLeading) {
            FanPlate(fan: fan, diameter: diameter).fill(ink.base.color)
            FanPlate(fan: fan, diameter: diameter)
                .stroke(ink.stroke.color, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
            ForEach(item.windows.indices, id: \.self) { index in
                app(index, label: labels[index]).zIndex(index == window ? 1 : 0)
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
    private func app(_ index: Int, label: String) -> some View {
        if let row = fan.row(of: index), let angles = fan.angles(of: index), let point = fan.position(of: index) {
            let value = item.windows[index], hot = index == window
            let centre = CGPoint(x: diameter / 2, y: diameter / 2)
            let wedge = Wedge(centre: centre, inner: row.inner + 2, outer: row.outer - 2,
                              angles: (angles.lowerBound + 0.008)...(angles.upperBound - 0.008))
            // Starts at the ring and moves out to its place.
            let start = 0.72 + 0.28 * spread
            Button { select(index) } label: {
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if hot {
                        wedge.fill(LinearGradient(colors: ink.candidateFill.map(\.color), startPoint: .topLeading,
                                                  endPoint: .bottomTrailing))
                        wedge.stroke(ink.paper.color, style: StrokeStyle(lineWidth: 2.8, lineJoin: .round))
                    }
                    VStack(spacing: DialFanLevel.nameGap) {
                        icon(value, hot: hot)
                        if let name = fan.level.name {
                            Text(label).font(.system(size: 11, weight: hot ? .bold : .medium))
                                .lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle)
                                .frame(width: name.width, height: name.height)
                                .foregroundStyle(hot ? ink.onCandidate.color : ink.paper.color)
                        }
                    }
                    .position(x: centre.x + (point.x - centre.x) * start, y: centre.y + (point.y - centre.y) * start)
                    .opacity(0.35 + 0.65 * min(spread, 1))
                }
                .contentShape(wedge)
            }
            // Information that cannot be chosen is still shown in full.
            .buttonStyle(SectorButtonStyle())
            .focusable(false)
            .disabled(!choosable)
            .accessibilityLabel(value.announcement(index, of: item.windows.count))
            .accessibilityAddTraits(hot ? .isSelected : [])
        }
    }

    private func icon(_ value: DialWindow, hot: Bool) -> some View {
        let size = fan.level.icon, badge = max(13, size * 0.32)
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
                Text(verbatim: "\(zone)").font(.system(size: badge * 0.74, weight: .bold)).monospacedDigit()
                    .foregroundStyle(ink.zoneInk(zone - 1)).padding(.horizontal, 2)
                    .frame(minWidth: badge, minHeight: badge)
                    .background(ink.zoneFill(zone - 1), in: RoundedRectangle(cornerRadius: badge * 0.25))
                    .overlay(RoundedRectangle(cornerRadius: badge * 0.25).strokeBorder(ink.base.color, lineWidth: 1))
            }
        }
        .overlay(alignment: .topLeading) {
            if let number = value.number {
                Text(verbatim: "#\(number)").font(.system(size: badge * 0.66, weight: .bold)).monospacedDigit()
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
        // Selection also shows as size.
        .scaleEffect(hot ? 1.1 : 1)
    }
}

/// The ring and the open fan.
struct DialView: View {
    let ring: KransView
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
                                animates: animates) { selectWindow(open, $0) }
                        .id(open)
                }
                ring.frame(width: frame.width, height: frame.height)
            }
            .offset(x: frame.minX, y: frame.minY)
        }
        .environment(\.colorScheme, ring.palette.isDark ? .dark : .light)
    }
}

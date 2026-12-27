import RepriseCore
import SwiftUI

struct DialItem: Identifiable {
    let project: ProjectBook.Project
    let apps: [String]
    var id: UUID { project.id }
    var countLabel: String { apps.isEmpty ? "Inga fönster" : "\(apps.count) fönster" }
}

private enum Ink {
    static let base = Color(red: 0.095, green: 0.101, blue: 0.126)
    static let stroke = Color(white: 0.42)
    static let peach = Color(red: 1, green: 0.82, blue: 0.61)
    static let paper = Color(white: 0.96)
    static let quiet = Color(white: 0.79)
    static let panel = Color(red: 0.166, green: 0.18, blue: 0.216)
}

private struct Slice: Shape {
    let centre: Double
    let spread: Double
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let start = Angle.radians(centre - spread / 2 + 0.007)
        let end = Angle.radians(centre + spread / 2 - 0.007)
        var path = Path()
        path.addArc(center: c, radius: rect.width * 0.486, startAngle: start, endAngle: end, clockwise: false)
        path.addArc(center: c, radius: rect.width * 0.217, startAngle: end, endAngle: start, clockwise: true)
        path.closeSubpath()
        return path
    }
}

struct KransView: View {
    let items: [DialItem]
    let active: UUID
    let state: Krans
    let select: (Int) -> Void
    let changePage: () -> Void
    let cancel: () -> Void

    private var target: DialItem? {
        if let index = state.candidate { return items[index] }
        return items.first { $0.id == active }
    }

    var body: some View {
        GeometryReader { proxy in
            let d = proxy.size.width
            let spread = 2 * Double.pi / Double(state.indices.count)
            ZStack {
                Circle().fill(Ink.base).overlay(Circle().strokeBorder(Ink.stroke, lineWidth: 1))
                ForEach(Array(state.indices), id: \.self) { i in
                    let angle = Double(i - state.indices.lowerBound) * spread - .pi / 2
                    sector(i, angle: angle, spread: spread, diameter: d)
                }
                if let target {
                    VStack(spacing: 5) {
                        Text(target.id == active ? "AKTIV" : "BYT TILL")
                            .font(.system(size: 11, weight: .semibold)).tracking(1.45).foregroundStyle(Ink.peach)
                        Text(target.project.name)
                            .font(.system(size: 23, weight: .semibold)).multilineTextAlignment(.center)
                            .lineLimit(3).minimumScaleFactor(0.52).truncationMode(.middle)
                        Text(target.countLabel).font(.system(size: 13)).foregroundStyle(Ink.quiet)
                        if state.hasOverflow {
                            Button(action: changePage) {
                                Label("Sida \(state.page + 1) av 2", systemImage: "arrow.right.circle")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Ink.panel, in: Capsule())
                            }.buttonStyle(.plain).accessibilityLabel("Visa nästa grupp")
                        }
                    }
                    .frame(width: d * 0.335).frame(width: d * 0.405, height: d * 0.405)
                    .background(LinearGradient(colors: [Ink.panel, Ink.base], startPoint: .top, endPoint: .bottom), in: Circle())
                    .overlay(Circle().stroke(Ink.stroke, lineWidth: 1))
                    .accessibilityElement(children: .contain)
                }
            }
            .foregroundStyle(Ink.paper)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityAction(.escape, cancel)
    }

    private func sector(_ index: Int, angle: Double, spread: Double, diameter d: CGFloat) -> some View {
        let item = items[index]
        let active = item.id == active
        let hot = state.candidate == index
        let slice = Slice(centre: angle, spread: spread)
        let x = cos(angle), y = sin(angle)
        let compact = state.indices.count > 6
        let normal = [Color(red: 0.24, green: 0.26, blue: 0.31), Ink.panel]
        let highlight = [Color(red: 1, green: 0.925, blue: 0.82), Ink.peach]
        return Button { select(index) } label: {
            ZStack {
                slice.fill(LinearGradient(colors: hot ? highlight : normal,
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                slice.stroke(hot ? Ink.paper : Ink.stroke, lineWidth: hot ? 2.4 : 0.75)
                VStack(spacing: 6) {
                    Image(systemName: item.project.symbol).font(.system(size: compact ? 20 : 23))
                        .frame(height: 26)
                        .overlay {
                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(hot ? Ink.paper : Ink.base, hot ? Ink.base : Ink.peach)
                                    .font(.system(size: 18, weight: .semibold))
                                    .offset(x: x > 0.55 ? -23 : 23, y: -7)
                            }
                        }
                    Text(item.project.name).font(.system(size: compact ? 13 : 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.82).truncationMode(.middle)
                }
                .foregroundStyle(hot ? Ink.base : Ink.paper)
                .frame(width: d * (compact ? 0.184 : 0.226))
                .position(x: d * (0.5 + 0.35*x), y: d * (0.5 + 0.35*y))
            }.contentShape(slice)
        }
        .accessibilityLabel(item.project.name)
        .accessibilityValue(active ? "Aktiv arbetsyta" : hot ? "Markerad" : item.countLabel)
        .accessibilityAddTraits(hot ? .isSelected : [])
        .buttonStyle(.plain)
        .focusable(false)
    }
}

struct KompassView: View {
    let item: DialItem
    private let colors = [Color(red: 0.52, green: 0.73, blue: 1), Ink.peach, Color(red: 0.74, green: 0.7, blue: 0.94)]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("FÖRHANDSVISNING").font(.system(size: 10, weight: .semibold))
                .tracking(1.45).foregroundStyle(Ink.quiet)
            Text(item.project.name).font(.system(size: 21, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.7).truncationMode(.middle)
            GeometryReader { box in
                let zones = item.project.layout.frames(in: CGRect(origin: .zero, size: box.size))
                ForEach(zones.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 5)
                        .fill(colors[i % colors.count])
                        .overlay(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(0..<3) { line in
                                    Capsule().fill(Ink.base.opacity(0.48))
                                        .frame(width: max(6, (zones[i].width-16) * (line == 2 ? 0.64 : 1)), height: 2)
                                }
                            }.padding(6)
                        }
                        .frame(width: max(1, zones[i].width-4), height: box.size.height)
                        .position(x: zones[i].midX, y: box.size.height / 2)
                }
            }.frame(height: 55).accessibilityLabel(item.project.layout.label)
            if item.apps.isEmpty {
                Label("Inga kopplade fönster", systemImage: "macwindow").foregroundStyle(Ink.quiet)
                Text("Koppla med Hyper + W").font(.system(size: 12)).foregroundStyle(Ink.quiet)
            } else {
                ForEach(Array(item.apps.prefix(3).indices), id: \.self) { i in
                    let last = i == 2 && item.apps.count > 3
                    Label(last ? "Ytterligare \(item.apps.count - 2) fönster" : item.apps[i],
                          systemImage: last ? "square.stack" : "macwindow")
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.paper)
        .padding(18).frame(width: 248, height: 236, alignment: .topLeading)
        .background(Ink.base, in: RoundedRectangle(cornerRadius: 23))
        .overlay(RoundedRectangle(cornerRadius: 23).strokeBorder(Ink.stroke))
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

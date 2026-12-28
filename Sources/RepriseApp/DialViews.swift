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
        case .switchProject: "Byt projekt"
        case .moveWindow: "Flytta fönster"
        case .recallProject: "Granska projekt"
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
        self == .moveWindow && isActive ? "Välj målprojekt" : countLabel
    }

    func sectorLabel(name: String, isActive: Bool) -> String {
        switch self {
        case .switchProject: isActive ? name : "Byt till \(name)"
        case .moveWindow: isActive ? name : "Flytta fönstret till \(name)"
        case .recallProject: "Granska projektet \(name)"
        }
    }

    func sectorValue(isActive: Bool, isHot: Bool, countLabel: String) -> String {
        if isActive {
            return self == .moveWindow ? "Aktivt projekt, kan inte väljas" : "Aktivt projekt"
        }
        return isHot ? "Markerad" : countLabel
    }

    func announcement(name: String, isActive: Bool, countLabel: String) -> String {
        let label = sectorLabel(name: name, isActive: isActive)
        return isActive ? "\(label), aktivt projekt, \(countLabel)" : "\(label), \(countLabel)"
    }
}

/// Selection rules for a dial with an optional blocked item.
extension Krans {
    private func isOnBlocked(_ blocked: Int?) -> Bool {
        blocked != nil && candidate == blocked
    }

    mutating func step(backwards: Bool, at time: Duration, blocked: Int?) {
        step(backwards: backwards, at: time)
        if isOnBlocked(blocked) { step(backwards: backwards, at: time) }
    }

    func preview(at time: Duration, blocked: Int?) -> Int? {
        isOnBlocked(blocked) ? nil : preview(at: time)
    }

    /// A click on the blocked item is ignored and leaves the dial open.
    mutating func click(_ index: Int, blocked: Int?) -> UUID? {
        index == blocked ? nil : click(index)
    }

    /// Confirming on the blocked item ends the dial without a selection.
    mutating func confirm(blocked: Int?) -> UUID? {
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
    let apps: [String]
    var display: String? = nil
    var snapshot = false
    var template: ZoneTemplate { project.template(for: display) }
    var id: UUID { project.id }
    var countLabel: String {
        if snapshot {
            if apps.isEmpty { return "Inga kopplingar" }
            return apps.count == 1 ? "1 koppling" : "\(apps.count) kopplingar"
        }
        return apps.isEmpty ? "Inga fönster" : "\(apps.count) fönster"
    }
}

private enum Ink {
    static let base = Color(red: 0.095, green: 0.101, blue: 0.126)
    static let stroke = Color(white: 0.42)
    static let peach = Color(red: 1, green: 0.82, blue: 0.61)
    static let current = [Color(red: 0.10, green: 0.40, blue: 0.85),
                          Color(red: 0.07, green: 0.34, blue: 0.81)]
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

/// Keep the current workspace legible even when it is a disabled move destination.
private struct SectorButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.94 : 1)
    }
}

struct KransView: View {
    let items: [DialItem]
    let active: UUID
    let state: Krans
    var mode: DialMode = .switchProject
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
            let labels = SectorName.labels(items.map(\.project.name))
            ZStack {
                Circle().fill(Ink.base).overlay(Circle().strokeBorder(Ink.stroke, lineWidth: 1))
                ForEach(Array(state.indices), id: \.self) { i in
                    let angle = Double(i - state.indices.lowerBound) * spread - .pi / 2
                    sector(i, label: labels[i], angle: angle, spread: spread, diameter: d)
                }
                if let target {
                    VStack(spacing: 5) {
                        Text(mode.hubLabel(isActive: target.id == active))
                            .font(.system(size: 11, weight: .semibold)).tracking(1.45).foregroundStyle(Ink.peach)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(target.project.name)
                            .font(.system(size: 23, weight: .semibold)).multilineTextAlignment(.center)
                            .lineLimit(3).minimumScaleFactor(0.52).truncationMode(.middle)
                        Text(mode.hubDetail(isActive: target.id == active, countLabel: target.countLabel))
                            .font(.system(size: 13)).foregroundStyle(Ink.quiet)
                            .lineLimit(1).minimumScaleFactor(0.8)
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
        .contrast(items.first { $0.id == active }?.project.options.highContrast == true ? 1.65 : 1)
        .accessibilityAction(.escape, cancel)
    }

    private func sector(_ index: Int, label: String, angle: Double, spread: Double, diameter d: CGFloat) -> some View {
        let item = items[index]
        let active = item.id == active
        let enabled = mode.allows(item.id, active: self.active)
        let hot = enabled && state.candidate == index
        let slice = Slice(centre: angle, spread: spread)
        let x = cos(angle), y = sin(angle)
        let compact = state.indices.count > 6
        let normal = [Color(red: 0.24, green: 0.26, blue: 0.31), Ink.panel]
        let highlight = [Color(red: 1, green: 0.925, blue: 0.82), Ink.peach]
        let fill = active ? Ink.current : (hot ? highlight : normal)
        return Button { select(index) } label: {
            ZStack {
                slice.fill(LinearGradient(colors: fill,
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                slice.stroke(hot ? Ink.paper : Ink.stroke, lineWidth: hot ? 2.8 : 0.75)
                VStack(spacing: 6) {
                    Image(systemName: item.project.symbol).font(.system(size: compact ? 20 : 23))
                        .frame(height: 26)
                        .overlay {
                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(Ink.base, Ink.paper)
                                    .font(.system(size: 18, weight: .semibold))
                                    .offset(x: x > 0.55 ? -23 : 23, y: -7)
                            }
                        }
                    Text(label).font(.system(size: compact ? 13 : 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.82).truncationMode(.middle)
                }
                .foregroundStyle(hot && !active ? Ink.base : Ink.paper)
                .frame(width: d * (compact ? 0.184 : 0.226))
                .position(x: d * (0.5 + 0.35*x), y: d * (0.5 + 0.35*y))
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

struct KompassView: View {
    let item: DialItem
    var mode: DialMode = .switchProject
    var allowsRecall = false
    private let colors = [Color(red: 0.52, green: 0.73, blue: 1), Ink.peach, Color(red: 0.74, green: 0.7, blue: 0.94)]

    /// The controller supplies availability for this invocation, including held and busy state.
    var recallHint: String? {
        mode == .switchProject && allowsRecall ? "R · Granska projekt" : nil
    }

    private var zoneDiagram: some View {
        GeometryReader { box in
            let zones = item.template.frames(in: CGRect(origin: .zero, size: box.size))
            let narrowest = zones.map(\.width).min() ?? 0
            let compact = item.template.rows > 1 || narrowest < 28
            let gap: CGFloat = compact ? 3 : 4
            ForEach(zones.indices, id: \.self) { i in
                let zone = zones[i]
                RoundedRectangle(cornerRadius: compact ? 4 : 6)
                    .fill(colors[i % colors.count].gradient)
                    .overlay {
                        HStack(spacing: 4) {
                            Text(verbatim: "\(i + 1)")
                                .font(.system(size: compact ? 12 : 17, weight: .bold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(Ink.base)
                            if zone.width >= 54 {
                                Text(share(for: i))
                                    .font(.system(size: 10, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Ink.base.opacity(0.9))
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(width: max(1, zone.width - gap), height: max(1, zone.height - gap))
                    // Zone frames use macOS coordinates, so flip y to keep the top row on top.
                    .position(x: zone.midX, y: box.size.height - zone.midY)
            }
        }
        .frame(height: 55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(zoneDescription)
        .accessibilityAddTraits(.isImage)
    }

    private func share(for index: Int) -> String {
        let template = item.template
        return template.presetLayout == .thirds ? "⅓" : "\(template.widths[index % template.widths.count]) %"
    }

    /// The top row comes first, matching the layout and keyboard picker.
    var zoneDescription: String {
        let template = item.template
        let columns = template.widths.count
        let rows = template.rows == 1
            ? "1 rad med zon 1 till \(columns)"
            : "2 rader. Överst zon 1 till \(columns), nederst zon \(columns + 1) till \(columns * 2)"
        let widths = template.presetLayout == .thirds
            ? "Tre lika breda kolumner"
            : template.widths.map { "\($0) procent" }.joined(separator: ", ")
        return "\(template.name). \(rows). \(widths)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(mode.actionName.uppercased()).tracking(0.6)
                if let recallHint {
                    Spacer(minLength: 0)
                    Text(recallHint)
                        .accessibilityLabel("Tryck R för att granska projektet")
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(Ink.quiet)
            Text(item.project.name).font(.system(size: 21, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.7).truncationMode(.middle)
            zoneDiagram
            if item.apps.isEmpty {
                Label("Inga kopplade fönster", systemImage: "macwindow").foregroundStyle(Ink.quiet)
                if mode == .switchProject {
                    Text("Menyn · Koppla eller lossa fönster")
                        .font(.system(size: 12)).foregroundStyle(Ink.quiet)
                        .lineLimit(1).minimumScaleFactor(0.9)
                }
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

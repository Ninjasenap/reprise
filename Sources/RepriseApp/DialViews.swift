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
        mode == .switchProject && allowsRecall && state.candidate != nil && window == nil ? "R · Granska projekt" : nil
    }

    private var target: DialItem? {
        if let index = state.candidate { return items[index] }
        return items.first { $0.id == active }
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
                    VStack(spacing: 5) {
                        Text(window == nil ? mode.hubLabel(isActive: target.id == active) : target.project.name)
                            .font(.system(size: 11, weight: .semibold)).tracking(window == nil ? 1.45 : 0)
                            .foregroundStyle(ink.accent.color)
                            .lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle)
                        Text(window?.value.name ?? target.project.name)
                            .font(.system(size: 23, weight: .semibold)).multilineTextAlignment(.center)
                            .lineLimit(3).minimumScaleFactor(0.52).truncationMode(.middle)
                        Text(window?.value.detail
                            ?? mode.hubDetail(isActive: target.id == active, countLabel: target.countLabel))
                            .font(.system(size: 13)).foregroundStyle(ink.quiet.color)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        if let recallHint {
                            Text(recallHint).font(.system(size: 11, weight: .medium)).foregroundStyle(ink.quiet.color)
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .accessibilityLabel("Tryck R för att granska projektet")
                        }
                        if state.hasOverflow {
                            Button(action: changePage) {
                                Label("Sida \(state.page + 1) av 2", systemImage: "arrow.right.circle")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(ink.panel.color, in: Capsule())
                            }.buttonStyle(.plain).accessibilityLabel("Visa nästa grupp")
                        }
                    }
                    .frame(width: d * 0.335).frame(width: d * 0.405, height: d * 0.405)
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
        return Button { select(index) } label: {
            ZStack {
                slice.fill(LinearGradient(colors: fill.map(\.color),
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                slice.stroke(hot ? ink.paper.color : ink.stroke.color, lineWidth: hot ? 2.8 : 0.75)
                VStack(spacing: 6) {
                    Image(systemName: item.project.symbol).font(.system(size: compact ? 20 : 23))
                        .frame(height: 26)
                        .overlay {
                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(ink.activeCheck.color, ink.onActive.color)
                                    .font(.system(size: 18, weight: .semibold))
                                    .offset(x: x > 0.55 ? -23 : 23, y: -7)
                            }
                        }
                    Text(label).font(.system(size: compact ? 13 : 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.82).truncationMode(.middle)
                }
                .foregroundStyle(foreground.color)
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

extension ZoneLayout {
    var label: String {
        switch self {
        case .focus: "30 / 40 / 30"
        case .halves: "Halvor"
        case .thirds: "Tredjedelar"
        }
    }
}

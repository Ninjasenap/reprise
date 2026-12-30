import AppKit
import RepriseCore
import SwiftUI

/// The open apps above the dial.
struct DialRowView: View {
    let apps: [DialApp]
    let row: AppRow
    /// The highlighted app, and the one being dragged.
    let hot: Int?
    let lifted: Int?
    /// The workspace that the marks and the line below refer to.
    let target: DialItem
    /// The latest result. Takes the place of the highlighted app's name.
    let message: String?
    let ink: DialPalette
    let workspaces: [DialItem]
    let open: (Int) -> Void
    let change: (DialChange) -> Void

    private var line: String {
        message ?? hot.map { apps[$0].caption(in: target) } ?? "Öppna appar · dra till en arbetsyta"
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.base.color)
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ink.stroke.color, lineWidth: 1)
            ForEach(apps.indices, id: \.self) { app($0) }
            Text(verbatim: line)
                .font(.system(size: 13, weight: hot == nil && message == nil ? .medium : .semibold, design: DialText.design))
                .foregroundStyle(hot == nil && message == nil ? ink.quiet.color : ink.paper.color)
                .lineLimit(1).minimumScaleFactor(0.75).truncationMode(.middle)
                .frame(width: row.size.width - 24, height: AppRow.caption)
                .offset(x: 12, y: row.size.height - AppRow.caption - 4)
        }
        .frame(width: row.size.width, height: row.size.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Öppna appar")
    }

    private func app(_ index: Int) -> some View {
        let value = apps[index], frame = row.frame(of: index), isHot = index == hot
        let card = RoundedRectangle(cornerRadius: row.icon * 0.27, style: .continuous)
        return Button { open(index) } label: {
            icon(value)
                .frame(width: row.icon + 8, height: row.icon + 8)
                .background {
                    if isHot {
                        card.fill(LinearGradient(colors: ink.candidateFill.map(\.color), startPoint: .topLeading,
                                                 endPoint: .bottomTrailing))
                            .overlay(card.strokeBorder(ink.paper.color, lineWidth: 2.5))
                    }
                }
                .opacity(index == lifted ? 0.3 : 1)
                .frame(width: frame.width, height: frame.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(SectorButtonStyle())
        .focusable(false)
        .help(value.name)
        .accessibilityLabel(value.announcement(index, of: apps.count, in: target))
        .accessibilityAddTraits(isHot ? .isSelected : [])
        .accessibilityActions {
            if value.refusal == nil {
                ForEach(workspaces) { item in
                    if value.isLinked(to: item) {
                        Button("Koppla loss från \(item.project.name)") { change(.unlinkApp(value, item.id)) }
                    } else {
                        Button("Koppla till \(item.project.name)") { change(.linkApp(value, item.id)) }
                    }
                }
            }
        }
        .offset(x: frame.minX, y: frame.minY)
    }

    private func icon(_ value: DialApp) -> some View {
        let badge = max(14, row.icon * 0.38)
        return Group {
            if let image = value.icon { Image(nsImage: image).resizable().interpolation(.high) }
            else {
                Image(systemName: "macwindow").resizable().scaledToFit().padding(row.icon * 0.12)
                    .foregroundStyle(ink.paper.color)
            }
        }
        .frame(width: row.icon, height: row.icon)
        .opacity(value.dimmed ? 0.4 : 1)
        .overlay(alignment: .bottomTrailing) {
            if value.isLinked(to: target) { mark("checkmark", badge, fill: ink.paper, sign: ink.base) }
        }
        .overlay(alignment: .topTrailing) {
            if let refusal = value.refusal { mark(refusal.symbol, badge, fill: ink.panel, sign: ink.paper) }
        }
    }

    private func mark(_ symbol: String, _ size: CGFloat, fill: ThemeColor, sign: ThemeColor) -> some View {
        DialMark(symbol: symbol, size: size, fill: fill, sign: sign)
    }
}

/// A round mark on or beside an icon: a heavy symbol on a disc with an outline. It reads by its shape, and the two
/// colours only have to differ in lightness.
struct DialMark: View {
    let symbol: String
    let size: CGFloat
    let fill: ThemeColor
    let sign: ThemeColor

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.6, weight: .heavy)).foregroundStyle(sign.color)
            .frame(width: size, height: size).background(fill.color, in: Circle())
            .overlay(Circle().strokeBorder(sign.color, lineWidth: 1))
    }
}

/// The app under the pointer during a drag, with what letting go would do.
struct DialGhostView: View {
    static let size = CGSize(width: 330, height: 58)
    static let textSize: CGFloat = 13
    private static let icon: CGFloat = 44
    private static let symbolWidth: CGFloat = 16
    private static let gap: (icon: CGFloat, symbol: CGFloat) = (8, 6)
    private static let padding: (edge: CGFloat, label: CGSize) = (4, CGSize(width: 10, height: 6))
    /// How wide the words may be: what the panel has left beside the icon and the symbol.
    static let room = size.width - 2 * padding.edge - icon - gap.icon - 2 * padding.label.width - symbolWidth - gap.symbol

    let icon: NSImage?
    let text: String
    let symbol: String
    let ink: DialPalette

    /// The words on one line, or on two when one cannot hold them. A hint is never cut in its middle, since the
    /// middle is where it names the workspace or the reason. Lines are divided between words in the full size, then
    /// slightly smaller. Only a single word that is too long for a line is divided or shortened, as in the dial.
    @MainActor
    static func label(_ text: String) -> DialLabel {
        let least = textSize - DialText.near
        for size in stride(from: textSize, through: least, by: -0.5) {
            let font = DialText.font(size)
            if DialText.width(text, font) <= room { return DialLabel(lines: [text], size: size, whole: true) }
            let halves = DialText.breaks(text, hyphens: false).filter { !$0.0.hasSuffix("-") }
                .map { (lines: [$0.0, $0.1], width: max(DialText.width($0.0, font), DialText.width($0.1, font))) }
            // The lines should be about as long.
            if let best = halves.filter({ $0.width <= room }).min(by: { $0.width < $1.width }) {
                return DialLabel(lines: best.lines, size: size, whole: true)
            }
        }
        return DialText.fit(text, widths: [room, room], size: textSize, least: least)
    }

    var body: some View {
        let label = Self.label(text)
        let shape = RoundedRectangle(cornerRadius: DialText.lineHeight(Self.textSize) / 2 + Self.padding.label.height)
        HStack(spacing: Self.gap.icon) {
            Group {
                if let icon { Image(nsImage: icon).resizable().interpolation(.high) }
                else { Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(ink.paper.color) }
            }
            .frame(width: Self.icon, height: Self.icon)
            HStack(spacing: Self.gap.symbol) {
                Image(systemName: symbol).font(.system(size: Self.textSize, weight: .semibold))
                    .frame(width: Self.symbolWidth)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(label.lines.indices, id: \.self) { index in
                        Text(verbatim: label.lines[index]).fixedSize().frame(height: DialText.lineHeight(label.size))
                    }
                }
                .font(.system(size: label.size, weight: .semibold, design: DialText.design))
            }
            .foregroundStyle(ink.paper.color)
            .padding(.horizontal, Self.padding.label.width).padding(.vertical, Self.padding.label.height)
            .background(ink.base.color, in: shape)
            .overlay(shape.strokeBorder(ink.paper.color, lineWidth: 1.5))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.padding.edge)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// Follows the pointer above the dial. Never takes a press or focus.
@MainActor
final class DialGhost {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                                defer: true)
    private var shown = ""

    init() {
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
    }

    /// The icon is centred at the pointer. Near the right edge the label is moved in from it.
    static func origin(at point: CGPoint, in screen: CGRect?) -> CGPoint {
        let size = DialGhostView.size
        let x = point.x - 26
        return CGPoint(x: screen.map { max($0.minX, min(x, $0.maxX - size.width)) } ?? x, y: point.y - size.height / 2)
    }

    func show(_ view: DialGhostView, at point: CGPoint) {
        let screen = NSScreen.screens.first { $0.frame.contains(point) }?.frame
        panel.setFrame(CGRect(origin: Self.origin(at: point, in: screen), size: DialGhostView.size), display: false)
        let key = view.text + view.symbol
        if key != shown || panel.contentView == nil {
            shown = key
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            panel.contentView = host
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        panel.orderOut(nil)
        panel.contentView = nil
        shown = ""
    }
}

import CoreGraphics

/// The open apps in one or two rows above the dial. Every app is always shown: the icons shrink first, then the rows
/// become wider, and only then does a third row appear. Coordinates start at the row's upper left corner with y down.
public struct AppRow: Equatable, Sendable {
    static let icons: [CGFloat] = [44, 40, 36, 32, 28, 24]
    /// One row is preferred down to this size, since a second one makes the ring smaller on a low screen.
    static let clear: CGFloat = 32
    static let gap: CGFloat = 12
    static let padding: CGFloat = 10
    /// One line below the icons for the highlighted app's name.
    public static let caption: CGFloat = 26
    /// The width of the row before the smallest icons need more.
    static let preferred: CGFloat = 640
    /// Room for the line below, however few the apps are.
    static let narrowest: CGFloat = 340

    public let count: Int
    public let icon: CGFloat
    public let columns: Int
    public let size: CGSize
    public var rows: Int { (count + columns - 1) / columns }
    private var cell: CGFloat { icon + Self.gap }

    /// `height` is what the dial leaves. Nil without apps, or without room for all of them.
    public init?(count: Int, available: CGFloat, height: CGFloat = .greatestFiniteMagnitude) {
        guard count > 0, available >= Self.narrowest else { return nil }
        func rows(_ icon: CGFloat, _ width: CGFloat) -> Int {
            let line = max(1, Int((width - 2 * Self.padding) / (icon + Self.gap)))
            return (count + line - 1) / line
        }
        func tall(_ rows: Int, _ icon: CGFloat) -> CGFloat {
            CGFloat(rows) * (icon + Self.gap) + 2 * Self.padding + Self.caption
        }
        func fits(_ icon: CGFloat, _ width: CGFloat, within limit: Int) -> Bool {
            rows(icon, width) <= limit && tall(rows(icon, width), icon) <= height
        }
        let width = min(available, Self.preferred), least = Self.icons[Self.icons.count - 1]
        var icon = least, room = width
        if let one = Self.icons.first(where: { $0 >= Self.clear && fits($0, width, within: 1) })
            ?? Self.icons.first(where: { fits($0, width, within: 2) }) {
            icon = one
        } else {
            while !fits(icon, room, within: 2), room < available { room = min(available, room + icon + Self.gap) }
        }
        let lines = rows(icon, room)
        guard tall(lines, icon) <= height else { return nil }
        self.count = count
        self.icon = icon
        columns = (count + lines - 1) / lines
        size = CGSize(width: max(Self.narrowest, CGFloat(columns) * (icon + Self.gap) + 2 * Self.padding),
                      height: tall(lines, icon))
    }

    /// The app's whole target. The icon is in its middle.
    public func frame(of index: Int) -> CGRect {
        let line = index / columns, first = line * columns, number = min(columns, count - first)
        let start = (size.width - CGFloat(number) * cell) / 2
        return CGRect(x: start + CGFloat(index - first) * cell, y: Self.padding + CGFloat(line) * cell,
                      width: cell, height: cell)
    }

    public func hit(_ point: CGPoint) -> Int? { (0..<count).first { frame(of: $0).contains(point) } }
}

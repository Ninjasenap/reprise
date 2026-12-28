import CoreGraphics
import Foundation

/// A named percentage grid. Display order starts at the top left in AppKit coordinates.
public struct ZoneTemplate: Codable, Equatable, Sendable {
    public enum Failure: Error, Equatable { case invalidName, invalidWidths, invalidRows, invalidPreset }
    public static let columnRange = 2...6
    public static let rowRange = 1...2
    public static let minimumWidth = 10
    public static let maximumNameLength = 32
    public static let maximumNameBytes = 128

    public let name: String
    public let widths: [Int]
    public let rows: Int
    public let presetLayout: ZoneLayout?

    public init(name: String, widths: [Int], rows: Int) throws {
        let label = name.trimmingCharacters(in: .whitespaces.subtracting(.controlCharacters))
        guard label.utf8.count <= Self.maximumNameBytes, label.count <= Self.maximumNameLength,
              label.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              label.unicodeScalars.contains(where: {
                  !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint
                      && !CharacterSet.nonBaseCharacters.contains($0)
              }),
              label.unicodeScalars.allSatisfy({
                  !$0.properties.isDefaultIgnorableCodePoint || $0.properties.isVariationSelector
              }) else { throw Failure.invalidName }
        guard Self.validWidths(widths) else { throw Failure.invalidWidths }
        guard Self.rowRange.contains(rows) else { throw Failure.invalidRows }
        self.name = label
        self.widths = widths
        self.rows = rows
        presetLayout = nil
    }

    /// Parses "26/37/37" or "26,37,37". Only ASCII spaces next to a delimiter are ignored.
    public static func parseWidths(_ raw: String) -> [Int]? {
        // Bytes keep Unicode digits and combining marks from passing as ASCII.
        let bytes = raw.utf8
        let space = UInt8(ascii: " ")
        let slash = UInt8(ascii: "/")
        let comma = UInt8(ascii: ",")
        let zero = UInt8(ascii: "0")
        guard bytes.first != space, bytes.last != space,
              bytes.contains(slash) != bytes.contains(comma) else { return nil }
        let separator = bytes.contains(slash) ? slash : comma
        var widths: [Int] = []
        for part in bytes.split(separator: separator, maxSplits: columnRange.upperBound, omittingEmptySubsequences: false) {
            let body = part.drop(while: { $0 == space })
            let digits = body.prefix(while: { (zero...(zero + 9)).contains($0) })
            // Three digits cover every valid percentage and rule out overflow.
            guard (1...3).contains(digits.count), digits.first != zero,
                  body.dropFirst(digits.count).allSatisfy({ $0 == space }) else { return nil }
            widths.append(digits.reduce(0) { $0 * 10 + Int($1 - zero) })
        }
        return validWidths(widths) ? widths : nil
    }

    private static func validWidths(_ widths: [Int]) -> Bool {
        columnRange.contains(widths.count)
            && widths.allSatisfy { (minimumWidth...100).contains($0) }
            && widths.reduce(0, +) == 100
    }

    private init(_ layout: ZoneLayout) {
        rows = 1
        presetLayout = layout
        switch layout {
        case .focus: (name, widths) = ("30 / 40 / 30", [30, 40, 30])
        case .halves: (name, widths) = ("Halvor", [50, 50])
        case .thirds: (name, widths) = ("Tredjedelar", [33, 34, 33])
        }
    }

    public static func preset(_ layout: ZoneLayout) -> ZoneTemplate { ZoneTemplate(layout) }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let checked = try Self(name: values.decode(String.self, forKey: .name),
                               widths: values.decode([Int].self, forKey: .widths),
                               rows: values.decode(Int.self, forKey: .rows))
        if let source = try values.decodeIfPresent(ZoneLayout.self, forKey: .presetLayout) {
            let preset = Self.preset(source)
            guard checked.name == preset.name, checked.widths == preset.widths, checked.rows == preset.rows
            else { throw Failure.invalidPreset }
            self = preset
        } else {
            self = checked
        }
    }

    public func frames(in frame: CGRect) -> [CGRect] {
        guard !frame.isInfinite, !frame.isEmpty, frame.size.width >= CGFloat(widths.count),
              frame.size.height > 0,
              [frame.minX, frame.maxX, frame.minY, frame.maxY].allSatisfy(\.isFinite) else { return [] }
        // Percentages are only a display approximation for the built-in thirds.
        // Round shared offsets once, before translating to the display origin.
        var edges = [frame.minX]
        var total = 0
        for (index, width) in widths.dropLast().enumerated() {
            total += width
            let fraction = presetLayout == .thirds ? CGFloat(index + 1) / 3 : CGFloat(total) / 100
            edges.append(frame.minX + (fraction * frame.width).rounded())
        }
        edges.append(frame.maxX)
        let columns = zip(edges, edges.dropFirst())
        guard columns.allSatisfy({ $0 < $1 }) else { return [] }
        let levels = rows == 1 ? [frame.maxY, frame.minY] : [frame.maxY, frame.midY, frame.minY]
        let bands = zip(levels, levels.dropFirst())
        guard bands.allSatisfy({ $0 > $1 }) else { return [] }
        return bands.flatMap { upper, lower in
            columns.map { left, right in CGRect(x: left, y: lower, width: right - left, height: upper - lower) }
        }
    }

    /// The right and upper cells own a shared edge. The outer maximum edges are excluded.
    public func target(at point: CGPoint, in frame: CGRect) -> CGRect? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return frames(in: frame).first { $0.contains(point) }
    }
}

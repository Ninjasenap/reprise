import CoreGraphics
import Foundation
import Testing
@testable import RepriseCore

struct DialFanTests {
    private static let counts = [1, 3, 5, 6, 7, 8, 9, 14, 15, 20, 30, 40]

    private func fans(_ count: Int) -> [DialFan] {
        [300, 392, 440].flatMap { diameter in
            (1...8).flatMap { sectors in
                (0..<sectors).map { DialFan(count: count, diameter: diameter, sector: $0, sectors: sectors) }
            }
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    @Test func theTableIsInOrder() {
        let levels = DialFanLevel.all
        #expect(levels.map(\.maximum) == levels.map(\.maximum).sorted() && levels.last?.maximum == .max)
        #expect(levels.map(\.icon) == levels.map(\.icon).sorted(by: >))
        #expect(levels[0].name != nil && levels.dropFirst().allSatisfy { $0.name == nil })
        #expect(DialFanLevel.arc < .pi)
        #expect(levels.allSatisfy { $0.least >= 36 && $0.least <= $0.spacing })
        #expect(levels.allSatisfy { DialFanLevel.depth / CGFloat($0.rows) >= 36 })
        #expect(DialFan(count: 6, diameter: 440, sector: 0, sectors: 6).name == levels[0].name)
        for (index, level) in levels.enumerated().dropLast() {
            #expect(DialFanLevel.level(for: level.maximum) == level)
            #expect(DialFanLevel.level(for: level.maximum + 1) == levels[index + 1])
        }
    }

    @Test(arguments: counts) func everyWindowHasItsOwnTargetWithinTheLimit(count: Int) throws {
        for fan in fans(count) {
            // Only an extreme number on a small ring needs a fourth row and smaller targets.
            let least: CGFloat = count > 30 ? 28 : 36
            #expect(2 * fan.half <= DialFanLevel.arc + 0.0001)
            #expect(fan.rows.map(\.count).reduce(0, +) == count)
            #expect(fan.rows.count <= DialFanLevel.level(for: count).rows || least < 36 || fan.name == nil)
            let points = try (0..<count).map { try #require(fan.position(of: $0)) }
            for (index, point) in points.enumerated() {
                #expect(fan.hit(point) == .icon(index))
                let row = try #require(fan.row(of: index))
                #expect(row.step * row.radius >= least - 0.01 && row.outer - row.inner >= least)
                for other in points[..<index] { #expect(distance(point, other) >= least - 1) }
                #expect(fan.bounds.contains(point))
            }
            // Rows follow each other without a gap.
            for (row, next) in zip(fan.rows, fan.rows.dropFirst()) { #expect(abs(row.outer - next.inner) < 0.001) }
        }
    }

    /// Only the angle and the size of the icons change with the number of windows.
    @Test(arguments: [300, 392, 440]) func theRadiiAreTheSameForEveryNumber(diameter: CGFloat) throws {
        for sector in 0..<6 {
            let fans = (1...40).map { DialFan(count: $0, diameter: diameter, sector: sector, sectors: 6) }
            for fan in fans {
                let first = try #require(fan.rows.first), last = try #require(fan.rows.last)
                #expect(abs(first.inner - RingGeometry.outerRadius(diameter) - DialFanLevel.gap) < 0.001)
                #expect(abs(last.outer - first.inner - DialFanLevel.depth) < 0.001)
                // The rows are equally wide, so the fan is one even surface.
                #expect(fan.rows.allSatisfy { abs($0.half - fan.half) < 0.0001 })
            }
        }
    }

    @Test func fewIconsGiveANarrowFan() {
        for range in [1...6, 7...14, 15...40] {
            let halves = range.map { DialFan(count: $0, diameter: 440, sector: 0, sectors: 4).half }
            #expect(halves.last! > 1.2 * halves[0])
        }
        #expect(DialFan(count: 1, diameter: 440, sector: 0, sectors: 4).half < .pi / 8)
    }

    @Test func namesAreShownForUpToSixOnTheOrdinaryRing() {
        for sectors in 1...8 {
            for sector in 0..<sectors {
                for count in 1...6 {
                    #expect(DialFan(count: count, diameter: 440, sector: sector, sectors: sectors).name != nil)
                }
            }
        }
        // A small ring drops the names rather than letting them collide.
        let small = DialFan(count: 6, diameter: 300, sector: 1, sectors: 6)
        #expect(small.name == nil && small.rows.count == 2)
    }

    /// The icon and its name, wherever the fan points.
    @Test func namesNeverOverlap() throws {
        for count in 1...DialFanLevel.all[0].maximum {
            for fan in fans(count) {
                guard let name = fan.name else { continue }
                let inner = fan.rows[0].inner - DialFanLevel.gap
                let centre = CGPoint(x: inner / 0.98, y: inner / 0.98)
                let icon = fan.icon
                let blocks = try (0..<count).map { index -> [CGRect] in
                    let p = try #require(fan.position(of: index))
                    // As drawn: the icon, a gap and the name, centred together.
                    let gap = DialFanLevel.nameGap, top = p.y - (icon + gap + name.height) / 2
                    let margin = DialFanLevel.iconMargin
                    return [CGRect(x: p.x - icon / 2, y: top, width: icon, height: icon)
                        .insetBy(dx: margin, dy: margin),
                            CGRect(x: p.x - name.width / 2, y: top + icon + gap, width: name.width,
                                   height: name.height)]
                }
                // Nothing reaches outside the fan.
                for corner in blocks.joined().flatMap({ box in
                    [box.minX, box.maxX].flatMap { x in [box.minY, box.maxY].map { CGPoint(x: x, y: $0) } }
                }) {
                    let radius = distance(corner, centre), row = fan.rows[0]
                    let angle = atan2(corner.y - centre.y, corner.x - centre.x) - fan.direction
                    #expect(radius >= row.inner - 1 && radius <= row.outer + 1)
                    #expect(radius * sin(row.half - abs(remainder(angle, 2 * .pi))) >= -1)
                }
                for (index, block) in blocks.enumerated() {
                    for other in blocks[..<index] {
                        for (a, b) in block.flatMap({ a in other.map { (a, $0) } }) {
                            let shared = a.intersection(b)
                            #expect(shared.isNull || min(shared.width, shared.height) < 0.5,
                                    "\(count) windows, direction \(fan.direction)")
                        }
                    }
                }
            }
        }
    }

    @Test(arguments: counts) func aimingBetweenTwoChoosesTheNearest(count: Int) throws {
        let fan = DialFan(count: count, diameter: 392, sector: 1, sectors: 4)
        for row in fan.rows where row.count > 1 {
            let a = try #require(fan.position(of: row.first)), b = try #require(fan.position(of: row.first + 1))
            for share in [0.2, 0.45, 0.55, 0.8] {
                let p = CGPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
                #expect(fan.hit(p) == .icon(row.first + (share < 0.5 ? 0 : 1)))
            }
        }
    }

    @Test func leavingTheFanNeedsMoreThanTheTolerance() throws {
        let fan = DialFan(count: 3, diameter: 392, sector: 0, sectors: 4)
        let row = fan.rows[0]
        func point(_ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
            CGPoint(x: 196 + radius * cos(fan.direction + angle), y: 196 + radius * sin(fan.direction + angle))
        }
        let side = DialFan.tolerance / row.radius
        #expect(fan.hit(point(row.radius, row.half + side * 0.9)) == .icon(2))
        #expect(fan.hit(point(row.radius, -row.half - side * 0.9)) == .icon(0))
        #expect(fan.hit(point(row.radius, row.half + side * 1.1)) == nil)
        #expect(fan.hit(point(row.outer + DialFan.tolerance - 1, 0)) == .icon(1))
        #expect(fan.hit(point(row.outer + DialFan.tolerance + 1, 0)) == nil)
        #expect(fan.hit(point(row.inner - 2, 0)) == .edge)
        #expect(fan.hit(point(0.4 * 392, 0)) == nil)
    }

    @Test func iconsReadFromLeftToRight() throws {
        for sector in [0, 2] {
            let fan = DialFan(count: 5, diameter: 392, sector: sector, sectors: 4)
            let x = try (0..<5).map { try #require(fan.position(of: $0)).x }
            #expect(x == x.sorted())
        }
        for sector in [1, 3] {
            let fan = DialFan(count: 5, diameter: 392, sector: sector, sectors: 4)
            let y = try (0..<5).map { try #require(fan.position(of: $0)).y }
            #expect(y == y.sorted())
        }
        #expect(DialFan(count: 5, diameter: 392, sector: 2, sectors: 4).nearest == 2)
        #expect(DialFan(count: 0, diameter: 392, sector: 0, sectors: 4).nearest == nil)
    }

    private static let screens = [CGRect(x: 0, y: 70, width: 1280, height: 705),
                                  CGRect(x: -2560, y: -300, width: 5120, height: 1410)]

    @Test(arguments: screens) func everythingStaysOnTheScreen(screen: CGRect) throws {
        for workspaces in 2...12 {
            for count in [0, 1, 6, 8, 20, 40] {
                let windows = (0..<workspaces).map { $0.isMultiple(of: 3) ? count : min(count, 2) }
                var sizes: Set<CGFloat> = []
                for x in [screen.minX, screen.midX, screen.maxX] {
                    for y in [screen.minY, screen.midY, screen.maxY] {
                        let place = try #require(RingGeometry.placement(near: CGPoint(x: x, y: y), in: screen,
                                                                        diameter: 392, windows: windows))
                        #expect(screen.contains(place.panel) && place.panel.contains(place.ring))
                        #expect(place.ring.width >= RingGeometry.smallest && place.ring.width == place.ring.height)
                        sizes.insert(place.ring.width)
                        let ids = windows.map { _ in UUID() }
                        for (index, _) in windows.enumerated() {
                            let ring = Krans(ids: ids, active: ids[index], diameter: place.ring.width,
                                             opening: .zero, windows: windows)
                            let box = ring.fan(of: index).bounds
                            let onScreen = CGRect(x: place.ring.minX + box.minX, y: place.ring.maxY - box.maxY,
                                                  width: box.width, height: box.height)
                            #expect(place.panel.insetBy(dx: -0.001, dy: -0.001).contains(onScreen))
                        }
                    }
                }
                #expect(sizes.count == 1)
            }
        }
    }

    @Test func theRingStaysNearThePointerWhenThereIsRoom() throws {
        let p = CGPoint(x: 100, y: 200)
        let place = try #require(RingGeometry.placement(near: p, in: Self.screens[1], diameter: 392,
                                                        windows: [3, 4, 5, 2]))
        #expect(place.ring.width == 392 && place.ring.midX == p.x && place.ring.midY == p.y)
        // The pointer is in a corner and the workspace at the top has no windows.
        let corner = try #require(RingGeometry.placement(near: CGPoint(x: -2560, y: 1110), in: Self.screens[1],
                                                          diameter: 392, windows: [0, 1, 1, 0]))
        #expect(corner.ring.maxY == 1098 && corner.ring.minX == -2548)
    }

    @Test func aScreenWithoutRoomKeepsTheRingOrShowsNothing() throws {
        let low = CGRect(x: 0, y: 0, width: 900, height: 420)
        let place = try #require(RingGeometry.placement(near: .zero, in: low, diameter: 392, windows: [40, 0]))
        #expect(place.ring.width == RingGeometry.smallest && low.contains(place.ring))
        #expect(RingGeometry.placement(near: .zero, in: CGRect(x: 0, y: 0, width: 900, height: 310), diameter: 392,
                                       windows: [1, 1]) == nil)
    }
}

import CoreGraphics
import Testing
@testable import RepriseMac

struct HiddenWindowTests {
    private let left = CGRect(x: 0, y: 0, width: 500, height: 800)
    private let right = CGRect(x: 500, y: 0, width: 500, height: 800)
    private func surface(_ number: CGWindowID, _ frame: CGRect, pid: pid_t = 1) -> DragSurface {
        DragSurface(number: number, pid: pid, frame: frame)
    }
    private func noted(_ numbers: UInt32..., pid: pid_t = 1) -> Set<HiddenWindow> {
        Set(numbers.map { HiddenWindow(pid: pid, started: 0, number: $0) })
    }

    @Test func aWindowIsFoundByProcessAndFrame() {
        let surfaces = [surface(1, left), surface(2, right), surface(3, left, pid: 2)]
        #expect(HiddenWindowMatch.numbers([(1, left.offsetBy(dx: 2, dy: 0)), (1, right)], among: surfaces) == [[1], [2]])
        #expect(HiddenWindowMatch.numbers([(1, left.offsetBy(dx: 3, dy: 0))], among: surfaces) == [nil])
        #expect(HiddenWindowMatch.numbers([(1, left.insetBy(dx: 0, dy: 5))], among: surfaces) == [nil])
    }

    /// Two windows in the same zone, of which only one was hidden.
    @Test func windowsThatLookTheSameAreNeverGuessed() {
        let surfaces = [surface(1, left), surface(2, left), surface(3, right)]
        #expect(HiddenWindowMatch.numbers([(1, left)], among: surfaces) == [nil])
        #expect(HiddenWindowMatch.numbers([(1, left), (1, left)], among: surfaces) == [[1, 2], [1, 2]])
        let windows: [HiddenWindowMatch.Frame] = [(1, left), (1, left), (1, right)]
        #expect(HiddenWindowMatch.chosen(windows, among: surfaces, noted: noted(1, 3)) == [2])
        #expect(HiddenWindowMatch.chosen(windows, among: surfaces, noted: noted(1, 2)) == [0, 1])
        #expect(HiddenWindowMatch.chosen(windows, among: surfaces, noted: noted(1, 2, 3, pid: 2)).isEmpty)
    }

    @Test func anAppWithAnUnreadableWindowIsLeftOutAlone() {
        #expect(HiddenWindowMatch.readable([(1, left), (2, left), (1, nil), (3, right)]) == [1, 3])
        #expect(HiddenWindowMatch.readable([(1, left), (1, right)]) == [0, 1])
    }

    @Test func surfacesOutOfViewAreReadOnlyWhenAskedFor() {
        let row: [String: Any] = [
            kCGWindowNumber as String: CGWindowID(5), kCGWindowOwnerPID as String: pid_t(1),
            kCGWindowLayer as String: 0, kCGWindowAlpha as String: 1.0,
            kCGWindowBounds as String: left.dictionaryRepresentation
        ]
        #expect(DragSurface(row, primaryTop: 800) == nil)
        #expect(DragSurface(row, primaryTop: 800, anywhere: true)?.number == 5)
    }
}

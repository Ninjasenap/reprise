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

    @Test func everyWindowLeftOutHasAReason() {
        let surfaces = [surface(1, left), surface(2, left), surface(3, right), surface(4, left, pid: 3)]
        let found = HiddenWindowMatch.identified(
            [(1, left), (1, right), (2, left), (3, left), (4, nil), (4, right)], among: surfaces)
        #expect(found == [.failure(.init(gap: .alike)), .success([3]), .failure(.init(gap: .noSurface)), .success([4]),
                          .failure(.init(gap: .noAnswer)), .failure(.init(gap: .sibling))])
    }

    /// A window that is slow to answer once, or still on its way out of the Dock, used to lose its place in the note.
    @Test func onlyTheAppsWithAMissingWindowAreLookedAtAgain() {
        typealias Outcome = Result<Int, HiddenWindowMatch.Missing>
        let windows: [(pid: pid_t, name: Int)] = [(1, 10), (2, 20), (2, 21), (3, 30)]
        var looks: [[Int]] = [], rests: [Duration] = []
        func run(time: Int, answers: Int) -> [Outcome] {
            looks = []
            rests = []
            return HiddenWindowMatch.settled(
                windows, pauses: [.seconds(1), .seconds(2), .seconds(3)], pid: \.pid,
                rest: { rests.append($0); return rests.count <= time }, attempt: { asked in
                    looks.append(asked.map(\.name))
                    return asked.map { $0.name == 21 && looks.count < answers ? .failure(.init(gap: .noAnswer)) : .success($0.name) }
                })
        }
        #expect(run(time: 9, answers: 3) == [.success(10), .success(20), .success(21), .success(30)])
        #expect(looks == [[10, 20, 21, 30], [20, 21], [20, 21]] && rests == [.seconds(1), .seconds(2)])
        #expect(run(time: 9, answers: 1).count == 4 && rests.isEmpty)
        // It never answers, or the time is up.
        #expect(run(time: 9, answers: 99)[2] == .failure(.init(gap: .noAnswer)) && looks.count == 4)
        #expect(run(time: 1, answers: 99)[1] == .success(20) && looks.count == 2)
    }
}

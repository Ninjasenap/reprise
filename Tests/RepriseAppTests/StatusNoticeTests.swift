import AppKit
import Testing
@testable import RepriseApp

struct StatusNoticeTests {
    private func text(_ count: Int) -> String { String(repeating: "a", count: count) }

    @Test func aNoticeStaysLongerTheMoreThereIsToRead() {
        for atWindow in [true, false] {
            let times = (0...400).map { StatusNotice.duration(for: text($0), atWindow: atWindow) }
            #expect(zip(times, times.dropFirst()).allSatisfy { $0 <= $1 })
            #expect(times.first! < times.last!)
        }
    }

    @Test func theTimeHasAFloorAndACeiling() {
        // Time to find it: two seconds at the window in use, three at the menu bar. Then at least one second to read.
        #expect(StatusNotice.duration(for: "", atWindow: true) == 3)
        #expect(StatusNotice.duration(for: "Klart.", atWindow: true) == 3)
        #expect(StatusNotice.duration(for: "", atWindow: false) == 4)
        #expect(StatusNotice.duration(for: "Klart.", atWindow: false) == 4)
        for count in [200, 1_000, 100_000] {
            #expect(StatusNotice.duration(for: text(count), atWindow: true) == 10)
            #expect(StatusNotice.duration(for: text(count), atWindow: false) == 10)
        }
    }

    @Test func noNoticeIsShorterThanTheFixedTimesItReplaces() {
        for count in 0...400 {
            #expect(StatusNotice.duration(for: text(count), atWindow: true) >= 2.5)
            #expect(StatusNotice.duration(for: text(count), atWindow: false) >= 4)
        }
    }

    @Test func betweenTheLimitsEveryCharacterGetsSixHundredthsOfASecond() {
        #expect(abs(StatusNotice.duration(for: text(50), atWindow: true) - 5) < 0.0001)
        #expect(abs(StatusNotice.duration(for: text(100), atWindow: true) - 8) < 0.0001)
        #expect(abs(StatusNotice.duration(for: text(50), atWindow: false) - 6) < 0.0001)
        #expect(abs(StatusNotice.duration(for: text(100), atWindow: false) - 9) < 0.0001)
        // Letters are counted as they are read, not as they are stored.
        #expect(StatusNotice.duration(for: String(repeating: "å", count: 50), atWindow: true)
            == StatusNotice.duration(for: String(repeating: "a\u{30A}", count: 50), atWindow: true))
    }

    /// Link results of three sentences are shown at a window, where every notice used to get 2.5 seconds.
    @Test func aResultOfThreeSentencesCanBeRead() {
        let result = "Fixturen kopplades till Alfa. Två andra fönster i appen lämnades okopplade. "
            + "Ta fram rätt fönster på varje arbetsyta för att koppla det."
        #expect(result.count == 135)
        let time = StatusNotice.duration(for: result, atWindow: true)
        #expect(time == 10)
        // After two seconds to find it, the reading pace is still that of a slow reader.
        #expect((time - 2) / Double(result.count) > 0.059)
    }

    /// A notice cannot be dismissed, so the longest ones are held to the ceiling and get less time for each letter.
    @Test func theFullReadingTimeIsGivenUpToTheCeiling() {
        #expect(StatusNotice.duration(for: text(133), atWindow: true) < 10)
        #expect(StatusNotice.duration(for: text(134), atWindow: true) == 10)
        #expect(StatusNotice.duration(for: text(116), atWindow: false) < 10)
        #expect(StatusNotice.duration(for: text(117), atWindow: false) == 10)
    }

    #if DEBUG
    /// It appears at title bars, so it must let every click and drag through and never take focus.
    @MainActor @Test func theNoticeNeverTakesAClickOrFocus() {
        _ = NSApplication.shared
        #expect(StatusNotice().staysOutOfTheWay)
    }
    #endif
}

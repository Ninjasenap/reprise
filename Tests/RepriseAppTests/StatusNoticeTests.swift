import AppKit
import Testing
@testable import RepriseApp

struct StatusNoticeTests {
    @MainActor @Test func failureKeepsItsReadingTimeAndOnlyOneFollowUp() {
        var queue = StatusNotice.Queue()
        #expect(queue.offer("Första", .failure)?.message == "Första")
        #expect(queue.offer("Första", .failure) == nil)
        #expect(queue.offer("Klart", .done) == nil)
        #expect(queue.offer("Kontrollera", .warning) == nil)
        #expect(queue.offer("Andra", .failure) == nil)
        #expect(queue.offer("Tredje", .failure) == nil)
        #expect(queue.offer("Klart igen", .done) == nil)
        #expect(queue.advance()?.message == "Tredje")
        #expect(queue.advance() == nil)
        #expect(queue.offer("Ny", .neutral)?.message == "Ny")
    }

    @MainActor @Test func ordinaryFeedbackReplacesImmediatelyAndRefreshDropsStaleProgress() {
        var queue = StatusNotice.Queue()
        #expect(queue.offer("Startar", .neutral)?.message == "Startar")
        #expect(queue.offer("Klar", .done)?.message == "Klar")
        #expect(queue.offer("Fel", .failure)?.message == "Fel")
        #expect(queue.offer("Vänta", .neutral) == nil)
        #expect(queue.offer("Klar", .done) == nil)
        #expect(queue.advance()?.message == "Klar")
        #expect(queue.offer("Fel", .failure)?.message == "Fel")
        #expect(queue.offer("Vänta", .neutral) == nil)
        let kept = queue.refresh()
        #expect(kept)
        #expect(queue.offer("Mer", .neutral) == nil)
        let stillKept = queue.refresh()
        #expect(stillKept)
        #expect(queue.advance() == nil)
        let keptAfterExpiry = queue.refresh()
        #expect(!keptAfterExpiry)
    }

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

    /// The owner is colour-blind: a failure must differ from a confirmation by its outline, not by a colour.
    @Test func everyKindThatClaimsSomethingHasASymbolWithItsOwnOutline() {
        #expect(StatusNotice.Kind.neutral.symbol == nil)
        let symbols = StatusNotice.Kind.allCases.compactMap(\.symbol)
        #expect(symbols.count == 3 && Set(symbols).count == 3)
        // A bare check, a filled triangle and a filled octagon. At the size of the text a check in a filled circle
        // and a cross in a filled octagon are the same dark dot, so only one of the two may be enclosed.
        #expect(StatusNotice.Kind.done.symbol == "checkmark")
        #expect(StatusNotice.Kind.warning.symbol == "exclamationmark.triangle.fill")
        #expect(StatusNotice.Kind.failure.symbol == "xmark.octagon.fill")
        for name in symbols { #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)") }
    }

    @Test func theSymbolStandsInFrontOfTheFirstLine() throws {
        let text = NSSize(width: 200, height: 48)
        let plain = StatusNotice.Layout(text: text, hasSymbol: false)
        // Without a kind a notice is what it was: the text inside its padding and nothing else.
        #expect(plain.symbol == nil && plain.size == NSSize(width: 228, height: 68))
        #expect(plain.text == NSRect(x: 14, y: 10, width: 200, height: 48))
        let marked = StatusNotice.Layout(text: text, hasSymbol: true)
        let symbol = try #require(marked.symbol)
        // The text keeps its width, so it wraps where it did. The notice is wider by the symbol and its gap.
        #expect(marked.text.size == text && marked.size == NSSize(width: 252, height: 68))
        #expect(symbol.minX == 14 && symbol.maxX + StatusNotice.Layout.gap == marked.text.minX)
        // At the top, beside the first line.
        #expect(symbol.maxY == marked.text.maxY && symbol.maxY == marked.size.height - 10)
        #expect(marked.text.maxX == marked.size.width - 14)
        // A line lower than the symbol keeps the symbol inside the notice.
        let low = StatusNotice.Layout(text: NSSize(width: 60, height: 12), hasSymbol: true)
        let lowSymbol = try #require(low.symbol)
        #expect(lowSymbol.minY >= 10 && lowSymbol.maxY <= low.size.height - 10)
        #expect(low.text.minY >= 10 && low.text.maxY <= low.size.height - 10)
    }

    #if DEBUG
    /// It appears at title bars, so it must let every click and drag through and never take focus.
    @MainActor @Test func theNoticeNeverTakesAClickOrFocus() {
        _ = NSApplication.shared
        #expect(StatusNotice().staysOutOfTheWay)
    }

    /// Every caller written before the kinds existed passes none, and its notice must look as it did.
    @MainActor @Test func aNoticeWithoutAKindIsPlainTextAsBefore() {
        _ = NSApplication.shared
        let notice = StatusNotice()
        let plain = notice.arrangeForTesting("Fixturen kopplades till Alfa.")
        #expect(plain.symbol == nil && plain.layout.symbol == nil && plain.text == "Fixturen kopplades till Alfa.")
        #expect(plain.layout.text.origin == NSPoint(x: 14, y: 10))
        #expect(plain.layout.size.width == plain.layout.text.width + 28)
        #expect(plain.layout.size.height == plain.layout.text.height + 20)
        // Laying a notice out for a test shows nothing on the screen.
        #expect(!plain.isVisible)
    }

    @MainActor @Test func aNoticeWithAKindShowsItsSymbolAndTheSameWords() throws {
        _ = NSApplication.shared
        let notice = StatusNotice()
        let words = "Fixturen kopplades inte. Appen svarade inte."
        let plain = notice.arrangeForTesting(words)
        for kind in [StatusNotice.Kind.done, .warning, .failure] {
            let shown = notice.arrangeForTesting(words, kind: kind)
            #expect(shown.kind == kind && shown.symbol != nil && shown.text == words)
            let symbol = try #require(shown.layout.symbol)
            #expect(shown.layout.text.size == plain.layout.text.size)
            #expect(symbol.maxX < shown.layout.text.minX && shown.layout.size.width > plain.layout.size.width)
            #expect(NSRect(origin: .zero, size: shown.layout.size).contains(symbol))
        }
        // The next notice without a kind has no symbol left from the one before.
        #expect(notice.arrangeForTesting(words).symbol == nil)
    }

    /// A long notice wraps at the same width with a symbol, and a narrow screen holds the whole notice.
    @MainActor @Test func aLongNoticeWithASymbolStaysInsideItsLimits() throws {
        _ = NSApplication.shared
        let notice = StatusNotice()
        let words = String(repeating: "Fixturen kopplades inte till arbetsytan. ", count: 6)
        let plain = notice.arrangeForTesting(words)
        let failed = notice.arrangeForTesting(words, kind: .failure)
        #expect(plain.layout.text.width <= 320 && failed.layout.text.width <= 320)
        #expect(failed.layout.text.height == plain.layout.text.height && failed.layout.text.height > 40)
        let narrow = notice.arrangeForTesting(words, kind: .failure, limit: NSSize(width: 240, height: 700))
        #expect(narrow.layout.size.width <= 240 && narrow.layout.text.height > failed.layout.text.height)
        let symbol = try #require(narrow.layout.symbol)
        #expect(symbol.maxY == narrow.layout.text.maxY)
    }
    #endif
}

import AppKit
import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

/// When a window that comes forward may be linked. No real input or window is read.
@MainActor
struct AutomaticLinkTests {
    private func input(_ presses: UInt32, _ seconds: Double = 0) -> InputCount {
        InputCount(presses: presses, secondsSince: seconds)
    }

    private func accepts(_ gate: inout AutomaticLinkGate, _ input: InputCount, from pid: pid_t = 1,
                         activated: Bool = true, launching: Bool = false) -> Bool {
        gate.accepts(pid: pid, activated: activated, launching: launching, input: input)
    }

    @Test func onlyNewInputAfterRepriseCounts() {
        var gate = AutomaticLinkGate()
        gate.mark(input(5))
        // The switch raised a window. The click that chose the workspace is older.
        #expect(!accepts(&gate, input(5)))
        #expect(!accepts(&gate, input(5), activated: false))
        #expect(accepts(&gate, input(6)))
        // Another window in the same app.
        #expect(accepts(&gate, input(6), activated: false))
    }

    @Test func anAppThatShowsItselfIsIgnored() {
        var gate = AutomaticLinkGate()
        gate.mark(input(1))
        #expect(accepts(&gate, input(2, AutomaticLinkGate.recent)))
        #expect(!accepts(&gate, input(2, AutomaticLinkGate.recent + 1)))
        // A slow launch still belongs to the click that started it.
        #expect(accepts(&gate, input(2, AutomaticLinkGate.recent + 1), launching: true))
        #expect(!accepts(&gate, input(2, AutomaticLinkGate.launching + 1), launching: true))
    }

    @Test func closingADialogOnlyReturnsToTheAppBehindIt() {
        var gate = AutomaticLinkGate()
        #expect(accepts(&gate, input(1), from: 1))
        gate.ownActivation()
        #expect(!accepts(&gate, input(2), from: 1))
        #expect(accepts(&gate, input(3), from: 1))
        gate.ownActivation()
        #expect(accepts(&gate, input(4), from: 2))
        // After a switch, the same app is a new choice.
        gate.ownActivation()
        gate.mark(input(5))
        #expect(accepts(&gate, input(6), from: 2))
    }

    @Test func theSettingIsOnUntilTurnedOff() throws {
        let name = "test.reprise.automatic." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let service = AutomaticLinkService(defaults: defaults)
        #expect(service.enabled)
        service.setEnabled(false)
        #expect(!AutomaticLinkService(defaults: defaults).enabled)
        service.setEnabled(true)
        #expect(AutomaticLinkService(defaults: defaults).enabled)
    }

    @Test func aNewFocusChangeReplacesTheCheckInProgress() async {
        let service = AutomaticLinkService()
        var finished: [Int] = []
        for index in 0..<2 {
            service.start {
                guard (try? await Task.sleep(for: .milliseconds(5))) != nil else { return }
                finished.append(index)
            }
        }
        await service.waitForCurrent()
        #expect(finished == [1])
        var cancelled = false
        service.start { cancelled = Task.isCancelled }
        let pending = Task { await service.waitForCurrent() }
        service.cancel()
        await pending.value
        await Task.yield()
        #expect(cancelled)
    }
}

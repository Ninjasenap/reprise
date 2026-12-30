import Carbon.HIToolbox
import Dispatch
import Testing
@testable import RepriseApp

@MainActor
struct HotKeysTests {
    private final class Recorder {
        var events: [String] = []
        func record(_ id: UInt32, _ pressed: Bool) { events.append("\(id) \(pressed ? "down" : "up")") }
    }

    /// The main queue is FIFO, so all earlier events have run when this returns.
    private func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test func bindingsAreValidAndOrdered() throws {
        #expect(HotKeys.isValid(HotKeys.bindings))
        #expect(HotKeys.bindings.map(\.id) == Array(1...16))
        try #require(HotKeys.count == 16 && HotKeys.names.count == 16)
        let physical = [kVK_ANSI_D, kVK_ANSI_K, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_Z,
                        kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_K, kVK_ANSI_4, kVK_ANSI_6, kVK_ANSI_P,
                        kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_B, kVK_Tab]
        let labels = ["D", "K", "1", "2", "3", "Z", "W", "E", "K", "4", "6", "P", "F", "G", "B", "Tab"]
        let hyper = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        #expect(!HotKeys.bindings.contains { $0.keyCode == UInt32(kVK_ANSI_V) && $0.modifiers == hyper })
        for (index, binding) in HotKeys.bindings.enumerated() {
            #expect(binding.keyCode == UInt32(physical[index]))
            #expect(binding.modifiers == (binding.id == 9 ? UInt32(controlKey | cmdKey) : hyper))
            let prefix = binding.id == 9 ? "Control + Command" : "Hyper"
            #expect(HotKeys.names[binding.id] == "\(prefix) + \(labels[index])")
        }
    }

    @Test(arguments: [(UInt32(14), "Hyper + G"), (15, "Hyper + B"), (16, "Hyper + Tab")])
    func retryRegistersOnlyTheFailedBinding(failedID: UInt32, name: String) {
        var installed: [UInt32: UInt32] = [:]
        var attempts: [UInt32] = []
        let failures = HotKeys.registerMissing(HotKeys.bindings, installed: &installed) { binding in
            attempts.append(binding.id)
            return binding.id == failedID ? nil : binding.id
        }
        #expect(failures == [failedID])
        #expect(attempts == HotKeys.bindings.map(\.id))
        #expect(installed.count == HotKeys.count - 1 && installed[failedID] == nil)
        #expect(ShortcutGuide(failures: failures).unavailable == [name])

        attempts.removeAll()
        let remaining = HotKeys.registerMissing(HotKeys.bindings, installed: &installed) { binding in
            attempts.append(binding.id)
            return binding.id + 100
        }
        #expect(remaining.isEmpty && attempts == [failedID])
        for binding in HotKeys.bindings {
            #expect(installed[binding.id] == (binding.id == failedID ? failedID + 100 : binding.id))
        }
        #expect(ShortcutGuide(failures: remaining).unavailable.isEmpty)
    }

    @Test func guardRejectsCollisionsAndReservedChord() {
        func binding(_ id: UInt32, _ key: Int, _ modifiers: UInt32 = HotKeys.hyper) -> HotKeys.Binding {
            HotKeys.Binding(id: id, name: "Test", keyCode: UInt32(key), modifiers: modifiers)
        }
        let first = binding(1, kVK_ANSI_K)
        #expect(!HotKeys.isValid([first, binding(1, kVK_ANSI_D)]))
        #expect(!HotKeys.isValid([first, binding(2, kVK_ANSI_K)]))
        #expect(!HotKeys.isValid([binding(1, kVK_ANSI_V)]))
        #expect(!HotKeys.isValid([binding(1, kVK_Tab, UInt32(cmdKey))]))
        #expect(!HotKeys.isValid([binding(1, kVK_Tab, UInt32(shiftKey | cmdKey))]))
        #expect(HotKeys.isValid([binding(1, kVK_Tab)]))
        #expect(HotKeys.isValid([first, binding(2, kVK_ANSI_K, UInt32(controlKey | cmdKey))]))
    }

    @Test func heldTogglesDeliverOncePerPressAndResetOnRestart() async {
        let recorder = Recorder()
        let delivery = HotKeyDelivery()
        delivery.start { recorder.record($0, $1) }
        for _ in 0..<4 {
            delivery.send(15, pressed: true)
            delivery.send(14, pressed: true)
            delivery.send(16, pressed: true)
        }
        delivery.send(15, pressed: false)
        delivery.send(15, pressed: true)
        delivery.send(14, pressed: true)
        delivery.send(16, pressed: true)
        delivery.send(16, pressed: false)
        delivery.send(16, pressed: true)
        await drain()
        #expect(recorder.events == [
            "15 down", "14 down", "16 down", "15 up", "15 down", "16 up", "16 down"
        ])
        delivery.start { recorder.record($0, $1) }
        delivery.send(14, pressed: true)
        delivery.send(15, pressed: true)
        delivery.send(16, pressed: true)
        await drain()
        withExtendedLifetime(delivery) {}
        let end = Array(recorder.events.suffix(3))
        #expect(end == ["14 down", "15 down", "16 down"])
        #expect(recorder.events.count == 10)
    }

    @Test func deliversLaterInOrder() async {
        let recorder = Recorder()
        let delivery = HotKeyDelivery()
        delivery.start { recorder.record($0, $1) }
        delivery.send(1, pressed: true)
        delivery.send(2, pressed: true)
        delivery.send(1, pressed: false)
        #expect(recorder.events.isEmpty)
        await drain()
        withExtendedLifetime(delivery) {}
        #expect(recorder.events == ["1 down", "2 down", "1 up"])
    }

    @Test func restartDropsPendingEvents() async {
        let old = Recorder()
        let new = Recorder()
        let delivery = HotKeyDelivery()
        delivery.start { old.record($0, $1) }
        delivery.send(1, pressed: true)
        delivery.start { new.record($0, $1) }
        delivery.send(2, pressed: true)
        await drain()
        withExtendedLifetime(delivery) {}
        #expect(old.events.isEmpty)
        #expect(new.events == ["2 down"])
    }

    @Test func stopFromActionDropsRemainingEvents() async {
        let recorder = Recorder()
        let delivery = HotKeyDelivery()
        delivery.start { [weak delivery] id, pressed in
            recorder.record(id, pressed)
            delivery?.stop()
        }
        delivery.send(1, pressed: true)
        delivery.send(1, pressed: false)
        await drain()
        withExtendedLifetime(delivery) {}
        #expect(recorder.events == ["1 down"])
    }

    @Test func stopDropsQueuedAndSubsequentEvents() async {
        let recorder = Recorder()
        let delivery = HotKeyDelivery()
        delivery.start { recorder.record($0, $1) }
        delivery.send(9, pressed: true)
        delivery.stop()
        delivery.stop()
        delivery.send(9, pressed: false)
        await drain()
        withExtendedLifetime(delivery) {}
        #expect(recorder.events.isEmpty)
    }

    // MARK: Presses that have waited

    /// Seconds since startup, as Carbon counts them.
    private final class Time { var now: TimeInterval = 1_000 }

    /// An expectation cannot change a value, so the count is kept here.
    private final class Ages {
        private var age = PressAge()
        func drops(occurred: TimeInterval?, now: TimeInterval) -> Bool { age.drops(occurred: occurred, now: now) }
    }

    /// Hyper + W twice confirms an unlink. Two presses made while Reprise could not answer must not do that when it
    /// is back.
    @Test func aPressThatHasWaitedIsDroppedAndItsReleaseIsDelivered() async {
        let recorder = Recorder(), time = Time()
        let delivery = HotKeyDelivery(now: { time.now })
        delivery.start { recorder.record($0, $1) }
        // Reprise was blocked for two seconds. Everything that was pressed meanwhile arrives at once.
        delivery.send(7, pressed: true, occurred: time.now - 2)
        delivery.send(7, pressed: false, occurred: time.now - 1.9)
        delivery.send(7, pressed: true, occurred: time.now - 1.2)
        delivery.send(7, pressed: false, occurred: time.now - 1.1)
        // A held switch key keeps its own count of presses and releases.
        delivery.send(15, pressed: true, occurred: time.now - 1)
        delivery.send(15, pressed: true, occurred: time.now - 0.9)
        delivery.send(15, pressed: false, occurred: time.now - 0.8)
        // What was pressed just now is carried out.
        delivery.send(7, pressed: true, occurred: time.now - 0.1)
        delivery.send(15, pressed: true, occurred: time.now)
        await drain()
        withExtendedLifetime(delivery) {}
        #expect(recorder.events == ["7 up", "7 up", "15 up", "7 down", "15 down"])
    }

    /// The age is taken when the press is handled, so the wait in Reprise's own line counts as well.
    @Test func aPressBehindASlowActionIsDropped() async {
        let recorder = Recorder(), time = Time()
        let delivery = HotKeyDelivery(now: { time.now })
        delivery.start { id, pressed in
            recorder.record(id, pressed)
            // This one took two seconds.
            if id == 3, pressed { time.now += 2 }
        }
        delivery.send(3, pressed: true, occurred: time.now)
        delivery.send(7, pressed: true, occurred: time.now)
        delivery.send(7, pressed: false, occurred: time.now)
        delivery.send(3, pressed: false, occurred: time.now)
        await drain()
        withExtendedLifetime(delivery) {}
        #expect(recorder.events == ["3 down", "7 up", "3 up"])
    }

    @Test func aPressIsInTimeUpToTheLimit() {
        let age = Ages()
        #expect(PressAge.limit > 0.2 && PressAge.limit < 1)
        for waited in [0, 0.001, 0.2, PressAge.limit] { #expect(!age.drops(occurred: 500 - waited, now: 500)) }
        #expect(age.drops(occurred: 500 - PressAge.limit - 0.01, now: 500))
        #expect(age.drops(occurred: 400, now: 500))
    }

    /// Dropping a press on a time that says nothing would leave the keys dead.
    @Test func aPressWithoutATimeToTrustIsDelivered() async {
        let age = Ages()
        for occurred in [nil, 0, -5, .nan, .infinity, -.infinity, 500.001, 9_000] as [TimeInterval?] {
            #expect(!age.drops(occurred: occurred, now: 500))
        }
        #expect(!age.drops(occurred: 1, now: .nan) && !age.drops(occurred: 1, now: .infinity))
        let recorder = Recorder(), time = Time()
        let delivery = HotKeyDelivery(now: { time.now })
        delivery.start { recorder.record($0, $1) }
        delivery.send(7, pressed: true)
        delivery.send(7, pressed: true, occurred: time.now + 30)
        delivery.send(7, pressed: true, occurred: 0)
        await drain()
        withExtendedLifetime(delivery) {}
        #expect(recorder.events == ["7 down", "7 down", "7 down"])
    }

    /// If the two times did not share a clock, every press could look old. Then the keys come back by themselves.
    @Test func pressesThatAlwaysLookOldAreDeliveredAfterAFewOccasions() {
        let age = Ages()
        var now: TimeInterval = 500
        for _ in 0..<PressAge.occasions {
            // Everything handled together is one occasion.
            for _ in 0..<4 { #expect(age.drops(occurred: now - 5, now: now)) }
            now += PressAge.apart + 0.5
        }
        #expect(!age.drops(occurred: now - 5, now: now))
        now += 60
        #expect(!age.drops(occurred: now - 5, now: now))
        // A press in time shows that the times can be trusted, and the count starts over.
        #expect(!age.drops(occurred: now - 0.1, now: now))
        for _ in 0..<PressAge.occasions {
            now += PressAge.apart + 0.5
            #expect(age.drops(occurred: now - 5, now: now))
        }
        now += PressAge.apart + 0.5
        #expect(!age.drops(occurred: now - 5, now: now))
    }

    /// Someone whose key does nothing presses it again and again. Presses that follow closely on each other must not
    /// hold the count still, or the keys stay dead for as long as the user keeps trying.
    @Test func pressesThatAlwaysLookOldComeBackWhileTheKeyIsPressedAgainAndAgain() {
        let age = Ages()
        var now: TimeInterval = 500
        #expect(age.drops(occurred: now - 5, now: now))
        // Five presses a second, each of them old. An occasion ends with the first press later than `apart`, so
        // each takes at most one press more than that.
        let step = 0.2, presses = Int((Double(PressAge.occasions) * (PressAge.apart + step) / step).rounded(.up)) + 1
        for _ in 0..<presses {
            now += step
            _ = age.drops(occurred: now - 5, now: now)
        }
        for _ in 0..<10 {
            now += step
            #expect(!age.drops(occurred: now - 5, now: now))
        }
        // A press in time still starts the count over.
        #expect(!age.drops(occurred: now - 0.1, now: now))
        #expect(age.drops(occurred: now - 5, now: now))
    }

    /// Ordinary use: an old press now and then, with presses in time between them, is dropped every time.
    @Test func anOldPressNowAndThenIsAlwaysDropped() {
        let age = Ages()
        var now: TimeInterval = 500
        for _ in 0..<20 {
            #expect(age.drops(occurred: now - 3, now: now))
            now += 10
            #expect(!age.drops(occurred: now - 0.05, now: now))
            now += 10
        }
    }

    /// Carbon gives a hot key event the time when the app took it from the window server. The time of the press is
    /// on the event behind it.
    @Test func theTimeOfThePressComesFromTheEventBehindTheCarbonEvent() throws {
        // A clock that counts in nanoseconds, as on Intel.
        let intel = HotKeys.EventClock(ticks: 900_000_000_000, nanosecondsPerTick: 1)
        #expect(HotKeys.pressTime(carbon: 900, underlying: 895_500_000_000, clock: intel) == 895.5)
        #expect(HotKeys.pressTime(carbon: 900, underlying: nil) == 900)
        #expect(HotKeys.pressTime(carbon: 900, underlying: 0) == 900)
        // A press later than the event made from it comes from another clock.
        #expect(HotKeys.pressTime(carbon: 900, underlying: 950_000_000_000, clock: intel) == 900)
        #expect(HotKeys.pressTime(carbon: 0, underlying: 895_500_000_000, clock: intel) == 895.5)

        // Apple silicon: 24 million ticks a second. The same press stamped in nanoseconds or in ticks is the same time.
        let ticking = HotKeys.EventClock(ticks: 21_600_000_000, nanosecondsPerTick: 125.0 / 3)
        for stamp in [895_500_000_000, 21_492_000_000] as [UInt64] {
            let read = try #require(HotKeys.pressTime(carbon: 900, underlying: stamp, clock: ticking))
            #expect(abs(read - 895.5) < 0.000_001)
        }
        for carbon in [0, -1, .nan, .infinity] as [TimeInterval] {
            #expect(HotKeys.pressTime(carbon: carbon, underlying: nil) == nil)
        }

        // An empty event that is never posted, made five seconds ago.
        let source = try #require(CGEvent(source: nil))
        let pressed = GetCurrentEventTime() - 5
        source.timestamp = UInt64(pressed * 1_000_000_000)
        var made: EventRef?
        try #require(CreateEventWithCGEvent(nil, source, EventAttributes(kEventAttributeNone), &made) == noErr)
        let event = try #require(made)
        defer { ReleaseEvent(event) }
        // As for a hot key: the Carbon event says now.
        #expect(SetEventTime(event, GetCurrentEventTime()) == noErr)
        let read = try #require(HotKeys.pressTime(of: event))
        #expect(abs(read - pressed) < 0.001)

        // With nothing behind it, the Carbon time is all there is.
        var bare: EventRef?
        try #require(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), pressed,
                                 EventAttributes(kEventAttributeNone), &bare) == noErr)
        let plain = try #require(bare)
        defer { ReleaseEvent(plain) }
        #expect(abs(try #require(HotKeys.pressTime(of: plain)) - pressed) < 0.001)
    }

    @Test func queuedEventDoesNotKeepDeliveryAlive() async {
        let recorder = Recorder()
        var delivery: HotKeyDelivery? = HotKeyDelivery()
        let isAlive = { [weak delivery] in delivery != nil }
        delivery?.start { recorder.record($0, $1) }
        delivery?.send(12, pressed: true)
        delivery = nil
        #expect(!isAlive())
        await drain()
        #expect(recorder.events.isEmpty)
    }
}

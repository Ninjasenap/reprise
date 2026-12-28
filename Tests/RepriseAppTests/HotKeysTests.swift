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
        #expect(HotKeys.bindings.map(\.id) == Array(1...14))
        try #require(HotKeys.count == 14 && HotKeys.names.count == 14)
        let physical = [kVK_ANSI_D, kVK_ANSI_K, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_Z,
                        kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_K, kVK_ANSI_4, kVK_ANSI_6, kVK_ANSI_P,
                        kVK_ANSI_F, kVK_ANSI_G]
        let labels = ["D", "K", "1", "2", "3", "Z", "W", "E", "K", "4", "6", "P", "F", "G"]
        let hyper = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        for (index, binding) in HotKeys.bindings.enumerated() {
            #expect(binding.keyCode == UInt32(physical[index]))
            #expect(binding.modifiers == (binding.id == 9 ? UInt32(controlKey | cmdKey) : hyper))
            let prefix = binding.id == 9 ? "Control + Command" : "Hyper"
            #expect(HotKeys.names[binding.id] == "\(prefix) + \(labels[index])")
        }
    }

    @Test func retryRegistersOnlyTheFailedZonePicker() {
        var installed: [UInt32: UInt32] = [:]
        var attempts: [UInt32] = []
        let failures = HotKeys.registerMissing(HotKeys.bindings, installed: &installed) { binding in
            attempts.append(binding.id)
            return binding.id == 14 ? nil : binding.id
        }
        #expect(failures == [14])
        #expect(attempts == HotKeys.bindings.map(\.id))
        #expect(installed.count == HotKeys.count - 1 && installed[14] == nil)
        #expect(ShortcutGuide(failures: failures).unavailable == ["Hyper + G"])

        attempts.removeAll()
        let remaining = HotKeys.registerMissing(HotKeys.bindings, installed: &installed) { binding in
            attempts.append(binding.id)
            return binding.id + 100
        }
        #expect(remaining.isEmpty && attempts == [14])
        for binding in HotKeys.bindings {
            #expect(installed[binding.id] == (binding.id == 14 ? 114 : binding.id))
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
        #expect(HotKeys.isValid([first, binding(2, kVK_ANSI_K, UInt32(controlKey | cmdKey))]))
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

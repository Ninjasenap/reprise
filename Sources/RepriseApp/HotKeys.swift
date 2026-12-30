import Carbon.HIToolbox
import Dispatch

/// Registers Reprise's global hot keys.
@MainActor
final class HotKeys {
    struct Binding: Equatable, Sendable {
        let id: UInt32
        let name: String
        let keyCode: UInt32
        let modifiers: UInt32
    }

    /// Control, Option, Shift, Command.
    nonisolated static let hyper = UInt32(controlKey | optionKey | shiftKey | cmdKey)

    // Virtual key codes identify physical ANSI positions, not layout-dependent characters.
    nonisolated static let bindings: [Binding] = [
        hyperBinding(1, "D", kVK_ANSI_D),
        hyperBinding(2, "K", kVK_ANSI_K),
        hyperBinding(3, "1", kVK_ANSI_1),
        hyperBinding(4, "2", kVK_ANSI_2),
        hyperBinding(5, "3", kVK_ANSI_3),
        hyperBinding(6, "Z", kVK_ANSI_Z),
        hyperBinding(7, "W", kVK_ANSI_W),
        hyperBinding(8, "E", kVK_ANSI_E),
        Binding(
            id: 9,
            name: "Control + Command + K",
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(controlKey | cmdKey)
        ),
        hyperBinding(10, "4", kVK_ANSI_4),
        hyperBinding(11, "6", kVK_ANSI_6),
        hyperBinding(12, "P", kVK_ANSI_P),
        hyperBinding(13, "F", kVK_ANSI_F),
        hyperBinding(14, "G", kVK_ANSI_G),
        hyperBinding(15, "B", kVK_ANSI_B),
        hyperBinding(16, "Tab", kVK_Tab)
    ]

    nonisolated static let names: [UInt32: String] = Dictionary(
        bindings.map { ($0.id, $0.name) },
        uniquingKeysWith: { first, _ in first }
    )

    nonisolated static var count: Int { bindings.count }

    private let registration = Registration()

    /// Rejects duplicate IDs, duplicate physical chords and reserved chords.
    /// Reserved are Hyper + V and the system app switcher, Command + Tab with or without Shift.
    nonisolated static func isValid(_ bindings: [Binding]) -> Bool {
        let ids = Set(bindings.map(\.id))
        let chords = Set(bindings.map { [$0.keyCode, $0.modifiers] })
        let appSwitcher = [UInt32(cmdKey), UInt32(shiftKey | cmdKey)]
        let usesReserved = bindings.contains {
            ($0.keyCode == UInt32(kVK_ANSI_V) && $0.modifiers == hyper)
                || ($0.keyCode == UInt32(kVK_Tab) && appSwitcher.contains($0.modifiers))
        }
        return ids.count == bindings.count && chords.count == bindings.count && !usesReserved
    }

    /// Registers only bindings without an installed handle. Existing handles are never replaced.
    /// Returns the IDs that are still missing, in binding order. Invalid bindings register nothing.
    nonisolated static func registerMissing<Handle>(
        _ bindings: [Binding],
        installed: inout [UInt32: Handle],
        register: (Binding) -> Handle?
    ) -> [UInt32] {
        let missing = bindings.filter { installed[$0.id] == nil }
        guard isValid(bindings) else { return missing.map(\.id) }

        var failures: [UInt32] = []
        for binding in missing {
            if let handle = register(binding) {
                installed[binding.id] = handle
            } else {
                failures.append(binding.id)
            }
        }
        return failures
    }

    /// Accepts only valid sets that contain every known ID exactly once, in registry order.
    nonisolated static func isComplete(_ candidate: [Binding]) -> Bool {
        candidate.map(\.id) == bindings.map(\.id) && isValid(candidate)
    }

    private nonisolated static func hyperBinding(_ id: UInt32, _ key: String, _ keyCode: Int) -> Binding {
        Binding(id: id, name: "Hyper + \(key)", keyCode: UInt32(keyCode), modifiers: hyper)
    }

    /// Replaces any previous registration. The action receives (id, true) on press and (id, false) on release.
    /// Returns the IDs that could not be registered. Capture the owner weakly in `action` to avoid a cycle.
    /// An invalid or incomplete set registers nothing and reports every known ID as missing.
    func install(
        bindings: [Binding] = HotKeys.bindings,
        _ action: @escaping (UInt32, Bool) -> Void
    ) -> [UInt32] {
        // The Carbon context can briefly outlive its owner during asynchronous teardown.
        registration.install(bindings: bindings) { [weak self] id, down in
            guard self != nil else { return }
            action(id, down)
        }
    }

    /// Retries only the missing hot keys and returns the IDs that still could not be registered.
    /// While the handler is installed, the original action stays in place and `action` is ignored.
    /// Otherwise this installs the currently configured bindings with `action`.
    func retry(_ action: @escaping (UInt32, Bool) -> Void) -> [UInt32] {
        guard registration.isInstalled else {
            return install(bindings: registration.bindings, action)
        }
        return registration.registerMissing()
    }

    /// Safe to call repeatedly, including from the action. Pending events are dropped.
    /// A key held during uninstall sends no release, so callers must cancel any held state.
    func uninstall() {
        registration.tearDown()
    }

    deinit {
        // The task keeps the callback context alive until Carbon has released it on the main actor.
        let registration = registration
        Task { @MainActor in
            registration.tearDown()
        }
    }

    /// Owns the Carbon handles and serves as the callback context.
    @MainActor
    private final class Registration {
        private static let signature: OSType = 0x5250_5253 // "RPRS"

        private let delivery = HotKeyDelivery()
        private var handler: EventHandlerRef?
        // Holds successful registrations only.
        private var hotKeys: [UInt32: EventHotKeyRef] = [:]

        // The configured set survives teardown so a later retry uses the same bindings.
        private(set) var bindings: [Binding] = HotKeys.bindings

        var isInstalled: Bool { handler != nil }

        func install(
            bindings: [Binding],
            _ action: @escaping (UInt32, Bool) -> Void
        ) -> [UInt32] {
            tearDown()
            self.bindings = bindings

            guard HotKeys.isComplete(bindings), installHandler() else {
                return HotKeys.bindings.map(\.id)
            }
            delivery.start(action)

            let failures = registerMissing()

            // Nothing can fire, so do not keep the handler or action.
            if hotKeys.isEmpty {
                tearDown()
            }
            return failures
        }

        /// Requires an installed handler. Leaves delivery and existing handles untouched.
        func registerMissing() -> [UInt32] {
            // Work on a copy so the callback can read `hotKeys` without an overlapping inout access.
            var installed = hotKeys
            let failures = HotKeys.registerMissing(bindings, installed: &installed) { binding in
                var hotKey: EventHotKeyRef?
                let status = RegisterEventHotKey(
                    binding.keyCode,
                    binding.modifiers,
                    EventHotKeyID(signature: Self.signature, id: binding.id),
                    GetApplicationEventTarget(),
                    0,
                    &hotKey
                )
                return status == noErr ? hotKey : nil
            }
            hotKeys = installed
            return failures
        }

        func tearDown() {
            delivery.stop()
            for hotKey in hotKeys.values {
                UnregisterEventHotKey(hotKey)
            }
            hotKeys.removeAll()

            if let handler {
                RemoveEventHandler(handler)
            }
            handler = nil
        }

        private func installHandler() -> Bool {
            let eventTypes = [kEventHotKeyPressed, kEventHotKeyReleased].map {
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
            }

            var newHandler: EventHandlerRef?
            let status = InstallEventHandler(
                GetApplicationEventTarget(),
                { _, event, userData in
                    guard let event, let userData else {
                        return OSStatus(eventNotHandledErr)
                    }

                    var hotKeyID = EventHotKeyID()
                    let status = GetEventParameter(
                        event,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hotKeyID
                    )
                    guard status == noErr else { return status }

                    // Only Sendable values cross into the isolated closure.
                    let signature = hotKeyID.signature
                    let id = hotKeyID.id
                    let kind = GetEventKind(event)
                    let occurred = HotKeys.pressTime(of: event)
                    let registration = Unmanaged<Registration>
                        .fromOpaque(userData)
                        .takeUnretainedValue()

                    // Carbon delivers application-target events on the main thread.
                    return MainActor.assumeIsolated {
                        registration.handle(signature: signature, id: id, kind: kind, occurred: occurred)
                    }
                },
                eventTypes.count,
                eventTypes,
                Unmanaged.passUnretained(self).toOpaque(),
                &newHandler
            )

            guard status == noErr, let newHandler else { return false }
            handler = newHandler
            return true
        }

        private func handle(signature: OSType, id: UInt32, kind: UInt32, occurred: TimeInterval?) -> OSStatus {
            guard signature == Self.signature, hotKeys[id] != nil else {
                return OSStatus(eventNotHandledErr)
            }

            switch kind {
            case UInt32(kEventHotKeyPressed):
                delivery.send(id, pressed: true, occurred: occurred)
            case UInt32(kEventHotKeyReleased):
                delivery.send(id, pressed: false, occurred: occurred)
            default:
                return OSStatus(eventNotHandledErr)
            }
            return noErr
        }
    }
}

extension HotKeys {
    /// When the key was pressed, in seconds since startup, or nil if the event does not say.
    ///
    /// Carbon makes a hot key event when the app takes it from the window server, and gives it the time of that
    /// moment. A press that waited there while Reprise was blocked therefore looks new. The event from the window
    /// server lies behind the Carbon event and keeps the time of the press. This was read from HIToolbox on
    /// macOS 27 and measured on events made in memory. Apple's headers say only that an event's time is when it
    /// occurred, so the Carbon time is used when nothing lies behind the event.
    nonisolated static func pressTime(of event: EventRef) -> TimeInterval? {
        pressTime(carbon: GetEventTime(event), underlying: CopyEventCGEvent(event)?.takeRetainedValue().timestamp)
    }

    /// The clock that events are stamped by. Apple silicon counts it in ticks of about 42 nanoseconds.
    struct EventClock: Equatable {
        var ticks: UInt64
        var nanosecondsPerTick: Double

        static var now: EventClock {
            var base = mach_timebase_info_data_t()
            let known = mach_timebase_info(&base) == KERN_SUCCESS && base.denom != 0
            return .init(ticks: mach_absolute_time(),
                         nanosecondsPerTick: known ? Double(base.numer) / Double(base.denom) : 1)
        }
    }

    /// `carbon` is in seconds since startup. Apple's headers give `underlying` in nanoseconds, but a stamp in clock
    /// ticks read that way would make every press look old. A stamp that the clock has already passed when counted
    /// in ticks is therefore read as ticks: no recent press counted in nanoseconds is that small.
    nonisolated static func pressTime(carbon: TimeInterval, underlying: UInt64?,
                                      clock: EventClock = .now) -> TimeInterval? {
        let made = carbon.isFinite && carbon > 0 ? carbon : nil
        guard let underlying, underlying > 0 else { return made }
        let length = underlying <= clock.ticks ? clock.nanosecondsPerTick : 1
        let pressed = TimeInterval(underlying) * length / 1_000_000_000
        // A press cannot be later than the event made from it. If it seems to be, the two do not share a clock.
        if let made, pressed > made + 0.05 { return made }
        return pressed
    }
}

/// Whether a press has waited too long to be carried out. A press made while Reprise could not answer is not what
/// the user wants when Reprise is back: nothing was seen to happen, and the user has pressed again or moved on.
/// Carried out late, two presses of Hyper + W count as a confirmed unlink.
struct PressAge {
    /// Longer than Reprise normally takes to answer a key, and shorter than the time before somebody presses again.
    static let limit: TimeInterval = 0.5
    /// An occasion lasts this long from its first old press. An old press after that begins the next occasion, also
    /// when the key was pressed all the while: someone whose key does nothing presses it again and again.
    static let apart: TimeInterval = 1
    /// After this many occasions in a row, with no press in time between them, the times are not trusted.
    static let occasions = 3

    private var count = 0
    private var latest: TimeInterval?

    /// Both times are in seconds since startup, and `now` is when the press is handled. A press whose age cannot
    /// be trusted is never dropped, since that would leave the keys dead.
    mutating func drops(occurred: TimeInterval?, now: TimeInterval) -> Bool {
        guard let occurred, occurred.isFinite, occurred > 0, now.isFinite else { return false }
        let age = now - occurred
        // A press from the future says that the two times do not share a clock.
        guard age >= 0 else { return false }
        guard age > Self.limit else {
            count = 0
            latest = nil
            return false
        }
        // Counted from the occasion's first press. Counted from its latest, presses in a steady stream would be one
        // occasion without end, and the keys would stay dead for as long as the user kept trying.
        if latest.map({ now - $0 > Self.apart }) ?? true {
            count += 1
            latest = now
        }
        // If every press looks old, the clocks disagree. The keys then work again by themselves.
        return count <= Self.occasions
    }
}

/// Delivers events in FIFO order after the Carbon callback has returned.
@MainActor
final class HotKeyDelivery {
    private var action: ((UInt32, Bool) -> Void)?
    private var heldToggles: Set<UInt32> = []
    private var generation: UInt64 = 0
    private let now: () -> TimeInterval
    private var age = PressAge()

    /// `now` is in seconds since startup, like the time of a Carbon event.
    init(now: @escaping () -> TimeInterval = { GetCurrentEventTime() }) { self.now = now }

    func start(_ action: @escaping (UInt32, Bool) -> Void) {
        stop()
        self.action = action
    }

    /// Invalidates every event that is still queued.
    func stop() {
        generation &+= 1
        heldToggles.removeAll()
        action = nil
    }

    /// `occurred` is when the key was pressed or released, in seconds since startup. A press that has waited longer
    /// than `PressAge.limit` when its turn comes is dropped. A release is always delivered, so that nothing stays
    /// held.
    func send(_ id: UInt32, pressed: Bool, occurred: TimeInterval? = nil) {
        guard action != nil else { return }
        // A held key must not bounce between workspaces, reopen the zone picker or race through windows.
        if id == 14 || id == 15 || id == 16 {
            if pressed {
                guard heldToggles.insert(id).inserted else { return }
            } else {
                heldToggles.remove(id)
            }
        }
        let generation = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == generation else { return }
            // Judged here and not on arrival: the wait behind an earlier key counts as well.
            if pressed, self.age.drops(occurred: occurred, now: self.now()) { return }
            self.action?(id, pressed)
        }
    }
}

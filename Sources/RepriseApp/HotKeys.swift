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
                    let registration = Unmanaged<Registration>
                        .fromOpaque(userData)
                        .takeUnretainedValue()

                    // Carbon delivers application-target events on the main thread.
                    return MainActor.assumeIsolated {
                        registration.handle(signature: signature, id: id, kind: kind)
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

        private func handle(signature: OSType, id: UInt32, kind: UInt32) -> OSStatus {
            guard signature == Self.signature, hotKeys[id] != nil else {
                return OSStatus(eventNotHandledErr)
            }

            switch kind {
            case UInt32(kEventHotKeyPressed):
                delivery.send(id, pressed: true)
            case UInt32(kEventHotKeyReleased):
                delivery.send(id, pressed: false)
            default:
                return OSStatus(eventNotHandledErr)
            }
            return noErr
        }
    }
}

/// Delivers events in FIFO order after the Carbon callback has returned.
@MainActor
final class HotKeyDelivery {
    private var action: ((UInt32, Bool) -> Void)?
    private var heldToggles: Set<UInt32> = []
    private var generation: UInt64 = 0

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

    func send(_ id: UInt32, pressed: Bool) {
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
            self.action?(id, pressed)
        }
    }
}

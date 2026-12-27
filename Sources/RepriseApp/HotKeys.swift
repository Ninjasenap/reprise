import Carbon.HIToolbox

/// Registers Reprise's Hyper (Control, Option, Command, Shift) hot keys.
@MainActor
final class HotKeys {
    private let registration = Registration()

    /// Replaces any previous registration. The action receives (id, true) on press and (id, false) on release.
    /// Returns the IDs that could not be registered. Capture the owner weakly in `action` to avoid a cycle.
    func install(_ action: @escaping (UInt32, Bool) -> Void) -> [UInt32] {
        registration.install(action)
    }

    /// Safe to call repeatedly, including from the action.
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

        // Virtual key codes identify physical ANSI positions, not layout-dependent characters.
        private static let bindings: [(id: UInt32, keyCode: Int)] = [
            (1, kVK_ANSI_D),
            (2, kVK_ANSI_K),
            (3, kVK_ANSI_1),
            (4, kVK_ANSI_2),
            (5, kVK_ANSI_3),
            (6, kVK_ANSI_Z),
            (7, kVK_ANSI_W),
            (8, kVK_ANSI_E)
        ]

        private var action: ((UInt32, Bool) -> Void)?
        private var handler: EventHandlerRef?
        private var hotKeys: [EventHotKeyRef] = []

        func install(_ action: @escaping (UInt32, Bool) -> Void) -> [UInt32] {
            tearDown()

            guard installHandler() else {
                return Self.bindings.map { $0.id }
            }
            self.action = action

            let modifiers = UInt32(controlKey | optionKey | cmdKey | shiftKey)
            var failures: [UInt32] = []

            for binding in Self.bindings {
                var hotKey: EventHotKeyRef?
                let status = RegisterEventHotKey(
                    UInt32(binding.keyCode),
                    modifiers,
                    EventHotKeyID(signature: Self.signature, id: binding.id),
                    GetApplicationEventTarget(),
                    0,
                    &hotKey
                )
                if status == noErr, let hotKey {
                    hotKeys.append(hotKey)
                } else {
                    failures.append(binding.id)
                }
            }

            // Nothing can fire, so do not keep the handler or action.
            if hotKeys.isEmpty {
                tearDown()
            }
            return failures
        }

        func tearDown() {
            for hotKey in hotKeys {
                UnregisterEventHotKey(hotKey)
            }
            hotKeys.removeAll()

            if let handler {
                RemoveEventHandler(handler)
            }
            handler = nil
            action = nil
        }

        private func installHandler() -> Bool {
            let eventTypes = [
                EventTypeSpec(
                    eventClass: OSType(kEventClassKeyboard),
                    eventKind: UInt32(kEventHotKeyPressed)
                ),
                EventTypeSpec(
                    eventClass: OSType(kEventClassKeyboard),
                    eventKind: UInt32(kEventHotKeyReleased)
                )
            ]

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
            guard signature == Self.signature,
                  Self.bindings.contains(where: { $0.id == id }),
                  let action
            else {
                return OSStatus(eventNotHandledErr)
            }

            switch kind {
            case UInt32(kEventHotKeyPressed):
                action(id, true)
            case UInt32(kEventHotKeyReleased):
                action(id, false)
            default:
                return OSStatus(eventNotHandledErr)
            }
            return noErr
        }
    }
}

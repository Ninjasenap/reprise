import Foundation

extension ProjectBrowser {
    /// An in-memory observation for review. It grants no permission by itself.
    package struct Preview: Sendable {
        package enum Mode: Equatable, Sendable {
            case launch, send, reuse, recovered, uncertain
        }

        package let mode: Mode
        private let owner: UUID
        private let project: UUID
        // Kept for a terminated session, so it never matches an absent one.
        private let session: UUID?

        @MainActor
        init(
            owner: UUID,
            project: UUID,
            delivery: BrowserDelivery?,
            terminated: Bool,
            busy: Bool = false
        ) {
            self.owner = owner
            self.project = project
            session = delivery?.identity
            if busy {
                mode = .uncertain
            } else if let delivery, !terminated {
                mode = delivery.previewMode
            } else {
                mode = .launch
            }
        }

        func requireMatch(_ current: Preview) throws {
            guard mode != .uncertain else { throw Failure.uncertain }
            guard owner == current.owner,
                  project == current.project,
                  session == current.session,
                  mode == current.mode
            else { throw Failure.changed }
        }

        /// A live process can outlast the reviewed window. Inspect it only after
        /// consent. A launch still awaiting its first window has no cache yet.
        func checkWindow(_ isAlive: () -> Bool?) throws {
            guard mode != .launch else { return }
            if let alive = isAlive() {
                guard alive else { throw Failure.window }
            } else if mode != .send {
                throw Failure.window
            }
        }

        /// Only a launch decision may fall through to profile creation.
        func cached<Session>(_ session: Session?, for expected: Preview?) throws -> Session? {
            try expected?.requireMatch(self)
            if mode == .launch { return nil }
            guard let session else { throw Failure.changed }
            return session
        }
    }
}

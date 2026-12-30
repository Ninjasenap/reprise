import Foundation
import RepriseCore

/// Neither case issued an AX write. Only known ineligibility permits a per-window fallback. After `notAttempted`
/// the app is in an unknown state, for example hidden by the user just now or not answering, and is left as it is.
package enum VisibilityFailure: LocalizedError {
    case ineligible
    case notAttempted

    package var errorDescription: String? {
        switch self {
        case .ineligible: "Alla fönster i appen kan inte döljas tillsammans."
        case .notAttempted: "Reprise kunde inte bekräfta appens fönster. Kontrollera dolda appar och försök igen."
        }
    }
}

/// Keep eligibility separate from issuing and confirming the write. A timeout after
/// the setter must never turn into permission to issue a different request.
enum VisibilityPreflight {
    @MainActor
    static func application<Handle>(
        hiding: Bool,
        candidate: () throws -> Bool,
        surfaces: () throws -> Bool,
        recheck: () throws -> Void,
        verified: () throws -> Handle
    ) throws -> Handle {
        // Reveal needs only the original process. Its windows may have changed.
        guard hiding else {
            // The caller writes only after this returns, so a failure here proves that nothing was sent.
            do { return try verified() } catch { throw UnissuedChange(cause: error) }
        }
        let eligible: Bool
        do { eligible = try candidate() }
        catch { throw VisibilityFailure.notAttempted }
        guard eligible else { throw VisibilityFailure.ineligible }

        // A missing surface may be a manual hide during the scan. Verify the app
        // and its exact window set again before allowing even a Dock fallback.
        let scan = Result { try surfaces() }
        let application: Handle
        let exact: Bool
        do {
            try recheck()
            application = try verified()
            exact = try scan.get()
        } catch { throw VisibilityFailure.notAttempted }
        guard exact else { throw VisibilityFailure.ineligible }
        return application
    }
}

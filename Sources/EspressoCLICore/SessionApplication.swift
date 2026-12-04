import Foundation

/// Reconcile logical sessions with the app's physical assertion/lid state.
/// Cleanup failures stay recorded until a successful reconciliation. Explicit
/// stop always retries, even if an earlier stop already removed the sessions.
final class SessionApplication {
    private let apply: (SessionSnapshot) throws -> Void
    private var attemptedRevision: UInt64?
    private(set) var pendingError: Error?

    init(apply: @escaping (SessionSnapshot) throws -> Void) { self.apply = apply }

    func reconcile(_ sessions: SharedSessions, force: Bool = false) throws {
        guard force || attemptedRevision != sessions.revision else { return }
        do {
            try apply(sessions.snapshot)
            attemptedRevision = sessions.revision
            pendingError = nil
        } catch {
            let requestError = error
            sessions.stop(id: nil)
            do {
                try apply(sessions.snapshot)
                pendingError = nil
            } catch {
                pendingError = error
            }
            // Avoid continuously retrying sudo or reopening alerts on every
            // 100 ms timer tick. A repeated explicit stop always retries.
            attemptedRevision = sessions.revision
            throw requestError
        }
    }
}

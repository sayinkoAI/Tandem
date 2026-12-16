import Foundation

enum WakeRetry {
    // Attempts are counted in 250 ms polls. Stop requesting focus after
    // three tries and leave the rest of the timeout for a manual handoff.
    static func shouldActivate(at poll: Int) -> Bool {
        poll == 0 || poll == 4 || poll == 12
    }

    /// Only wrap opening the app. Never repeat a paste or a Return.
    @MainActor
    static func launch<T>(
        delay: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        note: (String) -> Void, attempt: () async throws -> T
    ) async throws -> T {
        for backoff in [1, 2] {
            do { return try await attempt() }
            catch is CancellationError { throw CancellationError() }
            catch {
                note("Skydive launch failed. Retrying in \(backoff) s.")
                try await delay(.seconds(backoff))
            }
        }
        return try await attempt()
    }
}

import Foundation

/// Spaces out consecutive calls to `waitTurn()` so callers never fire more than
/// once per `interval`. Used to respect provider rate limits (e.g. MusicBrainz's
/// 1 req/sec policy) without callers having to track timing themselves.
/// Each caller reserves its slot before suspending, so concurrent callers are
/// spaced by `interval`; a cancelled waiter throws `CancellationError`.
public actor RateLimiter {
    private let interval: TimeInterval
    private let now: @Sendable () -> TimeInterval
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var lastSlot: TimeInterval?

    public init(
        interval: TimeInterval,
        now: @escaping @Sendable () -> TimeInterval,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        self.interval = interval
        self.now = now
        self.sleep = sleep
    }

    public init(interval: TimeInterval) {
        self.init(
            interval: interval,
            now: { Date().timeIntervalSinceReferenceDate },
            sleep: { try await Task.sleep(for: .seconds($0)) }
        )
    }

    public func waitTurn() async throws {
        try Task.checkCancellation()
        let current = now()
        let previous = lastSlot
        let slot = previous.map { max(current, $0 + interval) } ?? current
        lastSlot = slot
        let delay = slot - current
        guard delay > 0 else { return }
        do {
            try await sleep(delay)
        } catch {
            // Give the slot back if nobody queued behind it, so a cancelled
            // waiter does not delay the next caller.
            if lastSlot == slot { lastSlot = previous }
            throw error
        }
    }
}

import Foundation
import Testing
@testable import TagSources

@Test func rateLimiterSpacesRequests() async throws {
    let clock = Clock()
    let slept = Recorder()
    let limiter = RateLimiter(
        interval: 1.0,
        now: { clock.value },
        sleep: { await slept.record($0) }
    )
    try await limiter.waitTurn() // first: no wait
    clock.value = 0.3
    try await limiter.waitTurn() // 0.7s since last fire → sleep ~0.7
    let waits = await slept.values
    #expect(waits.count == 1)
    #expect(abs(waits[0] - 0.7) < 0.001)
}

/// Mutable clock stand-in. `now`/`sleep` closures run synchronously on the
/// actor's turn (no concurrent access), so `@unchecked Sendable` is safe here.
final class Clock: @unchecked Sendable {
    var value = 0.0
}

actor Recorder { var values: [Double] = []; func record(_ v: Double) {
    values.append(v)
} }

@Test func rateLimiterReservesSlotsForConcurrentCallers() async throws {
    let clock = Clock()
    let slept = Recorder()
    let limiter = RateLimiter(
        interval: 1.0,
        now: { clock.value },
        sleep: { await slept.record($0) }
    )
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0 ..< 3 {
            group.addTask { try await limiter.waitTurn() }
        }
        try await group.waitForAll()
    }
    // Fire times relative to now: 0 (no sleep), 1 s and 2 s.
    let waits = await slept.values.sorted()
    #expect(waits.count == 2)
    #expect(abs(waits[0] - 1.0) < 0.001)
    #expect(abs(waits[1] - 2.0) < 0.001)
}

@Test func rateLimiterCancelledWaiterThrowsAndReleasesItsSlot() async throws {
    let clock = Clock()
    let slept = Recorder()
    let limiter = RateLimiter(
        interval: 1.0,
        now: { clock.value },
        sleep: { seconds in
            await slept.record(seconds)
            try await Task.sleep(for: .seconds(60))
        }
    )
    try await limiter.waitTurn() // first: no wait
    let waiter = Task { try await limiter.waitTurn() }
    // Let the waiter reserve its slot and start sleeping.
    while await slept.values.isEmpty {
        await Task.yield()
    }
    waiter.cancel()
    await #expect(throws: CancellationError.self) { try await waiter.value }

    // The cancelled waiter's slot is released: the next caller waits the
    // plain 1 s after the first, not 2 s.
    let next = Task { try await limiter.waitTurn() }
    while await slept.values.count < 2 {
        await Task.yield()
    }
    next.cancel()
    _ = try? await next.value
    let waits = await slept.values
    #expect(abs(waits[1] - 1.0) < 0.001)
}

@Test func rateLimiterAlreadyCancelledCallerThrowsWithoutSleeping() async {
    let slept = Recorder()
    let limiter = RateLimiter(interval: 1.0, now: { 0 }, sleep: { await slept.record($0) })
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await limiter.waitTurn()
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await slept.values.isEmpty)
}

// Packages/FocusFinderKit/Sources/FocusCore/TelescopeClock.swift
//
// Purpose:
//   The time that moves and pictures run on: the Mac's, or a virtual one for tests.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Synchronization

/// A clock that moves and pictures are timed with.
public protocol TelescopeClock: Sendable {
    /// The time in seconds since some moment in the past.
    var now: Double { get }

    /// Waits.
    /// - Parameter seconds: How long. Negative values count as 0.
    /// - Throws: `CancellationError` when the task is cancelled.
    func sleep(_ seconds: Double) async throws
}

/// The Mac's own time.
public struct SystemClock: TelescopeClock {
    /// When the clock was made.
    private let origin = ContinuousClock.now

    /// A clock that starts at 0.
    public init() {}

    /// The seconds since the clock was made.
    public var now: Double { (ContinuousClock.now - origin) / .seconds(1) }

    /// Waits.
    /// - Parameter seconds: How long. Negative values count as 0.
    /// - Throws: `CancellationError` when the task is cancelled.
    public func sleep(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(max(seconds, 0))) }
}

/// Time that passes only while something sleeps, and then at once. Timed moves are exact and tests take no time.
/// It suits code that does one thing after another; two tasks that sleep at the same time would add up.
public final class VirtualClock: TelescopeClock {
    /// The time in seconds.
    private let time = Mutex(0.0)

    /// A clock that starts at 0.
    public init() {}

    /// The time in seconds.
    public var now: Double { time.withLock { $0 } }

    /// Moves the time on.
    /// - Parameter seconds: By how much. Negative values count as 0.
    /// - Throws: `CancellationError` when the task is cancelled.
    public func sleep(_ seconds: Double) async throws {
        try Task.checkCancellation()
        time.withLock { $0 += max(seconds, 0) }
        await Task.yield()
        try Task.checkCancellation()
    }
}

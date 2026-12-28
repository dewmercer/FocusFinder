// Packages/FocusFinderKit/Sources/Telescope/MountMover.swift
//
// Purpose:
//   Makes timed moves of the mount, each of which ends with a stop whatever happens.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import HandControl

/// Turns the mount's axes for a given time.
public actor MountMover {
    /// How many times a stop is sent until the hand control confirms it.
    private static let stopAttempts = 3

    /// The hand control.
    private let handControl: HandControl
    /// The clock that moves are timed with.
    private let clock: any TelescopeClock
    /// The axes that were told to move and haven't confirmed a stop since.
    public private(set) var mayBeMoving: Set<Axis> = []
    /// Which way each axis moved last, or nil when it isn't known which side of the gears engages.
    public private(set) var lastDirection = PerAxis<Direction?>(azimuth: nil, altitude: nil)

    /// The latest move, also when it was cut short; nil before the first.
    public private(set) var lastMove: AxisMove?
    /// How many moves there were.
    public private(set) var moveCount = 0

    /// A mover.
    /// - Parameters:
    ///   - handControl: The hand control.
    ///   - clock: The clock that moves are timed with.
    public init(handControl: HandControl, clock: any TelescopeClock) {
        self.handControl = handControl
        self.clock = clock
    }

    /// Makes a move and waits until it is over. The axis is stopped also when the move fails or is cancelled.
    /// - Parameter move: The move. It may last at most `AxisMove.longest`.
    /// - Throws: `TelescopeError.stopNotConfirmed` when the axis may still be moving, `HandControlError` when the
    ///   move couldn't be started, or `CancellationError`.
    public func perform(_ move: AxisMove) async throws {
        precondition(move.seconds <= AxisMove.longest)
        try Task.checkCancellation()
        let before = lastDirection[move.axis]
        lastDirection[move.axis] = move.direction
        lastMove = move
        moveCount += 1
        mayBeMoving.insert(move.axis)
        let result: Result<Void, any Error>
        do {
            let start = clock.now
            try await handControl.move(move.axis, move.direction, rate: move.rate)
            // Starting and stopping take about equally long, so the wait makes up for one of them.
            try await clock.sleep(move.seconds - (clock.now - start))
            result = .success(())
        } catch {
            result = .failure(error)
            // Cut short, the move may have ended before the gears engaged.
            if before != move.direction { lastDirection[move.axis] = nil }
        }
        // An actor's call goes through even in a cancelled task, so the stop is always sent.
        guard await stop(move.axis) else { throw TelescopeError.stopNotConfirmed }
        try result.get()
    }

    /// Stops both axes.
    /// - Returns: Whether the hand control confirmed both stops.
    public func stopAll() async -> Bool {
        let azimuth = await stop(.azimuth)
        let altitude = await stop(.altitude)
        return azimuth && altitude
    }

    /// Stops an axis.
    /// - Parameter axis: The axis.
    /// - Returns: Whether the hand control confirmed it.
    private func stop(_ axis: Axis) async -> Bool {
        for _ in 0..<Self.stopAttempts where (try? await handControl.stop(axis)) != nil {
            mayBeMoving.remove(axis)
            return true
        }
        return false
    }
}

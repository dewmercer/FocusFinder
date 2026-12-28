// Packages/FocusFinderKit/Sources/Telescope/Centerer.swift
//
// Purpose:
//   Brings a star to the center and leaves the gears engaged in the finish directions.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore

/// Centers the star that the watcher follows.
public struct Centerer: Sendable {
    /// How long the star's drift is watched first, in seconds.
    private static let driftTime = 1.0
    /// How many times in a row the star may fail to get clearly closer.
    private static let allowedFailures = 5
    /// What the distance has to shrink to for the star to have got clearly closer.
    private static let clearProgress = 0.9
    /// How long measuring is assumed to take until it is known, in seconds.
    private static let usualOverhead = 0.5
    /// How much of the way the first move goes when the star is far from the center, and how far at most, as a
    /// fraction of the picture's shorter side. Even going three times as far, the star is then found again.
    private static let firstPart = (ofWay: 0.35, ofPicture: 0.15)
    /// From which distance on a star is far from the center, as a fraction of the picture's shorter side.
    private static let farAway = 0.1
    /// How far a move has to shift the star to learn from it, in pixels.
    private static let instructiveShift = 10.0
    /// How many times further or less far than expected the star may have moved to learn from it.
    private static let believable = 0.2...5.0

    /// Moves the mount.
    private let mover: MountMover
    /// Watches the star.
    private let watcher: StarWatcher
    /// How the mount moves the star.
    private let calibration: MountCalibration

    /// A centerer.
    /// - Parameters:
    ///   - mover: Moves the mount.
    ///   - watcher: Watches the star. It must be following one.
    ///   - calibration: How the mount moves the star.
    public init(mover: MountMover, watcher: StarWatcher, calibration: MountCalibration) {
        self.mover = mover
        self.watcher = watcher
        self.calibration = calibration
    }

    /// Centers the star.
    /// - Parameters:
    ///   - finish: The direction of each axis's last move.
    ///   - tolerance: How far from the center the star may end up, in pixels. Valid range: above 0.
    /// - Throws: `TelescopeError` when the star is lost or doesn't get closer, `HandControlError`, `CameraError`, or
    ///   `CancellationError`.
    public func center(finish: PerAxis<Direction>, tolerance: Double) async throws {
        try await watcher.measureDrift(seconds: Self.driftTime)
        // How far left-right moves shift a star depends on how high the telescope points, so the calibration is only
        // a start. Each move shows how far the star really goes.
        var calibration = calibration
        var hasLearned = false
        var overhead = Self.usualOverhead
        var closest = Double.infinity
        var failures = 0
        let center = await watcher.center
        let drift = await watcher.drift
        var sighting = try await watcher.measure()
        while true {
            let offset = sighting.position - center
            let last = await mover.lastDirection
            let plan = Plan(calibration: calibration, finish: finish, lastDirection: last, tolerance: tolerance)
            if plan.moves(offset: offset).isEmpty { return }

            failures = offset.length < Self.clearProgress * closest ? 0 : failures + 1
            closest = min(closest, offset.length)
            guard failures <= Self.allowedFailures else { throw TelescopeError.notConverging }

            // Far away, a first part of the way shows how far the star goes, so that it doesn't leave the picture.
            let side = await watcher.shorterSide
            let isFirstPart = !hasLearned && offset.length > Self.farAway * side
            let part =
                isFirstPart ? min(Self.firstPart.ofWay, Self.firstPart.ofPicture * side / offset.length) : 1
            let shift = offset * -part
            // Allow for the drift until the next measurement, whose time depends on the moves themselves.
            var moves = plan.moves(offset: shift * -1 + drift * overhead)
            for _ in 0..<3 { moves = plan.moves(offset: shift * -1 + drift * (overhead + Self.duration(moves))) }
            let wait = overhead + Self.duration(moves)
            for move in moves { try await mover.perform(move) }
            await watcher.expect(at: sighting.position + shift, isUncertain: isFirstPart)

            let next = try await watcher.measure()
            let elapsed = next.time - sighting.time
            if let learned = Self.learned(
                from: next.position - sighting.position - drift * elapsed, planned: shift - drift * wait,
                calibration: calibration)
            {
                calibration = learned
                hasLearned = true
            }
            overhead = max(elapsed - Self.duration(moves), 0)
            sighting = next
        }
    }

    /// Everything but the star's place that moves are planned from.
    private struct Plan {
        /// How the mount moves the star.
        let calibration: MountCalibration
        /// The direction of each axis's last move.
        let finish: PerAxis<Direction>
        /// Which way each axis moved last.
        let lastDirection: PerAxis<Direction?>
        /// How far from its goal the star may end up, in pixels.
        let tolerance: Double

        /// Plans the moves that bring a star to its goal.
        /// - Parameter offset: Where the star is, from its goal, in pixels.
        /// - Returns: The moves.
        func moves(offset: Vector2) -> [AxisMove] {
            CenteringPlanner.moves(
                offset: offset, calibration: calibration, finish: finish, lastDirection: lastDirection,
                tolerance: tolerance)
        }
    }

    /// How long moves take together.
    /// - Parameter moves: The moves.
    /// - Returns: The time in seconds.
    private static func duration(_ moves: [AxisMove]) -> Double { moves.reduce(0) { $0 + $1.seconds } }

    /// Corrects the calibration by what a move really did.
    /// - Parameters:
    ///   - shift: How far the star moved without its drift, in pixels.
    ///   - planned: How far it should have.
    ///   - calibration: The calibration that the move was planned with.
    /// - Returns: The corrected calibration, or nil when the move was too short to learn from.
    private static func learned(
        from shift: Vector2, planned: Vector2, calibration: MountCalibration
    ) -> MountCalibration? {
        guard let real = calibration.motion(for: shift), let wanted = calibration.motion(for: planned) else {
            return nil
        }
        var learned: MountCalibration?
        for axis in Axis.allCases where abs(wanted[axis]) * calibration.response[axis].length > instructiveShift {
            let factor = real[axis] / wanted[axis]
            guard believable.contains(factor) else { continue }
            var changed = learned ?? calibration
            changed.response[axis] = calibration.response[axis] * factor
            learned = changed
        }
        return learned
    }
}

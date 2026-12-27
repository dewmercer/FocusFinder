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
        var overhead = Self.usualOverhead
        var closest = Double.infinity
        var failures = 0
        var sighting = try await watcher.measure()
        while true {
            let center = await watcher.center
            let drift = await watcher.drift
            let last = await mover.lastDirection
            /// Plans the moves for a star that drifts on.
            /// - Parameter seconds: For how long it drifts.
            /// - Returns: The moves.
            func plan(after seconds: Double) -> [AxisMove] {
                CenteringPlanner.moves(
                    offset: sighting.position + drift * seconds - center, calibration: calibration, finish: finish,
                    lastDirection: last, tolerance: tolerance)
            }
            if plan(after: 0).isEmpty { return }

            let distance = (sighting.position - center).length
            failures = distance < Self.clearProgress * closest ? 0 : failures + 1
            closest = min(closest, distance)
            guard failures <= Self.allowedFailures else { throw TelescopeError.notConverging }

            // Aim at where the star will be when it is measured next.
            let firstTry = plan(after: overhead).reduce(0) { $0 + $1.seconds }
            let moves = plan(after: overhead + firstTry)
            for move in moves { try await mover.perform(move) }
            await watcher.expect(at: center)
            let next = try await watcher.measure()
            overhead = max(next.time - sighting.time - moves.reduce(0) { $0 + $1.seconds }, 0)
            sighting = next
        }
    }
}

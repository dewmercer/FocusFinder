// Packages/FocusFinderKit/Sources/Telescope/Calibrator.swift
//
// Purpose:
//   Learns how the mount moves the stars in the picture, and how much backlash it has.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore

/// Calibrates the mount by nudging it while watching a star.
///
/// The steps are judged by what the star does and not by fixed distances, because the same turn moves the star
/// many times further in the picture of a long telescope than of a short one.
public struct Calibrator: Sendable {
    /// How long the star's drift is watched before each axis, in seconds.
    private static let driftTime = 1.5
    /// The size of the steps that use up the backlash, in arcseconds: the first and the largest.
    private static let steps = (first: 10.0, largest: 40.0)
    /// How far an axis turns before it counts as stuck, in arcseconds.
    private static let longestSearch = 900.0
    /// How far the star has to move to have clearly moved, in pixels.
    private static let clearMove = 3.0
    /// How far the star moves to measure the speed, as a fraction of the picture's shorter side.
    private static let measuredMove = 0.2
    /// The longest move that measures the speed, in arcseconds.
    private static let longestMeasuredMove = 400.0
    /// The short move that tells how long the one must be that measures the speed, in arcseconds.
    private static let probe = 10.0
    /// How close to the picture's edge the star may be moved, as a fraction of the picture's shorter side.
    private static let margin = 0.08

    /// Moves the mount.
    private let mover: MountMover
    /// Watches the star.
    private let watcher: StarWatcher

    /// A calibrator.
    /// - Parameters:
    ///   - mover: Moves the mount.
    ///   - watcher: Watches the star.
    public init(mover: MountMover, watcher: StarWatcher) {
        self.mover = mover
        self.watcher = watcher
    }

    /// Calibrates both axes with the star nearest the center, and brings the star back afterwards.
    /// - Parameter progress: Gets a line for the user whenever something new begins.
    /// - Returns: The calibration.
    /// - Throws: `TelescopeError` when there is no star, it is lost or it doesn't move as it should;
    ///   `HandControlError`, `CameraError`, or `CancellationError`.
    public func run(progress: @Sendable (String) async -> Void) async throws -> MountCalibration {
        try await watcher.followStarNearestCenter()
        await progress("Calibrating left and right…")
        let azimuth = try await calibrate(.azimuth)
        await progress("Calibrating up and down…")
        let altitude = try await calibrate(.altitude)
        let calibration = MountCalibration(
            response: PerAxis(azimuth: azimuth.response, altitude: altitude.response),
            backlash: PerAxis(azimuth: azimuth.backlash, altitude: altitude.backlash))
        guard calibration.isUsable else { throw TelescopeError.sameDirection }
        await progress("Bringing the star back…")
        let center = await watcher.center
        if let motion = calibration.motion(for: center - (try await watcher.measure().position)) {
            for axis in Axis.allCases {
                try await turn(axis, by: motion[axis], backlash: calibration.backlash[axis])
            }
        }
        return calibration
    }

    /// Calibrates an axis.
    /// - Parameter axis: The axis.
    /// - Returns: How far the star moves for each arcsecond, in pixels, and the backlash in arcseconds.
    /// - Throws: As `run`.
    private func calibrate(_ axis: Axis) async throws -> (response: Vector2, backlash: Double) {
        try await watcher.measureDrift(seconds: Self.driftTime)
        // Each measurement is also the start of the next move. An untracked star drifts away, so time counts.
        // Forward until the star follows: from then on the gears are engaged.
        let engaged = try await turnUntilStarMoves(axis, .positive, from: try await watcher.measure()).end

        // A short move tells how long the one must be that measures the speed.
        let probed = try await shift(from: engaged) { try await turn(axis, .positive, by: Self.probe) }
        guard probed.moved.length > 0 else { throw TelescopeError.barelyMoved(axis) }
        let wanted = min(
            Self.measuredMove * (await watcher.shorterSide),
            await room(from: probed.end.position, toward: probed.moved))
        let distance = min(
            max(wanted, Self.clearMove) * Self.probe / probed.moved.length, Self.longestMeasuredMove)
        let measured = try await shift(from: probed.end) { try await turn(axis, .positive, by: distance) }
        guard measured.moved.length >= Self.clearMove / 2 else { throw TelescopeError.barelyMoved(axis) }
        let response = measured.moved * (1 / distance)

        // Backward until the star follows: the motor's way without the star's is the backlash.
        let back = try await turnUntilStarMoves(axis, .negative, from: measured.end)
        let backlash = max(back.turned - back.moved.length / response.length, 0)

        // Back toward the center, as far as this axis can.
        let offset = await watcher.center - back.end.position
        let way = (offset.x * response.x + offset.y * response.y) / (response.length * response.length)
        try await turn(axis, by: way, backlash: backlash)
        return (response, backlash)
    }

    /// How far the star may move before it gets close to the picture's edge.
    /// - Parameters:
    ///   - position: Where it is, in pixels.
    ///   - direction: Which way it moves; any length above 0.
    /// - Returns: The distance in pixels; 0 or less when it is there already.
    private func room(from position: Vector2, toward direction: Vector2) async -> Double {
        let margin = Self.margin * (await watcher.shorterSide)
        let size = await watcher.center * 2
        /// The room along one side of the picture.
        /// - Parameters:
        ///   - place: Where the star is along that side.
        ///   - part: The part of its way that goes along that side, from -1 to 1.
        ///   - length: The side's length.
        /// - Returns: The distance in pixels, along the star's way.
        func room(_ place: Double, _ part: Double, _ length: Double) -> Double {
            if part == 0 { return .infinity }
            return part > 0 ? (length - margin - place) / part : (margin - place) / part
        }
        return min(
            room(position.x, direction.x / direction.length, size.x),
            room(position.y, direction.y / direction.length, size.y))
    }

    /// Turns an axis step by step until the star moves.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - direction: Which way.
    ///   - start: The star before the first step.
    /// - Returns: How far the motor turned in arcseconds, how the star moved in pixels, and the star afterwards.
    /// - Throws: `TelescopeError.barelyMoved` when it doesn't move, and as `run`.
    private func turnUntilStarMoves(
        _ axis: Axis, _ direction: Direction, from start: Sighting
    ) async throws -> (turned: Double, moved: Vector2, end: Sighting) {
        var step = Self.steps.first
        var turned = 0.0
        var moved = Vector2.zero
        var sighting = start
        while turned < Self.longestSearch {
            let distance = step
            let result = try await shift(from: sighting) { try await turn(axis, direction, by: distance) }
            sighting = result.end
            moved += result.moved
            turned += distance
            if moved.length >= Self.clearMove { return (turned, moved, sighting) }
            step = min(step * 2, Self.steps.largest)
        }
        throw TelescopeError.barelyMoved(axis)
    }

    /// Measures how a move shifts the star, leaving out its drift.
    /// - Parameters:
    ///   - before: The star before the move.
    ///   - move: Moves the mount.
    /// - Returns: The shift in pixels, and the star after the move.
    /// - Throws: As `run`.
    private func shift(
        from before: Sighting, during move: () async throws -> Void
    ) async throws -> (moved: Vector2, end: Sighting) {
        try await move()
        let after = try await watcher.measure()
        let drift = await watcher.drift * (after.time - before.time)
        return (after.position - before.position - drift, after)
    }

    /// Turns an axis.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - direction: Which way.
    ///   - arcseconds: How far. Valid range: above 0.
    /// - Throws: As `MountMover.perform`.
    private func turn(_ axis: Axis, _ direction: Direction, by arcseconds: Double) async throws {
        try await mover.perform(AxisMove(axis: axis, direction: direction, arcseconds: arcseconds))
    }

    /// Turns an axis to bring the star back to the center.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - arcseconds: How far; negative for the negative direction.
    ///   - backlash: The axis's backlash, added when the direction changes.
    /// - Throws: As `MountMover.perform`.
    private func turn(_ axis: Axis, by arcseconds: Double, backlash: Double) async throws {
        guard abs(arcseconds) > 1 else { return }
        let direction: Direction = arcseconds > 0 ? .positive : .negative
        let slack = await mover.lastDirection[axis] == direction ? 0 : backlash
        try await turn(axis, direction, by: abs(arcseconds) + slack)
    }
}

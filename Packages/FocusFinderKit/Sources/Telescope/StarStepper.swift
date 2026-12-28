// Packages/FocusFinderKit/Sources/Telescope/StarStepper.swift
//
// Purpose:
//   Turns an axis and measures how that moved the star, for calibrating and centering.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import OSLog

/// Turns an axis by a step and measures the star afterwards.
struct StarStepper: Sendable {
    /// How far the star has to move to have clearly moved: at least this many pixels, and this many times the
    /// uncertainty.
    private static let clearly = (pixels: 3.0, factor: 5.0)
    /// Moves up to this distance are made at the slowest rate, in arcseconds, so that they last longer and a late start
    /// matters less. Not when the star drifts, because then time counts.
    private static let slowMoves = 40.0
    /// How often the star is measured again at most until it has come to rest after a move.
    private static let restChecks = 6
    /// When the star counts as standing still: below this speed in pixels per second, measured over this many seconds;
    /// and how long to wait for that at most, in seconds.
    private static let stillness = (speed: 0.3, interval: 1.0, longestWait: 20.0)
    /// Tells what each move did, for finding out what goes wrong at a real telescope.
    private static let log = Logger(subsystem: "org.davemercer.FocusFinder", category: "calibration")

    /// Moves the mount.
    let mover: MountMover
    /// Watches the star.
    let watcher: StarWatcher

    /// How far the star has to move to have clearly moved, in pixels.
    var clearMove: Double {
        get async { max(Self.clearly.pixels, Self.clearly.factor * (await watcher.uncertainty)) }
    }

    /// Measures how a move shifts the star, leaving out its drift. Waits until the telescope has come to rest.
    /// - Parameters:
    ///   - axis: The axis to turn.
    ///   - direction: Which way.
    ///   - distance: How far, in arcseconds. Valid range: above 0.
    ///   - before: The star before the move.
    ///   - untilStill: Whether to wait until the star has stopped coasting, however slowly it does.
    /// - Returns: The shift in pixels, and the star after the move.
    /// - Throws: As `run`.
    func shift(
        _ axis: Axis, _ direction: Direction, by distance: Double, from before: Sighting, untilStill: Bool = false
    ) async throws -> (moved: Vector2, end: Sighting) {
        try await turn(axis, direction, by: distance)
        await watcher.searchWidely()
        var after = try await watcher.measure()
        let clear = await clearMove
        let velocity = await watcher.drift
        // A drifting star leaves the picture soon, so there is no time to wait.
        if velocity == .zero, (after.position - before.position - velocity * (after.time - before.time)).length >= clear
        {
            for _ in 0..<Self.restChecks {
                let next = try await watcher.measure()
                let coasted = next.position - after.position - velocity * (next.time - after.time)
                after = next
                if coasted.length < clear / 2 { break }
            }
        }
        if untilStill { after = try await still(after) }
        let drift = velocity * (after.time - before.time)
        let moved = after.position - before.position - drift
        let unrest = await watcher.unrest
        Self.log.notice(
            """
            \(axis.rawValue, privacy: .public) \(Double(direction.rawValue) * distance)″ \
            moved \(moved.x) \(moved.y) to \(after.position.x) \(after.position.y) \
            drift \(drift.x) \(drift.y) unrest \(unrest)
            """)
        return (moved, after)
    }

    /// Waits until the star has stopped coasting.
    /// - Parameter start: The star now.
    /// - Returns: The star at rest, or after the longest wait.
    /// - Throws: As `StarWatcher.measure`.
    func still(_ start: Sighting) async throws -> Sighting {
        var last = start
        while last.time - start.time < Self.stillness.longestWait {
            var next = last
            while next.time - last.time < Self.stillness.interval { next = try await watcher.measure() }
            let speed = (next.position - last.position).length / (next.time - last.time)
            let noise = await 2 * watcher.uncertainty / (next.time - last.time)
            last = next
            if speed <= Self.stillness.speed + noise { break }
        }
        return last
    }

    /// Turns an axis.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - direction: Which way.
    ///   - arcseconds: How far. Valid range: above 0.
    /// - Throws: As `MountMover.perform`.
    func turn(_ axis: Axis, _ direction: Direction, by arcseconds: Double) async throws {
        if arcseconds <= Self.slowMoves, await watcher.drift == .zero {
            let rate = MoveRate.allowed.lowerBound
            let seconds = arcseconds / MoveRate.arcsecondsPerSecond(rate)
            try await mover.perform(AxisMove(axis: axis, direction: direction, rate: rate, seconds: seconds))
            return
        }
        for move in AxisMove.moves(axis: axis, direction: direction, arcseconds: arcseconds) {
            try await mover.perform(move)
        }
    }
}

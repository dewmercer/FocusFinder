// Packages/FocusFinderKit/Sources/Telescope/AutoFocuser.swift
//
// Purpose:
//   Finds the sharpest focus with the focus motor.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import HandControl

/// Focuses on the star that the watcher follows.
///
/// Every measurement and the final position are approached from below, so that the backlash of the motor and the
/// flop of the mirror are the same each time and cancel out.
public struct AutoFocuser: Sendable {
    /// The distance between measurements while looking for the focus.
    private static let coarseStep = 200
    /// The distance between measurements close to the focus.
    private static let fineStep = 50
    /// How far below a position the motor goes first, to arrive from below with the backlash used up.
    private static let runUp = 400
    /// How far below the sharpest coarse position the fine measurements begin.
    private static let fineRange = 400
    /// How many pictures are combined for each measurement.
    private static let frames = 5
    /// How many measurements are made at most in a row.
    private static let longestSweep = 40
    /// How long to wait before asking again whether the motor has arrived, in seconds.
    private static let pollTime = 0.2
    /// How long the motor may stand still on its way before it counts as stuck, in seconds.
    private static let stuckTime = 3.0
    /// How many times a stop is sent until the hand control confirms it.
    private static let stopAttempts = 3

    /// The hand control.
    private let handControl: HandControl
    /// Watches the star.
    private let watcher: StarWatcher
    /// The clock that waits are timed with.
    private let clock: any TelescopeClock

    /// A star's size at a position of the motor.
    private typealias Sample = (position: Int, size: Double)

    /// A focuser.
    /// - Parameters:
    ///   - handControl: The hand control.
    ///   - watcher: Watches the star. It must be following one.
    ///   - clock: The clock that waits are timed with.
    public init(handControl: HandControl, watcher: StarWatcher, clock: any TelescopeClock) {
        self.handControl = handControl
        self.watcher = watcher
        self.clock = clock
    }

    /// Finds the sharpest focus and leaves the motor there. The motor is stopped also when this fails.
    /// - Parameter progress: Gets a line for the user whenever something new begins.
    /// - Returns: The star's size at the end: its half-flux radius in pixels.
    /// - Throws: `TelescopeError` when the focus isn't found or the star is lost, `HandControlError`, `CameraError`,
    ///   or `CancellationError`.
    public func run(progress: @Sendable (String) async -> Void) async throws -> Double {
        guard let limits = try await handControl.focuser()?.limits else { throw HandControlError.focuserNotCalibrated }
        let start = try await handControl.focuserPosition()

        await progress("Looking for the focus…")
        var samples = try await sweep(from: start, step: Self.coarseStep, limits: limits)
        if samples[0] == Self.sharpest(samples) {
            // The star only grew, so the focus is further down. How fast it grew tells about how far.
            guard samples[0].position > limits.lowerBound else { throw TelescopeError.focusBeyondLimits }
            samples = try await sweep(
                from: Self.positionBelowFocus(samples), step: Self.coarseStep, limits: limits)
        }
        let coarse = try Self.checked(samples, limits)

        await progress("Measuring the sharpest point…")
        samples = try await sweep(from: coarse.position - Self.fineRange, step: Self.fineStep, limits: limits)
        _ = try Self.checked(samples, limits)
        var curve = FocusCurve()
        for sample in samples { curve.add(position: Double(sample.position), size: sample.size) }
        guard let best = curve.best else { throw TelescopeError.focusNotFound }

        try await approach(Int(best.position.rounded()), limits: limits)
        return try await watcher.measure(frames: Self.frames).size
    }

    /// Stops the focus motor.
    /// - Parameter handControl: The hand control.
    /// - Returns: Whether the hand control confirmed it.
    static func stop(_ handControl: HandControl) async -> Bool {
        for _ in 0..<stopAttempts where (try? await handControl.stopFocuser()) != nil { return true }
        return false
    }

    /// Measures the star at one position after the other, upward, until it has passed its smallest size.
    /// - Parameters:
    ///   - start: The first position; the nearest limit when it is beyond the limits.
    ///   - step: The distance between positions. Valid range: above 0.
    ///   - limits: How far the motor may go.
    /// - Returns: The measurements, at least one.
    /// - Throws: `TelescopeError.focusNotFound` when the size never grew, and as `run`.
    private func sweep(from start: Int, step: Int, limits: ClosedRange<Int>) async throws -> [Sample] {
        var position = min(max(start, limits.lowerBound), limits.upperBound)
        var samples: [Sample] = []
        var curve = FocusCurve()
        try await approach(position, limits: limits)
        while samples.count < Self.longestSweep {
            let size = try await watcher.measure(frames: Self.frames).size
            samples.append((position, size))
            curve.add(position: Double(position), size: size)
            if curve.hasPassedBest || position == limits.upperBound { return samples }
            position = min(position + step, limits.upperBound)
            try await move(to: position)
        }
        throw TelescopeError.focusNotFound
    }

    /// The measurement with the smallest star.
    /// - Parameter samples: The measurements, at least one.
    /// - Returns: The measurement.
    private static func sharpest(_ samples: [Sample]) -> Sample {
        samples.reduce(samples[0]) { $1.size < $0.size ? $1 : $0 }
    }

    /// Checks that the star was smaller in between than at the ends.
    /// - Parameters:
    ///   - samples: The measurements, at least one.
    ///   - limits: How far the motor may go.
    /// - Returns: The measurement with the smallest star.
    /// - Throws: `TelescopeError.focusBeyondLimits` when the star was smallest at a limit, or `.focusNotFound` when
    ///   it was smallest at another end.
    private static func checked(_ samples: [Sample], _ limits: ClosedRange<Int>) throws -> Sample {
        let best = sharpest(samples)
        if best.position == limits.lowerBound || best.position == limits.upperBound {
            throw TelescopeError.focusBeyondLimits
        }
        guard best != samples[0], best != samples[samples.count - 1] else { throw TelescopeError.focusNotFound }
        return best
    }

    /// Guesses a position below the focus from measurements above it.
    /// - Parameter samples: Measurements of a growing star, at least two.
    /// - Returns: The position, which can be beyond the limits.
    private static func positionBelowFocus(_ samples: [Sample]) -> Int {
        let first = samples[0]
        let last = samples[samples.count - 1]
        // Out of focus the size grows evenly, starting from about 0 at the focus.
        let growth = (last.size - first.size) / Double(max(last.position - first.position, 1))
        let distance = growth > 0 ? first.size / growth : Double(longestSweep * coarseStep)
        let longest = Double(longestSweep * coarseStep) / 2
        return first.position - Int(min(1.2 * distance, longest)) - 2 * coarseStep
    }

    /// Goes to a position from below.
    /// - Parameters:
    ///   - position: The position, within the limits.
    ///   - limits: How far the motor may go.
    /// - Throws: As `move`.
    private func approach(_ position: Int, limits: ClosedRange<Int>) async throws {
        try await move(to: max(position - Self.runUp, limits.lowerBound))
        try await move(to: position)
    }

    /// Goes to a position and waits until the motor is there. The motor is stopped also when this fails.
    /// - Parameter position: The position, within the limits.
    /// - Throws: `TelescopeError.focuserStuck` when the motor doesn't get on, `.stopNotConfirmed` when it may still
    ///   be moving, `HandControlError`, or `CancellationError`.
    private func move(to position: Int) async throws {
        try Task.checkCancellation()
        do {
            try await handControl.moveFocuser(to: position)
            var last = (position: try await handControl.focuserPosition(), time: clock.now)
            while try await handControl.isFocuserMoving() {
                try await clock.sleep(Self.pollTime)
                let now = try await handControl.focuserPosition()
                if now != last.position {
                    last = (now, clock.now)
                } else if clock.now - last.time > Self.stuckTime {
                    throw TelescopeError.focuserStuck
                }
            }
        } catch {
            guard await Self.stop(handControl) else { throw TelescopeError.stopNotConfirmed }
            throw error
        }
    }
}

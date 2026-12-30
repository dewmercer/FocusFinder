// Packages/FocusFinderKit/Sources/Telescope/AutoFocuser.swift
//
// Purpose:
//   Finds the sharpest focus with the focus motor.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import HandControl

/// Focuses on the star or the disc that the watcher measures. What is said here about a star's size goes for half the width
/// of a disc's edge too.
///
/// Every measurement and the final position are approached from below, so that the backlash of the motor and the
/// flop of the mirror are the same each time and cancel out.
public struct AutoFocuser: Sendable {
    /// The first step upward, made to see how fast the star changes. The next ones get larger.
    private static let firstStep = 25
    /// The change of the star's size that shows clearly how fast it changes, as a fraction.
    private static let clearChange = 0.15
    /// The room needed above the first position to see such a change.
    private static let probeRoom = 200
    /// How far to go at most to see such a change.
    private static let longestProbe = 6000
    /// How far to go at most in each direction with a motor that isn't calibrated: its limits aren't known, and it
    /// must not run far into the end of its way.
    private static let uncalibratedRange = 6000
    /// The number of coarse steps from the start to the focus.
    private static let coarseSteps = 6.0
    /// The smallest and the largest step close to the focus.
    private static let fineSteps = 4...50
    /// How many fine steps below the sharpest coarse position the fine measurements begin.
    private static let fineRange = 7
    /// How many times to start further down when the focus is still below.
    private static let attempts = 3
    /// How far below a position the motor goes first, to arrive from below with the backlash used up.
    private static let runUp = 400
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
    /// Measures the star or the disc.
    private let watcher: any SizeSource
    /// The clock that waits are timed with.
    private let clock: any TelescopeClock

    /// A star's size at a position of the motor.
    private typealias Sample = (position: Int, size: Double)

    /// A focuser.
    /// - Parameters:
    ///   - handControl: The hand control.
    ///   - watcher: Measures the star or the disc. A `StarWatcher` must be following a star.
    ///   - clock: The clock that waits are timed with.
    public init(handControl: HandControl, watcher: any SizeSource, clock: any TelescopeClock) {
        self.handControl = handControl
        self.watcher = watcher
        self.clock = clock
    }

    /// Finds the sharpest focus and leaves the motor there. The motor is stopped also when this fails.
    /// - Parameter progress: Gets a line for the user whenever something new begins.
    /// - Returns: The size at the end in pixels: a star's half-flux radius, or half the width of a disc's edge.
    /// - Throws: `TelescopeError` when the focus isn't found or the star or disc is lost, `HandControlError`, `CameraError`,
    ///   or `CancellationError`.
    public func run(progress: @Sendable (String) async -> Void) async throws -> Double {
        let known = try await handControl.focuser()?.limits
        let start = try await handControl.focuserPosition()
        if let known { return try await search(from: start, limits: known, progress: progress) }
        try await checkUncalibrated(at: start)
        let nearby = max(start - Self.uncalibratedRange, 0)...(start + Self.uncalibratedRange)
        do {
            return try await search(from: start, limits: nearby, progress: progress)
        } catch TelescopeError.focusBeyondLimits {
            throw TelescopeError.focusTooFar
        }
    }

    /// Moves a motor that isn't calibrated a little, to see whether it moves at all.
    /// - Parameter start: Where it is.
    /// - Throws: `HandControlError.focuserNotCalibrated` when it stands still, and as `move`.
    private func checkUncalibrated(at start: Int) async throws {
        do {
            try await move(to: start >= Self.runUp ? start - Self.runUp : start + Self.runUp)
        } catch TelescopeError.focuserStuck {
            // Whether it moved at all is seen below.
        }
        if try await handControl.focuserPosition() == start { throw HandControlError.focuserNotCalibrated }
    }

    /// Finds the sharpest focus within limits.
    /// - Parameters:
    ///   - start: Where the motor is.
    ///   - limits: How far it may go.
    ///   - progress: Gets a line for the user whenever something new begins.
    /// - Returns: The star's size at the end.
    /// - Throws: As `run`.
    private func search(
        from start: Int, limits: ClosedRange<Int>, progress: @Sendable (String) async -> Void
    ) async throws -> Double {
        await progress("Looking for the focus…")
        var samples = try await probe(from: start, limits: limits)
        var step = Self.step(for: samples)
        if samples[samples.count - 1].size < samples[0].size {
            samples = try await sweep(after: samples, step: step, limits: limits)
        }
        for _ in 0..<Self.attempts where samples[0] == Self.sharpest(samples) {
            // The star only grew, so the focus is further down. How fast it grew tells about how far.
            guard samples[0].position > limits.lowerBound else { throw TelescopeError.focusBeyondLimits }
            let distance = Self.distance(samples)
            step = max(Int(distance / Self.coarseSteps), Self.firstStep)
            samples = try await sweep(from: samples[0].position - Int(distance) - 2 * step, step: step, limits: limits)
        }
        let coarse = try Self.checked(samples, limits)

        await progress("Measuring the sharpest point…")
        step = Self.fineStep(coarse, samples)
        samples = try await sweep(from: coarse.position - Self.fineRange * step, step: step, limits: limits)
        _ = try Self.checked(samples, limits)
        var curve = FocusCurve()
        for sample in samples { curve.add(position: Double(sample.position), size: sample.size) }
        guard let best = curve.best else { throw TelescopeError.focusNotFound }

        try await approach(Int(best.position.rounded()), limits: limits)
        return try await watcher.size(frames: Self.frames)
    }

    /// Stops the focus motor.
    /// - Parameter handControl: The hand control.
    /// - Returns: Whether the hand control confirmed it.
    static func stop(_ handControl: HandControl) async -> Bool {
        for _ in 0..<stopAttempts where (try? await handControl.stopFocuser()) != nil { return true }
        return false
    }

    /// Goes up in growing steps until the star has clearly changed. How fast it changes differs a lot between
    /// telescopes and cameras.
    /// - Parameters:
    ///   - start: The first position.
    ///   - limits: How far the motor may go.
    /// - Returns: The measurements, at least two.
    /// - Throws: `TelescopeError.focusNotFound` when the star doesn't change, and as `run`.
    private func probe(from start: Int, limits: ClosedRange<Int>) async throws -> [Sample] {
        // At the upper limit there would be no room to go up.
        let room = min(Self.probeRoom, (limits.upperBound - limits.lowerBound) / 2)
        let start = min(max(start, limits.lowerBound), limits.upperBound - room)
        try await approach(start, limits: limits)
        var samples: [Sample] = [(start, try await watcher.size(frames: Self.frames))]
        var step = Self.firstStep
        var position = start
        while position < limits.upperBound, position - start < Self.longestProbe {
            position = min(position + step, limits.upperBound)
            try await move(to: position)
            samples.append((position, try await watcher.size(frames: Self.frames)))
            let change = abs(samples[samples.count - 1].size - samples[0].size)
            if change > Self.clearChange * samples[0].size { return samples }
            step *= 2
        }
        throw TelescopeError.focusNotFound
    }

    /// Measures the star from one position on upward, until it has passed its smallest size.
    /// - Parameters:
    ///   - start: The first position; the nearest limit when it is beyond the limits.
    ///   - step: The distance between positions. Valid range: above 0.
    ///   - limits: How far the motor may go.
    /// - Returns: The measurements, at least one.
    /// - Throws: `TelescopeError.focusNotFound` when the size never grew, and as `run`.
    private func sweep(from start: Int, step: Int, limits: ClosedRange<Int>) async throws -> [Sample] {
        let start = min(max(start, limits.lowerBound), limits.upperBound)
        try await approach(start, limits: limits)
        let first = (start, try await watcher.size(frames: Self.frames))
        return try await sweep(after: [first], step: step, limits: limits)
    }

    /// Goes on measuring upward until the star has passed its smallest size.
    /// - Parameters:
    ///   - samples: The measurements so far, at least one. The motor is at the last one's position.
    ///   - step: The distance between positions. Valid range: above 0.
    ///   - limits: How far the motor may go.
    /// - Returns: All measurements.
    /// - Throws: `TelescopeError.focusNotFound` when the size never grew, and as `run`.
    private func sweep(after samples: [Sample], step: Int, limits: ClosedRange<Int>) async throws -> [Sample] {
        var samples = samples
        var curve = FocusCurve()
        for sample in samples { curve.add(position: Double(sample.position), size: sample.size) }
        while samples.count < Self.longestSweep {
            let last = samples[samples.count - 1].position
            if curve.hasPassedBest || last == limits.upperBound { return samples }
            let position = min(last + step, limits.upperBound)
            try await move(to: position)
            let size = try await watcher.size(frames: Self.frames)
            samples.append((position, size))
            curve.add(position: Double(position), size: size)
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

    /// Guesses how far the focus is from the first measurement. Close to it the guess is too large.
    /// - Parameter samples: Measurements of a changing star, at least two.
    /// - Returns: The distance in steps of the motor, above 0.
    private static func distance(_ samples: [Sample]) -> Double {
        let first = samples[0]
        let last = samples[samples.count - 1]
        // Out of focus the size changes evenly and would reach 0 at the focus.
        let turned = Double(max(last.position - first.position, firstStep))
        let change = max(abs(last.size - first.size), clearChange * first.size)
        return min(first.size / change * turned, Double(longestProbe))
    }

    /// The step for the coarse search.
    /// - Parameter samples: Measurements of a changing star, at least two.
    /// - Returns: The step.
    private static func step(for samples: [Sample]) -> Int { max(Int(distance(samples) / coarseSteps), firstStep) }

    /// The step close to the focus: about half as wide as the range in which the star looks sharp.
    /// - Parameters:
    ///   - best: The coarse measurement with the smallest star.
    ///   - samples: All coarse measurements.
    /// - Returns: The step.
    private static func fineStep(_ best: Sample, _ samples: [Sample]) -> Int {
        // The steepest change between neighbors comes from outside the sharp range.
        let growth =
            zip(samples, samples.dropFirst()).map { first, second in
                abs(second.size - first.size) / Double(max(second.position - first.position, 1))
            }.max() ?? 0
        guard growth > 0 else { return fineSteps.upperBound }
        // In between two coarse positions the star can be sharper than at both.
        let width = min(best.size, 6) / growth / 2
        return min(max(Int(min(width, 1000)), fineSteps.lowerBound), fineSteps.upperBound)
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

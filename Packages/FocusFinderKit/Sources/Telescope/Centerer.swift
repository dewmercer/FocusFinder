// Packages/FocusFinderKit/Sources/Telescope/Centerer.swift
//
// Purpose:
//   Brings a star to the center and leaves the gears engaged in the finish directions.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Darwin
import FocusCore
import OSLog

/// Centers the star that the watcher follows.
public struct Centerer: Sendable {
    /// How long the star's drift is watched first, in seconds.
    private static let driftTime = 1.0
    /// Up to how fast a drift is slow, as a fraction of the picture's shorter side per second.
    private static let slowDrift = 0.005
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

    /// How far past the center the star is brought before it comes back in the finish direction, as a fraction of the
    /// picture's shorter side.
    private static let runUp = 0.05
    /// How far from the center the star is first brought with each axis, as a fraction of the picture's shorter side.
    private static let reserve = 0.03
    /// From how far away on the star has to come to rest after each step, as a fraction of the picture's shorter side.
    private static let finalWay = 0.04
    /// How much of the calibrated slack is run out in long steps. The gears may grip earlier than measured.
    private static let sureSlack = 0.6
    /// The longest and the shortest step, in arcseconds.
    private static let steps = (longest: 240.0, shortest: 3.0)
    /// How far a step may move the star, as a fraction of the picture's shorter side.
    private static let largestStep = 0.1
    /// How much of the remaining way a step may go. The rest makes up for coasting and for gears that grip more firmly.
    private static let ofRemaining = 0.6
    /// The slowest that a star is expected to be, as a fraction of its calibrated speed.
    private static let slowest = 0.25
    /// How fast a star has to be to count as following, as a fraction of its calibrated speed.
    private static let following = 0.25
    /// How much of the tolerance each axis may use up.
    private static let share = 0.7
    /// How many times the star may go past the center, for each axis.
    private static let attempts = 4
    /// How far an axis may turn without bringing the star there: this many times its backlash and this many arcseconds
    /// more.
    private static let patience = (backlashes: 2.0, more: 2000.0)
    /// Tells what is being done, for finding out what goes wrong at a real telescope.
    private static let log = Logger(subsystem: "org.davemercer.FocusFinder", category: "calibration")

    /// Moves the mount.
    private let mover: MountMover
    /// Watches the star.
    private let watcher: StarWatcher
    /// How the mount moves the star.
    private let calibration: MountCalibration
    /// Turns the axes and measures what that did.
    private let stepper: StarStepper

    /// A centerer.
    /// - Parameters:
    ///   - mover: Moves the mount.
    ///   - watcher: Watches the star. It must be following one.
    ///   - calibration: How the mount moves the star.
    public init(mover: MountMover, watcher: StarWatcher, calibration: MountCalibration) {
        self.mover = mover
        self.watcher = watcher
        self.calibration = calibration
        stepper = StarStepper(mover: mover, watcher: watcher)
    }

    /// Centers the star.
    /// - Parameters:
    ///   - finish: The direction of each axis's last move.
    ///   - tolerance: How far from the center the star may end up, in pixels. Valid range: above 0.
    ///   - onStep: Gets the star's place after each step, in pixels; not when the star drifts.
    /// - Throws: `TelescopeError` when the star is lost or doesn't get closer, `HandControlError`, `CameraError`, or
    ///   `CancellationError`.
    public func center(
        finish: PerAxis<Direction>, tolerance: Double, onStep: @Sendable (Vector2) -> Void = { _ in }
    ) async throws {
        try await watcher.measureDrift(seconds: Self.driftTime)
        // There is time to look after each step, unless the star drifts fast: then it would be gone. A slow drift is mostly
        // the telescope still coasting from the last move, and looking after each step allows for it.
        if await watcher.drift.length <= Self.slowDrift * watcher.shorterSide {
            await watcher.ignoreDrift()
            try await centerInSteps(finish: finish, tolerance: tolerance, onStep: onStep)
        } else {
            try await centerDrifting(finish: finish, tolerance: tolerance)
        }
    }

    /// What centering in steps knows about the mount.
    private struct Knowledge {
        /// How each axis moves the star; corrected when the star turns out to be faster.
        var calibration: MountCalibration
        /// How far each axis can turn in the positive direction before the star follows, in arcseconds. In the negative
        /// direction it is the rest of the backlash.
        var slack: PerAxis<Double>
        /// Whether the slack is known; not after a stop in the middle of a move.
        var isSlackKnown: PerAxis<Bool>
        /// Which way each axis turned last, or nil when that isn't known.
        var direction: PerAxis<Direction?>
        /// Whether the mount has turned out to start so gently that short steps have hardly any effect.
        var startsGently = false

        /// How far an axis can turn before the star follows.
        /// - Parameters:
        ///   - axis: The axis.
        ///   - direction: Which way.
        /// - Returns: The slack in arcseconds; 0 when it isn't known.
        func slack(_ axis: Axis, _ direction: Direction) -> Double {
            guard isSlackKnown[axis] else { return 0 }
            return direction == .positive ? slack[axis] : calibration.backlash[axis] - slack[axis]
        }

        /// Takes note of a step.
        /// - Parameters:
        ///   - axis: The axis.
        ///   - direction: Which way it turned.
        ///   - distance: How far, in arcseconds.
        ///   - isFollowing: Whether the star followed, so that no slack is left.
        mutating func turned(_ axis: Axis, _ direction: Direction, by distance: Double, isFollowing: Bool) {
            let backlash = calibration.backlash[axis]
            if isFollowing {
                // The gears gripped earlier than expected, so there is less slack than was measured.
                let left = slack(axis, direction) - distance
                let backlash = left > 0 ? backlash - left : backlash
                calibration.backlash[axis] = backlash
                slack[axis] = direction == .positive ? 0 : backlash
                isSlackKnown[axis] = true
            } else {
                slack[axis] = min(max(slack[axis] - distance * Double(direction.rawValue), 0), backlash)
            }
        }
    }

    /// Chooses the length of the steps toward a goal from what the last one did. A mount may start so gently that a step
    /// of half the length shifts the star far less than half as far, so the calibrated speed only gives a limit.
    private struct Pacer {
        /// How much longer than the last one a step may be.
        private static let growth = 1.4
        /// How much shorter than the last one a step may be.
        private static let shrinking = 0.3
        /// A step this long is made at the calibrated speed on every mount, in arcseconds.
        private static let fullStep = 240.0
        /// How many steps in a row show that a mount starts gently.
        private static let proof = 2
        /// After how many steps without any effect at the limit for gentle starts they get longer all the same.
        private static let patience = 6

        /// Whether the mount has turned out to start gently.
        private(set) var startsGently: Bool
        /// The last step in arcseconds and how far it shifted the star in pixels, or nil before the first one.
        private var last: (distance: Double, moved: Double)?
        /// How many steps in a row have had no clear effect.
        private var fruitless = 0
        /// How many steps in a row have shifted the star clearly, but much less than the calibrated speed would.
        private var slow = 0

        /// A pacer for one way.
        /// - Parameter startsGently: Whether the mount is known to start gently.
        init(startsGently: Bool) { self.startsGently = startsGently }

        /// Takes note of what a step did.
        /// - Parameters:
        ///   - distance: Its length in arcseconds.
        ///   - moved: How far it brought the star toward the goal, in pixels.
        ///   - isClear: Whether that is more than the star's jumping.
        ///   - pace: The calibrated speed in pixels per arcsecond.
        mutating func note(distance: Double, moved: Double, isClear: Bool, pace: Double) {
            last = (distance, moved)
            fruitless = isClear ? 0 : fruitless + 1
            slow = isClear && moved < distance * pace / 2 ? slow + 1 : 0
            if slow > Self.proof { startsGently = true }
        }

        /// The length of the next step.
        /// - Parameters:
        ///   - remaining: How far the star still has to go, in pixels. Valid range: above 0.
        ///   - pace: The calibrated speed in pixels per arcsecond.
        ///   - isInSlack: Whether there may still be slack, so that a step without effect means nothing.
        /// - Returns: The length in arcseconds.
        func next(remaining: Double, pace: Double, isInSlack: Bool) -> Double {
            // At the calibrated speed the star would just get there.
            let direct = remaining / pace
            // With a gentle start, the shift grows with the square of the length at least.
            let gentle = max((direct * Self.fullStep).squareRoot(), direct)
            guard let last else { return startsGently ? gentle * Centerer.ofRemaining : direct }
            if fruitless == 0 {
                let ratio = Centerer.ofRemaining * remaining / last.moved
                // One slow step may just have used up the last slack. Several show that the motor starts gently. The shift
                // may then grow with the third power of the length.
                if slow < Self.proof, !startsGently {
                    return min(direct * Centerer.ofRemaining, last.distance * max(ratio, Self.shrinking))
                }
                if ratio <= 1 { return last.distance * max(ratio, Self.shrinking) }
                return last.distance * min(cbrt(ratio), Self.growth)
            }
            if startsGently, isInSlack { return gentle }
            if isInSlack || fruitless <= Self.proof { return min(direct, max(last.distance * Self.growth, direct / 2)) }
            let extra = max(fruitless - Self.patience, 0) / 2
            return min(last.distance * Self.growth, gentle * pow(Self.growth, Double(extra)))
        }
    }

    /// Centers a star that stands still, looking at it after every step.
    /// - Parameters:
    ///   - finish: The direction of each axis's last move.
    ///   - tolerance: How far from the center the star may end up, in pixels. Valid range: above 0.
    ///   - onStep: Gets the star's place after each step, in pixels.
    /// - Throws: As `center`.
    private func centerInSteps(
        finish: PerAxis<Direction>, tolerance: Double, onStep: @Sendable (Vector2) -> Void
    ) async throws {
        // Calibrating and centering end with the gears engaged.
        let last = await mover.lastDirection
        var known = Knowledge(
            calibration: calibration,
            slack: PerAxis(
                azimuth: last.azimuth == .positive ? 0 : calibration.backlash.azimuth,
                altitude: last.altitude == .positive ? 0 : calibration.backlash.altitude),
            isSlackKnown: PerAxis(azimuth: last.azimuth != nil, altitude: last.altitude != nil), direction: last)
        var sighting = try await watcher.measure()
        let runUp = Self.runUp * (await watcher.shorterSide)
        // The axis with more slack first: it takes the longest, and moving the other one shifts the star a little.
        let axes: [Axis] =
            calibration.backlash.azimuth > calibration.backlash.altitude
            ? [.azimuth, .altitude] : [.altitude, .azimuth]
        // Both axes first come close, then each goes the rest of the way: while one turns, the other still coasts on and
        // the star doesn't move quite as calibrated.
        let reserve = Self.reserve * (await watcher.shorterSide)
        for attempt in 0..<Self.attempts {
            for (axis, goal) in axes.map({ ($0, reserve) }) + axes.map({ ($0, 0) }) {
                if goal > 0, attempt > 0 { continue }
                let isEngaged = known.direction[axis] == finish[axis]
                let isCentered = await (sighting.position - watcher.center).length <= tolerance
                let way = try await ahead(axis, finish[axis], sighting, known) - goal
                if isEngaged, abs(way) <= Self.share * tolerance || isCentered { continue }
                // Close by, and it doesn't matter yet on which side.
                if goal > 0, isEngaged, abs(way) <= goal { continue }
                if way < (isEngaged ? 0 : runUp / 2) {
                    Self.log.notice("Centering \(axis.rawValue, privacy: .public): past the center, \(way) px ahead")
                    try await step(
                        axis, finish[axis].opposite, until: -runUp - goal, tolerance: runUp / 2, &sighting, &known,
                        onStep)
                }
                Self.log.notice("Centering \(axis.rawValue, privacy: .public): to \(goal) px from the center")
                try await step(
                    axis, finish[axis], until: goal, tolerance: goal > 0 ? goal / 4 : tolerance / 2, &sighting, &known,
                    onStep)
            }
            sighting = try await stepper.still(try await watcher.measure())
            if known.direction == PerAxis(azimuth: finish.azimuth, altitude: finish.altitude),
                await (sighting.position - watcher.center).length <= tolerance
            {
                return
            }
        }
        throw TelescopeError.notConverging
    }

    /// How far the star still has to go in an axis's direction to be centered.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - direction: The direction that counts as positive.
    ///   - sighting: Where the star is.
    ///   - known: What is known about the mount.
    /// - Returns: The way in pixels; negative when the axis has to turn the other way.
    /// - Throws: `TelescopeError.sameDirection` when the calibration isn't usable.
    private func ahead(
        _ axis: Axis, _ direction: Direction, _ sighting: Sighting, _ known: Knowledge
    ) async throws -> Double {
        guard let motion = known.calibration.motion(for: await watcher.center - sighting.position) else {
            throw TelescopeError.sameDirection
        }
        return motion[axis] * known.calibration.response[axis].length * Double(direction.rawValue)
    }

    /// Turns an axis step by step, looking after each one, until the star is where it should be or past it.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - direction: Which way.
    ///   - goal: How far ahead of the star the center should be in the end, in pixels; negative to go past it.
    ///   - tolerance: How far from there is close enough, in pixels.
    ///   - sighting: Where the star is; updated.
    ///   - known: What is known about the mount; updated.
    ///   - onStep: Gets the star's place after each step, in pixels.
    /// - Throws: `TelescopeError.notConverging` when it doesn't get there, or as `center`.
    private func step(
        _ axis: Axis, _ direction: Direction, until goal: Double, tolerance: Double, _ sighting: inout Sighting,
        _ known: inout Knowledge, _ onStep: @Sendable (Vector2) -> Void
    ) async throws {
        let backlash = known.calibration.backlash[axis]
        known.direction[axis] = direction
        let side = await watcher.shorterSide
        var turned = 0.0
        var pacer = Pacer(startsGently: known.startsGently)
        while true {
            let remaining = try await ahead(axis, direction, sighting, known) - goal
            if remaining <= tolerance { return }
            guard
                turned < Self.patience.backlashes * backlash + Self.patience.more + remaining / Self.slowest
                    / known.calibration.response[axis].length
            else { throw TelescopeError.notConverging }

            let pace = known.calibration.response[axis].length
            let sure = known.slack(axis, direction) - (1 - Self.sureSlack) * backlash
            let next = pacer.next(remaining: remaining, pace: pace, isInSlack: known.slack(axis, direction) > 0)
            let distance = min(
                max(sure, min(next, Self.largestStep * side / pace), Self.steps.shortest), Self.steps.longest)

            let before = sighting
            let result = try await stepper.shift(
                axis, direction, by: distance, from: before, untilStill: goal == 0 && remaining <= Self.finalWay * side)
            sighting = result.end
            onStep(sighting.position)
            turned += distance
            let clear = await stepper.clearMove
            let moved = remaining + goal - (try await ahead(axis, direction, sighting, known))
            let speed = moved / distance / pace
            pacer.note(distance: distance, moved: moved, isClear: moved >= clear, pace: pace)
            known.startsGently = pacer.startsGently
            let isFollowing = speed > Self.following && moved >= clear
            known.turned(axis, direction, by: distance, isFollowing: isFollowing)
            if speed > 1, moved >= Self.instructiveShift, turned > backlash / 2 || speed < Self.believable.upperBound {
                let response = known.calibration.response[axis]
                known.calibration.response[axis] = response * min(speed, Self.believable.upperBound)
            }
        }
    }

    /// Centers a star that drifts, with moves planned ahead.
    /// - Parameters:
    ///   - finish: The direction of each axis's last move.
    ///   - tolerance: How far from the center the star may end up, in pixels. Valid range: above 0.
    /// - Throws: As `center`.
    private func centerDrifting(finish: PerAxis<Direction>, tolerance: Double) async throws {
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

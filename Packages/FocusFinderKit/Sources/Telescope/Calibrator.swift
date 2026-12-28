// Packages/FocusFinderKit/Sources/Telescope/Calibrator.swift
//
// Purpose:
//   Learns how the mount moves the stars in the picture, and how much backlash it has.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import OSLog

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
    private static let longestSearch = 4000.0
    /// After turning this far without the star following, in arcseconds, the steps get longer: some mounts start so
    /// late that they hardly turn during a short move.
    private static let patience = 200.0
    /// The longest step from then on, in arcseconds. It isn't shortened after the star has left the picture.
    private static let longSteps = 80.0
    /// How far the star may coast on in the wrong direction after a move, as a fraction of the picture's shorter side.
    /// Farther away it is another star.
    private static let longestCoast = 0.1
    /// Tells what each move did, for finding out what goes wrong at a real telescope.
    private static let log = Logger(subsystem: "org.davemercer.FocusFinder", category: "calibration")
    /// How far the star moves to measure the speed, as a fraction of the picture's shorter side.
    private static let measuredMove = 0.2
    /// The longest move that measures the speed, in arcseconds.
    private static let longestMeasuredMove = 400.0
    /// The short move that tells how long the one must be that measures the speed, in arcseconds.
    private static let probe = 10.0
    /// How many times longer than the last move the next one may be when measuring the speed. The hand control's rates
    /// are only roughly known and differ between mounts, so what a short slow move did says little about a long fast
    /// one.
    private static let largestGrowth = 4.0
    /// How much two measurements of the speed may differ, as a fraction.
    private static let agreement = 0.25
    /// How many moves are tried to get two measurements that agree.
    private static let mostMeasuredMoves = 10
    /// How fast the star has to move to count as following, as a fraction of the pace that is expected. In the slack it
    /// may creep along much more slowly.
    private static let following = 0.35
    /// How far a step may move the star when its pace is known, as a fraction of the picture's shorter side, and the
    /// longest such step in arcseconds.
    private static let knownStep = (move: 0.1, longest: 240.0)
    /// How much of the star's way back has to lead back where it came from, as a fraction.
    private static let sameWay = 0.8
    /// By how much all moves are shortened after the star has left the picture, and the shortest that they get.
    private static let gentler = (factor: 0.5, least: 1.0 / 16)
    /// The steps that bring the star back into the picture, in arcseconds: the shortest and the longest.
    private static let returnSteps = 20.0...60.0
    /// A star that only a move of at least this many arcseconds takes out of the picture may be brought back in the
    /// longest steps, also when it is in sight.
    private static let boldMove = 120.0
    /// The steps in all other cases once the star is in sight, in arcseconds.
    private static let delicateStep = 10.0
    /// The most backlash that is reckoned with when bringing the star back, in arcseconds.
    private static let returnBacklash = 2400.0
    /// How close to the center the star is brought back, as a fraction of the picture's shorter side.
    private static let returnedDistance = 0.25
    /// How close to the picture's edge the star may be moved, as a fraction of the picture's shorter side.
    private static let margin = 0.08

    /// Moves the mount.
    private let mover: MountMover
    /// Watches the star.
    private let watcher: StarWatcher
    /// Turns the axes and measures what that did.
    private let stepper: StarStepper

    /// A calibrator.
    /// - Parameters:
    ///   - mover: Moves the mount.
    ///   - watcher: Watches the star.
    public init(mover: MountMover, watcher: StarWatcher) {
        self.mover = mover
        self.watcher = watcher
        stepper = StarStepper(mover: mover, watcher: watcher)
    }

    /// Calibrates both axes with the star nearest the center, and brings the star back afterwards.
    ///
    /// When a move takes the star out of the picture, that move is taken back and the axis is calibrated again with
    /// shorter moves.
    /// - Parameter progress: Gets a line for the user whenever something new begins.
    /// - Returns: The calibration.
    /// - Throws: `TelescopeError` when there is no star, it is lost or it doesn't move as it should;
    ///   `HandControlError`, `CameraError`, or `CancellationError`.
    public func run(progress: @Sendable (String) async -> Void) async throws -> MountCalibration {
        try await watcher.followStarNearestCenter()
        let movesBefore = await mover.moveCount
        let azimuth = try await keepingStar("Calibrating left and right…", progress, since: movesBefore) {
            try await calibrate(.azimuth, scale: $0)
        }
        // Both motors turn equally fast. High up, turning in azimuth moves the star less, but never more.
        let altitude = try await keepingStar("Calibrating up and down…", progress, since: movesBefore) {
            try await calibrate(.altitude, scale: $0, pace: azimuth.response.length)
        }
        let calibration = MountCalibration(
            response: PerAxis(azimuth: azimuth.response, altitude: altitude.response),
            backlash: PerAxis(azimuth: azimuth.backlash, altitude: altitude.backlash))
        guard calibration.isUsable else { throw TelescopeError.sameDirection }
        do {
            try await keepingStar("Bringing the star back…", progress, since: movesBefore) { _ in
                let center = await watcher.center
                if let motion = calibration.motion(for: center - (try await watcher.measure().position)) {
                    for axis in Axis.allCases {
                        try await turn(axis, by: motion[axis], backlash: calibration.backlash[axis])
                    }
                }
                await watcher.searchWidely()
                _ = try await watcher.measure()
            }
        } catch TelescopeError.starLost {
            // The calibration is good all the same; only the star has to be found by hand.
        }
        return calibration
    }

    /// Does something that needs the star. When the star leaves the picture, brings it back and tries again, more
    /// gently each time.
    /// - Parameters:
    ///   - message: What the user is told that is being done.
    ///   - progress: Gets the lines for the user.
    ///   - movesBefore: How many moves the mover had made when calibrating began.
    ///   - work: Does it. Gets the factor to shorten its moves by, at most 1.
    /// - Returns: What `work` returns.
    /// - Throws: `TelescopeError.starLost` when the star doesn't come back, or as `run`.
    private func keepingStar<Result>(
        _ message: String, _ progress: @Sendable (String) async -> Void, since movesBefore: Int,
        _ work: (Double) async throws -> Result
    ) async throws -> Result {
        var scale = 1.0
        var movesWhenBack = movesBefore
        while true {
            await progress(message)
            Self.log.notice("\(message, privacy: .public) scale \(scale)")
            do {
                return try await work(scale)
            } catch TelescopeError.starLost {
                scale *= Self.gentler.factor
                // Before the first move, the star didn't leave because of the mount.
                guard scale >= Self.gentler.least, await mover.moveCount > movesWhenBack,
                    let move = await mover.lastMove
                else { throw TelescopeError.starLost }
                await progress("The star left the picture. Turning back…")
                Self.log.notice("Lost after \(move.arcseconds)″")
                try await takeBack(move)
                movesWhenBack = await mover.moveCount
            }
        }
    }

    /// Turns back after a move that took the star out of the picture, until the star is near the center again or as
    /// near as this axis gets it.
    /// - Parameter move: The move.
    /// - Throws: `TelescopeError.starLost` when the star doesn't come back; the telescope then points where it did
    ///   before the move. Otherwise as `MountMover.perform`, or `CameraError`.
    private func takeBack(_ move: AxisMove) async throws {
        let step = min(max(move.arcseconds, Self.returnSteps.lowerBound), Self.returnSteps.upperBound)
        let back = AxisMove(axis: move.axis, direction: move.direction.opposite, arcseconds: step)
        let near = Self.returnedDistance * (await watcher.shorterSide)
        let center = await watcher.center
        // Perhaps it only wasn't recognized for a moment.
        var nearest = try await watcher.look().map { ($0.position - center).length }
        if let nearest, nearest <= near { return }
        var hasComeBack = false
        var turned = 0.0
        while turned < move.arcseconds + Self.returnBacklash {
            // In sight again, the star must not be thrown out on the other side. How far it was moved when it left tells
            // how careful to be.
            let isDelicate = nearest != nil && move.arcseconds < Self.boldMove
            let next =
                isDelicate
                ? AxisMove(axis: back.axis, direction: back.direction, arcseconds: Self.delicateStep) : back
            try await mover.perform(next)
            turned += next.arcseconds
            let seen = try await watcher.look()
            let place = seen.map { "at \($0.position.x) \($0.position.y)" } ?? "out of sight"
            Self.log.notice("Back \(next.arcseconds)″, star \(place, privacy: .public)")
            guard let star = seen else {
                // At the edge it may just not be recognized for a moment.
                if !hasComeBack { continue }
                // It was in sight and has left on the other side.
                try await turnUntilSeen(
                    AxisMove(
                        axis: next.axis, direction: next.direction.opposite, rate: next.rate, seconds: next.seconds))
                return
            }
            let distance = (star.position - center).length
            if distance <= near { return }
            // While the slack is being taken up, the star stays where it is.
            if let nearest, distance >= nearest + (await stepper.clearMove) { return }
            let edge = min(
                star.position.x, star.position.y, 2 * center.x - star.position.x, 2 * center.y - star.position.y)
            if edge > Self.margin * (await watcher.shorterSide) { hasComeBack = true }
            nearest = min(distance, nearest ?? distance)
        }
        if nearest != nil { return }
        // Not there either. Turning forward again takes up the same backlash once more, so what remains is just the
        // move taken back. The same rate makes the distances comparable.
        var seconds = Self.returnBacklash / MoveRate.arcsecondsPerSecond(back.rate)
        while seconds > 0 {
            let part = min(seconds, AxisMove.longest)
            try await mover.perform(
                AxisMove(axis: move.axis, direction: move.direction, rate: back.rate, seconds: part))
            seconds -= part
        }
        guard try await watcher.look() != nil else { throw TelescopeError.starLost }
    }

    /// Repeats a move until the star is in sight.
    /// - Parameter move: The move.
    /// - Throws: `TelescopeError.starLost` when the star doesn't come, as `MountMover.perform`, or `CameraError`.
    private func turnUntilSeen(_ move: AxisMove) async throws {
        var turned = 0.0
        while turned < Self.returnBacklash {
            try await mover.perform(move)
            turned += move.arcseconds
            let isSeen = try await watcher.look() != nil
            Self.log.notice("Forward \(move.arcseconds)″, star in sight: \(isSeen)")
            if isSeen { return }
        }
        throw TelescopeError.starLost
    }

    /// Calibrates an axis.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - scale: The factor to shorten the moves by. Valid range: above 0, at most 1.
    ///   - pace: How far the star moves at least for each arcsecond once the gears are engaged, in pixels, or nil when
    ///     that isn't known yet.
    /// - Returns: How far the star moves for each arcsecond, in pixels, and the backlash in arcseconds.
    /// - Throws: As `run`.
    private func calibrate(
        _ axis: Axis, scale: Double, pace: Double? = nil
    ) async throws -> (response: Vector2, backlash: Double) {
        // The other axis may just have moved the star.
        await watcher.searchWidely()
        try await watcher.measureDrift(seconds: Self.driftTime)
        // Each measurement is also the start of the next move. An untracked star drifts away, so time counts.
        // Forward until the star follows: from then on the gears are engaged.
        let engaged = try await turnUntilStarMoves(
            axis, .positive, from: try await watcher.measure(), scale: scale, pace: pace
        ).end

        let (response, end) = try await measureResponse(axis, from: engaged, scale: scale, pace: pace)

        // Backward until the star follows: the motor's way without the star's is the backlash.
        let back = try await turnUntilStarMoves(
            axis, .negative, from: end, scale: scale, pace: response.length,
            toward: response * (-1 / response.length))
        let backlash = max(back.turned - back.moved.length / response.length, 0)

        // Back toward the center, as far as this axis can.
        let offset = await watcher.center - back.end.position
        let way = (offset.x * response.x + offset.y * response.y) / (response.length * response.length)
        try await turn(axis, by: way, backlash: backlash)
        return (response, backlash)
    }

    /// Measures how far an axis moves the star, with ever longer moves in the positive direction.
    ///
    /// Two moves in a row have to agree. If they don't, another star was taken for this one, or the gears weren't
    /// engaged yet.
    /// - Parameters:
    ///   - axis: The axis, with its gears engaged in the positive direction.
    ///   - start: The star now.
    ///   - scale: The factor to shorten the moves by. Valid range: above 0, at most 1.
    ///   - pace: As in `calibrate`.
    /// - Returns: How far the star moves for each arcsecond, in pixels, and the star afterwards.
    /// - Throws: `TelescopeError.starLost` when the moves don't agree, and as `run`.
    private func measureResponse(
        _ axis: Axis, from start: Sighting, scale: Double, pace: Double?
    ) async throws -> (response: Vector2, end: Sighting) {
        var distance = Self.probe * scale
        var last = try await stepper.shift(axis, .positive, by: distance, from: start)
        var searched = distance
        var measuredMoves = 0
        while measuredMoves < Self.mostMeasuredMoves {
            let clear = await stepper.clearMove
            let earlier = last.moved * (1 / distance)
            let uncertainty = await watcher.uncertainty / distance
            guard last.moved.length >= max(clear, Self.following * (pace ?? 0) * distance) else {
                // The gears aren't engaged after all. Long moves would throw the star out once they are.
                guard searched < Self.longestSearch else { throw TelescopeError.barelyMoved(axis) }
                distance = await step(after: distance, searched: searched, scale: scale, pace: pace)
                searched += distance
                last = try await stepper.shift(axis, .positive, by: distance, from: last.end)
                continue
            }
            measuredMoves += 1
            let wanted = max(
                min(
                    Self.measuredMove * scale * (await watcher.shorterSide),
                    await room(from: last.end.position, toward: last.moved)), clear)
            // Not much shorter than the first one either, in case another star made the last one look long.
            let next = distance * min(wanted / last.moved.length, Self.largestGrowth)
            let known = pace.map { wanted / $0 } ?? .infinity
            distance = min(max(min(next, known), Self.probe * scale / 2), Self.longestMeasuredMove)
            searched += distance
            last = try await stepper.shift(axis, .positive, by: distance, from: last.end)
            let response = last.moved * (1 / distance)
            let isLongEnough = last.moved.length >= wanted / 2 || searched >= Self.longestSearch
            let allowed = Self.agreement * response.length + 2 * uncertainty
            if isLongEnough, last.moved.length >= clear, (response - earlier).length <= allowed {
                return (response, last.end)
            }
        }
        throw TelescopeError.starLost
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

    /// How long the next step is while the star doesn't follow yet.
    /// - Parameters:
    ///   - last: The last step in arcseconds.
    ///   - searched: How far the axis has turned so far without the star following, in arcseconds.
    ///   - scale: The factor to shorten the steps by. Valid range: above 0, at most 1.
    ///   - pace: As in `calibrate`.
    /// - Returns: The step in arcseconds.
    private func step(after last: Double, searched: Double, scale: Double, pace: Double?) async -> Double {
        let usual = searched < Self.patience ? Self.steps.largest * scale : Self.longSteps
        guard let pace else { return min(last * 2, usual) }
        let known = min(Self.knownStep.move * scale * (await watcher.shorterSide) / pace, Self.knownStep.longest)
        return min(last * 2, max(usual, known))
    }

    /// Turns an axis step by step until the star moves.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - direction: Which way.
    ///   - start: The star before the first step.
    ///   - scale: The factor to shorten the steps by. Valid range: above 0, at most 1.
    ///   - pace: As in `calibrate`.
    ///   - way: Where the star should go, as a vector of length 1, or nil when that isn't known yet.
    /// - Returns: How far the motor turned in arcseconds, how the star moved in pixels, and the star afterwards.
    /// - Throws: `TelescopeError.barelyMoved` when it doesn't move, and as `run`.
    private func turnUntilStarMoves(
        _ axis: Axis, _ direction: Direction, from start: Sighting, scale: Double, pace: Double?,
        toward way: Vector2? = nil
    ) async throws -> (turned: Double, moved: Vector2, end: Sighting) {
        var step = Self.steps.first * scale
        var turned = 0.0
        var moved = Vector2.zero
        var sighting = start
        var origin = start.position
        while turned < Self.longestSearch {
            let distance = step
            let result = try await stepper.shift(axis, direction, by: distance, from: sighting)
            sighting = result.end
            moved += result.moved
            turned += distance
            step = await self.step(after: step, searched: turned, scale: scale, pace: pace)
            let clear = await stepper.clearMove
            guard moved.length >= clear else { continue }
            // Creeping along in the slack doesn't count.
            if let pace, result.moved.length < Self.following * pace * distance { continue }
            if (sighting.position - origin).length < clear {
                // The star stands still, so it only seemed to drift: it was still coming to rest.
                try await watcher.measureDrift(seconds: Self.driftTime)
            } else if let way {
                let along = moved.x * way.x + moved.y * way.y
                if along >= Self.sameWay * moved.length { return (turned, moved, sighting) }
                // Still coasting on from the move before, or another star.
                guard await moved.length <= Self.longestCoast * watcher.shorterSide else {
                    throw TelescopeError.starLost
                }
            } else {
                return (turned, moved, sighting)
            }
            sighting = try await watcher.measure()
            origin = sighting.position
            moved = .zero
        }
        throw TelescopeError.barelyMoved(axis)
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
        try await stepper.turn(axis, direction, by: abs(arcseconds) + slack)
    }
}

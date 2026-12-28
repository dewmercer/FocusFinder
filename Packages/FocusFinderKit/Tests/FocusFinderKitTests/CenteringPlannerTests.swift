// Packages/FocusFinderKit/Tests/FocusFinderKitTests/CenteringPlannerTests.swift
//
// Purpose:
//   Tests of the mount model, the drift estimate and the planning of centering moves.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import Testing

/// A calibration with a turned and mirrored picture.
private let turned = MountCalibration(
    response: PerAxis(azimuth: Vector2(x: -1.2, y: 0.9), altitude: Vector2(x: 0.9, y: 1.2)),
    backlash: PerAxis(azimuth: 60, altitude: 30)
)

/// How far moves turn an axis when there is no backlash, in arcseconds.
/// - Parameters:
///   - moves: The moves.
///   - axis: The axis.
/// - Returns: The sum, negative for the negative direction.
private func total(_ moves: [AxisMove], _ axis: Axis) -> Double {
    moves.filter { $0.axis == axis }.reduce(0) { $0 + Double($1.direction.rawValue) * $1.arcseconds }
}

/// Planning the moves that center a star.
@Suite struct CenteringPlannerTests {
    /// Both axes last moved in their finish direction.
    private let engaged = PerAxis<Direction?>(azimuth: .positive, altitude: .positive)
    /// Finishing up and to the right.
    private let upRight = PerAxis<Direction>(azimuth: .positive, altitude: .positive)

    /// The motion that shifts the star by a given amount is found for a turned, mirrored picture.
    @Test func invertsResponse() throws {
        let shift = turned.response.azimuth * 50 + turned.response.altitude * -20
        let motion = try #require(turned.motion(for: shift))
        #expect(abs(motion.azimuth - 50) < 1e-9 && abs(motion.altitude + 20) < 1e-9)
    }

    /// Axes that move the star along the same line can't center it.
    @Test func rejectsParallelAxes() {
        var calibration = turned
        calibration.response.altitude = turned.response.azimuth * -2
        #expect(!calibration.isUsable)
        #expect(calibration.motion(for: Vector2(x: 1, y: 1)) == nil)
        #expect(plan(Vector2(x: 90, y: 0), calibration: calibration).isEmpty)
        #expect(turned.isUsable)
    }

    /// Nothing is left to do for a centered star with the gears engaged.
    @Test func doesNothingWhenCentered() {
        #expect(plan(Vector2(x: 0.5, y: 0.5)).isEmpty)
    }

    /// A centered star still needs a final approach when an axis last moved the other way.
    @Test func approachesAgainWhenGearsAreNotEngaged() {
        let last = PerAxis<Direction?>(azimuth: .negative, altitude: .positive)
        let moves = plan(.zero, last: last)
        #expect(moves.allSatisfy { $0.axis == .azimuth })
        #expect(moves.last?.direction == .positive)
        // 30" on, as the slack is used up already, then those 30" and the 60" of backlash to come back.
        #expect(moves.count == 2 && abs(moves[0].arcseconds - 30) < 0.01 && abs(moves[1].arcseconds - 90) < 0.01)
    }

    /// A star that has to go along the finish direction needs one move for each axis.
    @Test func movesStraightAlongFinishDirection() {
        let moves = plan(turned.response.azimuth * -100 + turned.response.altitude * -40)
        #expect(moves.count == 2)
        #expect(abs(total(moves, .azimuth) - 100) < 0.01 && abs(total(moves, .altitude) - 40) < 0.01)
    }

    /// Backlash is added when the axis last moved the other way.
    @Test func addsBacklashOnReversal() {
        let last = PerAxis<Direction?>(azimuth: .negative, altitude: .positive)
        let moves = plan(turned.response.azimuth * -100, last: last)
        #expect(moves.count == 1 && abs(total(moves, .azimuth) - 160) < 0.01)
    }

    /// Against the finish direction, the axis goes past the target and comes back.
    @Test func overshootsAndReturns() {
        let moves = plan(turned.response.azimuth * 100)
        #expect(moves.map(\.direction) == [.negative, .positive])
        // Margin 30", backlash 60": 100 + 30 + 60 back, then 30 + 60 forward.
        #expect(abs(moves[0].arcseconds - 190) < 0.01 && abs(moves[1].arcseconds - 90) < 0.01)
    }

    /// Whatever the finish directions, each axis that moves ends in its own.
    @Test(arguments: Direction.allCases, Direction.allCases)
    func endsInFinishDirection(azimuth: Direction, altitude: Direction) {
        let finish = PerAxis(azimuth: azimuth, altitude: altitude)
        for offset in [Vector2(x: 300, y: 80), Vector2(x: -200, y: 100), Vector2(x: 10, y: -400)] {
            let moves = plan(offset, finish: finish, last: PerAxis(azimuth: nil, altitude: nil))
            for axis in Axis.allCases {
                #expect(moves.last { $0.axis == axis }?.direction == finish[axis])
            }
        }
    }

    /// Moves stay within the allowed rates and times, however far the star is.
    @Test(arguments: [1.0, 5, 50, 500, 5000, 50000]) func limitsMoves(distance: Double) {
        for offset in [Vector2(x: distance, y: 0), Vector2(x: -distance, y: distance)] {
            for move in plan(offset, last: PerAxis(azimuth: nil, altitude: nil)) {
                #expect((1...2).contains(move.rate) && move.seconds > 0 && move.seconds <= 4)
            }
        }
    }

    /// A long way is split into several moves, because the motors are never run fast, and is still covered in full.
    @Test(arguments: [-1500.0, -300, 300, 1500]) func splitsLongMoves(distance: Double) {
        let moves = plan(turned.response.azimuth * -distance)
        #expect(moves.count > 1 && abs(total(moves, .azimuth) - distance) < 60.01)
        #expect(moves.last?.direction == .positive)
        #expect(moves.allSatisfy { $0.rate <= 2 && $0.seconds <= 4 })
    }

    /// The calibration can be saved and read back.
    @Test func encodesCalibration() throws {
        let data = try JSONEncoder().encode(turned)
        #expect(try JSONDecoder().decode(MountCalibration.self, from: data) == turned)
    }

    /// Plans with the usual settings.
    /// - Parameters:
    ///   - offset: Where the star is, measured from the center.
    ///   - calibration: The calibration.
    ///   - finish: The finish directions, or nil for up and right.
    ///   - last: The last directions, or nil for both engaged.
    /// - Returns: The moves.
    private func plan(
        _ offset: Vector2, calibration: MountCalibration = turned,
        finish: PerAxis<Direction>? = nil, last: PerAxis<Direction?>? = nil
    ) -> [AxisMove] {
        CenteringPlanner.moves(
            offset: offset, calibration: calibration, finish: finish ?? upRight,
            lastDirection: last ?? engaged, tolerance: 2)
    }
}

/// Measuring how a star drifts.
@Suite struct DriftEstimatorTests {
    /// The drift is right within 5% in spite of noisy positions.
    @Test func measuresVelocity() throws {
        var estimator = DriftEstimator()
        for step in 0..<20 {
            let time = Double(step) * 0.1
            let wobble = step.isMultiple(of: 2) ? 0.3 : -0.3
            estimator.add(time: 100 + time, position: Vector2(x: 40 - 12 * time + wobble, y: 9 + 20 * time - wobble))
        }
        let velocity = try #require(estimator.velocity)
        #expect((velocity - Vector2(x: -12, y: 20)).length < 0.05 * 23.3)
    }

    /// One moment is not enough to see a drift.
    @Test func needsTwoMoments() {
        var estimator = DriftEstimator()
        #expect(estimator.velocity == nil)
        estimator.add(time: 1, position: .zero)
        estimator.add(time: 1, position: Vector2(x: 5, y: 5))
        #expect(estimator.velocity == nil)
    }
}

// Packages/FocusFinderKit/Tests/FocusFinderKitTests/MountTests.swift
//
// Purpose:
//   Tests of moving the mount, calibrating it and centering a star, on the simulated telescope.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import HandControl
import Simulation
import Telescope
import Testing

/// Timed moves.
@Suite struct MountMoverTests {
    /// A move ends with a stop and is remembered.
    @Test func movesAndStops() async throws {
        let test = try await TestTelescope()
        try await test.mover.perform(AxisMove(axis: .altitude, direction: .negative, rate: 2, seconds: 1))
        #expect(!test.telescope.isMoving)
        #expect(await test.mover.lastDirection == PerAxis(azimuth: nil, altitude: .negative))
    }

    /// Cancelling in the middle of a move still stops the motor.
    @Test func stopsWhenCancelled() async throws {
        let test = try await TestTelescope()
        let mover = MountMover(handControl: test.control, clock: CancellingClock(clock: test.clock))
        let task = Task {
            try await mover.perform(AxisMove(axis: .azimuth, direction: .positive, rate: 5, seconds: 4))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        try await test.clock.sleep(1)
        #expect(!test.telescope.isMoving)
    }

    /// When the cable is pulled during a move, the user is told that the mount may still be moving.
    @Test func reportsStopThatCannotBeConfirmed() async throws {
        let test = try await TestTelescope()
        let mover = MountMover(
            handControl: test.control, clock: UnpluggingClock(clock: test.clock, telescope: test.telescope))
        await #expect(throws: TelescopeError.stopNotConfirmed) {
            try await mover.perform(AxisMove(axis: .azimuth, direction: .positive, rate: 1, seconds: 1))
        }
        #expect(await mover.stopAll() == false)
    }
}

/// A clock during whose waits the hand control's cable is pulled.
private struct UnpluggingClock: TelescopeClock {
    /// The clock that counts the time.
    let clock: VirtualClock
    /// The telescope that loses its cable.
    let telescope: SimulatedTelescope

    /// The time in seconds.
    var now: Double { clock.now }

    /// Pulls the cable and waits.
    /// - Parameter seconds: How long.
    /// - Throws: `CancellationError` when the task is cancelled.
    func sleep(_ seconds: Double) async throws {
        telescope.unplug()
        try await clock.sleep(seconds)
    }
}

/// Calibrating the mount.
@Suite struct CalibratorTests {
    /// The response and the backlash are found for different gears, motors, pictures and drifts.
    @Test(
        arguments: [
            (PerAxis(azimuth: 0.0, altitude: 120.0), Vector2.zero, 1.0),
            (PerAxis(azimuth: 40.0, altitude: 0.0), Vector2(x: 5, y: -3), 1.1),
            (PerAxis(azimuth: 120.0, altitude: 40.0), Vector2(x: -4, y: -4.5), 0.9),
            (PerAxis(azimuth: 300.0, altitude: 200.0), Vector2.zero, 1.0),
        ])
    func learnsMount(backlash: PerAxis<Double>, drift: Vector2, speed: Double) async throws {
        let test = try await TestTelescope { setup in
            setup.backlash = backlash
            setup.drift = drift
            setup.speed = PerAxis(azimuth: speed, altitude: 1)
        }
        let calibration = try await test.calibrate()
        #expect(calibration.isUsable && !test.telescope.isMoving)
        for axis in Axis.allCases {
            // With a motor that is 10% fast, 1 nominal arcsecond moves the star 10% further and uses up 10% more play.
            let factor = axis == .azimuth ? speed : 1
            let expected = TestTelescope.response[axis] * factor
            #expect((calibration.response[axis] - expected).length < 0.05 * expected.length)
            #expect(abs(calibration.backlash[axis] - backlash[axis] / factor) < 10)
        }
    }

    /// At a real telescope's scale of 2.5 pixels for each arcsecond, the star stays in the picture.
    @Test func keepsStarInPictureAtLongFocalLength() async throws {
        let test = try await TestTelescope { setup in
            setup.response = PerAxis(azimuth: Vector2(x: 2.5, y: 0), altitude: Vector2(x: 0, y: -2.5))
        }
        let calibration = try await test.calibrate()
        #expect((calibration.response.azimuth - Vector2(x: 2.5, y: 0)).length < 0.13)
        #expect(abs(calibration.backlash.azimuth - 50) < 10)
    }

    /// The star is back near the middle afterwards.
    @Test func bringsStarBack() async throws {
        let test = try await TestTelescope()
        _ = try await test.calibrate()
        let star = try #require(try await test.stars().first)
        #expect((star.position - TestTelescope.center).length < 25)
    }

    /// Without a star there is nothing to calibrate with.
    @Test func needsStar() async throws {
        let test = try await TestTelescope { $0.stars = [] }
        await #expect(throws: TelescopeError.noStar) { try await test.calibrate() }
    }

    /// Motors that don't move the star are reported, with the axis.
    @Test func reportsStuckAxis() async throws {
        let test = try await TestTelescope { $0.speed.altitude = 0.0001 }
        await #expect(throws: TelescopeError.barelyMoved(.altitude)) { try await test.calibrate() }
        #expect(!test.telescope.isMoving)
    }

    /// A star that drifts out of the picture ends the calibration.
    @Test func reportsStarLeavingPicture() async throws {
        let test = try await TestTelescope { $0.drift = Vector2(x: 60, y: 0) }
        await #expect(throws: TelescopeError.starLost) { try await test.calibrate() }
        #expect(!test.telescope.isMoving)
    }
}

/// Centering a star.
@Suite struct CentererTests {
    /// How far from the center a star may end up, in pixels.
    private let tolerance = 4.0

    /// A calibration as it would be measured on the usual test telescope.
    private let calibration = MountCalibration(
        response: TestTelescope.response, backlash: PerAxis(azimuth: 50, altitude: 30))

    /// Centers a star.
    /// - Parameters:
    ///   - test: The telescope.
    ///   - position: Where the star is.
    ///   - calibration: The calibration, or nil for the right one.
    ///   - finish: The finish directions.
    /// - Throws: What the centerer throws.
    private func center(
        _ test: TestTelescope, starAt position: Vector2, calibration: MountCalibration? = nil,
        finish: PerAxis<Direction> = PerAxis(azimuth: .positive, altitude: .positive)
    ) async throws {
        let star = try #require(StarDetector.nearest(to: position, in: try await test.stars(), within: 20))
        await test.watcher.follow(star)
        try await Centerer(
            mover: test.mover, watcher: test.watcher, calibration: calibration ?? self.calibration
        ).center(finish: finish, tolerance: tolerance)
    }

    /// The star ends in the middle and both axes moved last in the finish direction, for all directions.
    @Test(arguments: Direction.allCases, Direction.allCases)
    func centersInFinishDirection(azimuth: Direction, altitude: Direction) async throws {
        let place = Vector2(x: 370, y: 100)
        let test = try await TestTelescope { $0.stars = [.init(position: place, brightness: 300_000)] }
        let finish = PerAxis(azimuth: azimuth, altitude: altitude)
        try await center(test, starAt: place, finish: finish)
        let star = try #require(try await test.stars().first)
        #expect((star.position - TestTelescope.center).length < tolerance + 0.5)
        #expect(await test.mover.lastDirection == PerAxis(azimuth: azimuth, altitude: altitude))
        #expect(!test.telescope.isMoving)
    }

    /// A calibration that is somewhat off still gets the star to the middle.
    @Test func toleratesWrongCalibration() async throws {
        let place = Vector2(x: 90, y: 300)
        let test = try await TestTelescope { $0.stars = [.init(position: place, brightness: 300_000)] }
        var wrong = calibration
        wrong.response = PerAxis(
            azimuth: calibration.response.azimuth * 1.25, altitude: calibration.response.altitude)
        wrong.backlash = PerAxis(azimuth: 80, altitude: 10)
        try await center(test, starAt: place, calibration: wrong)
        let star = try #require(try await test.stars().first)
        #expect((star.position - TestTelescope.center).length < tolerance + 0.5)
    }

    /// Turning left and right moves a star less, the higher the telescope points. A calibration made at one altitude
    /// has to work at others: here it moves the star from a third as far to three times as far as calibrated.
    @Test(arguments: [0.33, 0.6, 1.7, 3.0], [Vector2(x: 90, y: 300), Vector2(x: 420, y: 60)])
    func worksAtOtherAltitudes(factor: Double, place: Vector2) async throws {
        let test = try await TestTelescope {
            $0.stars = [.init(position: place, brightness: 300_000)]
            $0.response = PerAxis(
                azimuth: TestTelescope.response.azimuth * factor, altitude: TestTelescope.response.altitude)
        }
        try await center(test, starAt: place)
        let star = try #require(try await test.stars().first)
        #expect((star.position - TestTelescope.center).length < tolerance + 0.5)
        #expect(await test.mover.lastDirection == PerAxis(azimuth: .positive, altitude: .positive))
    }

    /// The same star drifting as it does without tracking, at the scale of a C8: 15 arcseconds a second.
    @Test func leadsDriftingStarAtLongFocalLength() async throws {
        let place = Vector2(x: 330, y: 230)
        let scale = 3.0
        let test = try await TestTelescope {
            $0.stars = [.init(position: place, brightness: 300_000)]
            $0.response = PerAxis(azimuth: $0.response.azimuth * scale, altitude: $0.response.altitude * scale)
            $0.drift = Vector2(x: 12, y: -13)
        }
        var fitting = calibration
        fitting.response = PerAxis(
            azimuth: calibration.response.azimuth * scale, altitude: calibration.response.altitude * scale)
        try await center(test, starAt: place, calibration: fitting)
        let star = try #require(try await test.stars().first)
        #expect((star.position - TestTelescope.center).length < tolerance + 8)
    }

    /// A drifting star is caught in the middle.
    @Test func leadsDriftingStar() async throws {
        let place = Vector2(x: 330, y: 230)
        let test = try await TestTelescope {
            $0.stars = [.init(position: place, brightness: 300_000)]
            $0.drift = Vector2(x: 5, y: -3)
        }
        try await center(test, starAt: place)
        let star = try #require(try await test.stars().first)
        // It has drifted on for the time of one or two pictures.
        #expect((star.position - TestTelescope.center).length < tolerance + 3)
    }

    /// The chosen star is centered, not the brighter one beside it.
    @Test func staysWithChosenStar() async throws {
        let place = Vector2(x: 330, y: 230)
        let test = try await TestTelescope {
            $0.stars = [
                .init(position: place, brightness: 100_000),
                .init(position: place + Vector2(x: -45, y: 10), brightness: 600_000),
            ]
        }
        try await center(test, starAt: place)
        let stars = try await test.stars()
        let star = try #require(StarDetector.nearest(to: TestTelescope.center, in: stars, within: 10))
        #expect(stars.count == 2 && star == stars.last)
    }

    /// A star that disappears ends the centering with the motors stopped.
    @Test func reportsLostStar() async throws {
        let place = Vector2(x: 330, y: 230)
        let test = try await TestTelescope { $0.stars = [.init(position: place, brightness: 300_000)] }
        var mirrored = calibration
        mirrored.response = PerAxis(
            azimuth: calibration.response.azimuth * -1, altitude: calibration.response.altitude * -1)
        // The wrong way round, the star goes out of the picture.
        await #expect(throws: TelescopeError.self) {
            try await center(test, starAt: place, calibration: mirrored)
        }
        #expect(!test.telescope.isMoving)
    }
}

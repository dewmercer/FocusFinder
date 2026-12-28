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
import Synchronization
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
            try await mover.perform(AxisMove(axis: .azimuth, direction: .positive, rate: 2, seconds: 4))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        try await test.clock.sleep(1)
        #expect(!test.telescope.isMoving)
    }

    /// After a move that was cut short, nobody knows whether the backlash was taken up, unless it was before.
    @Test func forgetsDirectionWhenCancelled() async throws {
        let test = try await TestTelescope()
        let mover = MountMover(handControl: test.control, clock: CancellingClock(clock: test.clock))
        /// Starts a move that is cut short.
        /// - Parameter direction: Its direction.
        func cutShort(_ direction: Direction) async {
            let task = Task {
                try await mover.perform(AxisMove(axis: .azimuth, direction: direction, rate: 2, seconds: 4))
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        await cutShort(.positive)
        #expect(await mover.lastDirection.azimuth == nil)
        try await test.mover.perform(AxisMove(axis: .azimuth, direction: .positive, rate: 2, seconds: 1))
        #expect(await test.mover.lastDirection.azimuth == .positive)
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

    /// A move that takes the star out of the picture is taken back, and calibrating goes on more gently. Here the
    /// steps that look for the backlash are much too long for the picture.
    @Test(arguments: [4.0, 6, 9], [0.0, 60, 150])
    func bringsBackLostStar(scale: Double, backlash: Double) async throws {
        let test = try await TestTelescope { setup in
            setup.response = PerAxis(azimuth: Vector2(x: scale, y: 0), altitude: Vector2(x: 0, y: -scale))
            setup.backlash = PerAxis(azimuth: backlash, altitude: backlash)
        }
        let calibration = try await test.calibrate()
        #expect((calibration.response.azimuth - Vector2(x: scale, y: 0)).length < 0.08 * scale)
        #expect((calibration.response.altitude - Vector2(x: 0, y: -scale)).length < 0.08 * scale)
        #expect(abs(calibration.backlash.azimuth - backlash) < 10 && !test.telescope.isMoving)
        #expect((try #require(try await test.stars().first).position - TestTelescope.center).length < 90)
    }

    /// The older manuals of the SE mounts give other speeds for the rates than those of the NexStar+: half as fast from
    /// rate 3 on, and a quarter as fast below. The star stays in reach, and centering works afterwards.
    @Test(arguments: [0.4, 2.5]) func copesWithOtherRates(scale: Double) async throws {
        let test = try await TestTelescope { setup in
            setup.rates = [1, 0.25, 0.25, 0.5, 0.5, 0.5, 1, 1, 1, 1]
            setup.response = PerAxis(azimuth: Vector2(x: scale, y: 0), altitude: Vector2(x: 0, y: -scale))
        }
        let calibration = try await test.calibrate()
        #expect(calibration.isUsable)
        try await test.mover.perform(
            AxisMove(axis: .azimuth, direction: .negative, rate: 2, seconds: 4 / max(scale, 1)))
        try await Centerer(mover: test.mover, watcher: test.watcher, calibration: calibration)
            .center(finish: PerAxis(azimuth: .positive, altitude: .positive), tolerance: 4)
        #expect((try #require(try await test.stars().first).position - TestTelescope.center).length < 5)
    }

    /// It doesn't matter at which edge the star starts, so which way it leaves.
    @Test(arguments: [Vector2(x: 445, y: 180), Vector2(x: 35, y: 180), Vector2(x: 240, y: 35), Vector2(x: 240, y: 325)])
    func calibratesFromEdge(place: Vector2) async throws {
        let test = try await TestTelescope { setup in
            setup.stars = [.init(position: place, brightness: 300_000)]
            setup.response = PerAxis(azimuth: Vector2(x: 2.5, y: 0), altitude: Vector2(x: 0, y: -2.5))
        }
        let calibration = try await test.calibrate()
        #expect((calibration.response.azimuth - Vector2(x: 2.5, y: 0)).length < 0.2)
        #expect((calibration.response.altitude - Vector2(x: 0, y: -2.5)).length < 0.2)
    }

    /// The star that comes back is recognized, though another one stays in the picture all the time.
    @Test func bringsBackSameStar() async throws {
        let test = try await TestTelescope { setup in
            setup.stars = [
                .init(position: TestTelescope.center, brightness: 1_000_000),
                .init(position: Vector2(x: 60, y: 60), brightness: 250_000),
            ]
            setup.response = PerAxis(azimuth: Vector2(x: 6, y: 0), altitude: Vector2(x: 0, y: -6))
        }
        let calibration = try await test.calibrate()
        #expect((calibration.response.azimuth - Vector2(x: 6, y: 0)).length < 0.5)
        #expect((try #require(try await test.stars().first).position - TestTelescope.center).length < 90)
    }

    /// An artificial star with several points that are all overexposed, as seen on a real C8. After a move a neighbor may
    /// be where the star was; only the whole pattern tells how far they went.
    @Test(.serialized, arguments: [2.5, -2.5], [200.0]) func followsGroupOfEqualStars(
        scale: Double, backlash: Double
    ) async throws {
        let places = [(766.0, 102.0), (1091, 159), (614, 394), (1139, 484), (844, 629)]
        let response = PerAxis(azimuth: Vector2(x: -scale, y: 0), altitude: Vector2(x: 0, y: scale))
        let test = try await TestTelescope { setup in
            setup.width = 1920
            setup.height = 1080
            setup.stars = places.map { .init(position: Vector2(x: $0.0, y: $0.1), brightness: 20_000_000) }
            setup.response = response
            setup.backlash = PerAxis(azimuth: backlash, altitude: backlash)
        }
        let messages = Mutex([String]())
        let calibration = try await Calibrator(mover: test.mover, watcher: test.watcher).run { text in
            messages.withLock { $0.append(text) }
        }
        #expect(!messages.withLock { $0.contains { $0.contains("left the picture") } })
        for axis in Axis.allCases {
            #expect((calibration.response[axis] - response[axis]).length < 0.1 * abs(scale))
            #expect(abs(calibration.backlash[axis] - backlash) < 15)
        }
    }

    /// A mount like the owner's: much backlash, motors that start late, so that short moves hardly count, and a
    /// telescope that still coasts when calibrating begins. The slack is taken up all the same.
    @Test(.serialized, arguments: [50.0, 350], [0.3, 0.6]) func takesUpAllBacklash(
        backlash: Double, startDelay: Double
    ) async throws {
        let response = PerAxis(azimuth: Vector2(x: -1.2, y: -0.2), altitude: Vector2(x: -0.2, y: 1.2))
        let test = try await TestTelescope { setup in
            setup.width = 960
            setup.height = 540
            setup.stars = [.init(position: Vector2(x: 417, y: 198), brightness: 800_000)]
            setup.response = response
            setup.backlash = PerAxis(azimuth: backlash, altitude: backlash)
            setup.rates = [1, 0.5, 0.5, 0.5, 0.5, 0.5, 1, 1, 1, 1]
            setup.unrest = 0.8
            setup.startDelay = startDelay
            setup.settling = 1.5
        }
        // The telescope still coasts from being pointed.
        try await test.mover.perform(AxisMove(axis: .azimuth, direction: .negative, rate: 2, seconds: 4))
        let messages = Mutex([String]())
        let calibration = try await Calibrator(mover: test.mover, watcher: test.watcher).run { text in
            messages.withLock { $0.append(text) }
        }
        #expect(!messages.withLock { $0.contains { $0.contains("left the picture") } })
        for axis in Axis.allCases {
            // The late start makes every move a little shorter than it should be.
            let real = response[axis] * 0.5
            #expect((calibration.response[axis] - real).length < 0.35 * real.length)
            // The motor turns half as fast as the app thinks, so the backlash looks twice as large.
            #expect(calibration.backlash[axis] > 1.6 * backlash)
        }
    }

    /// As measured on the owner's telescope: the altitude axis has very much slack, in which the star creeps along
    /// slowly. That isn't taken for the gears engaging. A star that starts near the edge leaves the picture and is
    /// brought back through all the slack.
    @Test(.serialized, arguments: [417.0, 90]) func tellsCreepingFromFollowing(start: Double) async throws {
        let response = PerAxis(azimuth: Vector2(x: -1.1, y: -0.25), altitude: Vector2(x: 0.3, y: -1.2))
        let test = try await TestTelescope { setup in
            setup.width = 960
            setup.height = 540
            setup.stars = [.init(position: Vector2(x: start, y: 270), brightness: 800_000)]
            setup.response = response
            setup.backlash = PerAxis(azimuth: 250, altitude: 800)
            setup.rates = [1, 0.5, 0.5, 0.5, 0.5, 0.5, 1, 1, 1, 1]
            setup.unrest = 0.2
            setup.startDelay = 0.2
            setup.settling = 0.5
            setup.creep = 0.05
        }
        let calibration = try await test.calibrate()
        for axis in Axis.allCases {
            let real = response[axis] * 0.5
            #expect((calibration.response[axis] - real).length < 0.3 * real.length)
            let backlash = axis == .azimuth ? 500.0 : 1600
            #expect(abs(calibration.backlash[axis] - backlash) < 0.35 * backlash)
        }
    }

    /// With short exposures the air makes the star jump by a few pixels. That is not taken for the gears engaging, so the
    /// star never leaves the picture, at the scale of a C8 with backlash like that of an 8SE.
    @Test(.serialized, arguments: [2.0, 4], [60.0, 250]) func copesWithUnrest(unrest: Double, backlash: Double)
        async throws
    {
        let test = try await TestTelescope { setup in
            setup.width = 960
            setup.height = 540
            setup.stars = [.init(position: Vector2(x: 480, y: 270), brightness: 800_000)]
            setup.response = PerAxis(azimuth: Vector2(x: -2.4, y: 0.3), altitude: Vector2(x: 0.3, y: 2.4))
            setup.backlash = PerAxis(azimuth: backlash, altitude: backlash)
            setup.unrest = unrest
        }
        let messages = Mutex([String]())
        let calibration = try await Calibrator(mover: test.mover, watcher: test.watcher).run { text in
            messages.withLock { $0.append(text) }
        }
        #expect(!messages.withLock { $0.contains { $0.contains("left the picture") } })
        for axis in Axis.allCases {
            let expected = [Axis.azimuth: Vector2(x: -2.4, y: 0.3), .altitude: Vector2(x: 0.3, y: 2.4)][axis] ?? .zero
            #expect((calibration.response[axis] - expected).length < 0.15 * expected.length)
            #expect(abs(calibration.backlash[axis] - backlash) < 15)
        }
    }

    /// With many stars around, another one is easily taken for the star that has just left the picture. In these skies
    /// that gave wrong calibrations.
    /// - Parameter seed: Chooses the sky, the camera's rotation, the magnification and the gears.
    @Test(arguments: [19, 44, 51, 71, 76, 107]) func isNotMisledByOtherStars(seed: Int) async throws {
        var random = SeededGenerator(state: UInt64(seed))
        let scale = [1.2, 2.5, 5, 9][seed % 4]
        let angle = Double.random(in: 0...6.28, using: &random)
        let mirror = Bool.random(using: &random) ? 1.0 : -1
        let backlash = Double.random(in: 0...150, using: &random)
        let isSlow = Bool.random(using: &random)
        var stars = (0..<6).map { _ in
            SimulatedTelescope.SkyStar(
                position: Vector2(
                    x: Double.random(in: -300...1260, using: &random),
                    y: Double.random(in: -200...740, using: &random)),
                brightness: Double.random(in: 200_000...1_500_000, using: &random))
        }
        stars.append(.init(position: Vector2(x: 520, y: 240), brightness: 800_000))
        let sky = stars
        let response = PerAxis(
            azimuth: Vector2(x: cos(angle), y: sin(angle)) * scale,
            altitude: Vector2(x: -sin(angle), y: cos(angle)) * (scale * mirror))
        let test = try await TestTelescope { setup in
            setup.width = 960
            setup.height = 540
            setup.stars = sky
            setup.response = response
            setup.backlash = PerAxis(azimuth: backlash, altitude: backlash)
            if isSlow { setup.rates = [1, 0.25, 0.25, 0.5, 0.5, 0.5, 1, 1, 1, 1] }
        }
        let calibration = try await test.calibrate()
        for axis in Axis.allCases {
            let expected = response[axis] * (isSlow ? 0.25 : 1)
            #expect((calibration.response[axis] - expected).length < 0.1 * expected.length)
        }
    }

    /// When the star is really gone, the telescope ends up pointing where it did.
    @Test func returnsWhenStarStaysAway() async throws {
        let test = try await TestTelescope()
        let mover = test.mover
        let telescope = test.telescope
        // The star goes out for good as soon as the mount has moved.
        let watcher = StarWatcher(
            frames: FadingFrames(camera: telescope.camera, isFading: { await mover.lastDirection.azimuth != nil }),
            clock: test.clock)
        await #expect(throws: TelescopeError.starLost) {
            try await Calibrator(mover: mover, watcher: watcher).run { _ in }
        }
        #expect(!telescope.isMoving)
        #expect((try #require(try await test.stars().first).position - TestTelescope.center).length < 25)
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
        await test.watcher.follow(star, exposure: Exposure(seconds: 0.2, gain: 200))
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

    /// As measured on the owner's telescope: very much slack, gears that grip softly, and coasting. The star is
    /// centered at the first attempt, without ever going far past the center.
    /// The motors may also start so gently that a move of a second hardly shifts the star: measured were 1, 3, 13, 73
    /// and 140 pixels in 0.5, 1, 2, 3 and 4 seconds.
    @Test(
        .serialized, arguments: [Vector2(x: 760, y: 200), Vector2(x: 300, y: 420), Vector2(x: 520, y: 250)],
        [false, true])
    func centersWithMuchSlack(place: Vector2, startsGently: Bool) async throws {
        let test = try await TestTelescope { setup in
            setup.width = 960
            setup.height = 540
            setup.stars = [.init(position: place, brightness: 800_000)]
            setup.response = PerAxis(azimuth: Vector2(x: -0.56, y: -0.04), altitude: Vector2(x: 0.03, y: -0.64))
            setup.backlash = PerAxis(azimuth: 900, altitude: 1600)
            setup.rates = [1, 0.5, 0.5, 0.5, 0.5, 0.5, 1, 1, 1, 1]
            setup.unrest = 0.3
            setup.startDelay = startsGently ? 0.5 : 0.1
            if startsGently {
                setup.ramp = 3
                setup.rates = [Double](repeating: 1, count: 10)
            }
            setup.settling = startsGently ? 4 : 0.8
            setup.softness = 250
        }
        let measured = MountCalibration(
            response: PerAxis(azimuth: Vector2(x: -0.28, y: -0.02), altitude: Vector2(x: 0.015, y: -0.32)),
            backlash: PerAxis(azimuth: 1810, altitude: 3206))
        await test.watcher.follow(
            try #require(try await test.stars().first), exposure: Exposure(seconds: 0.2, gain: 200))
        let center = Vector2(x: 480, y: 270)
        let farthest = Mutex(0.0)
        try await Centerer(mover: test.mover, watcher: test.watcher, calibration: measured)
            .center(finish: PerAxis(azimuth: .positive, altitude: .positive), tolerance: tolerance) { position in
                farthest.withLock { $0 = max($0, (position - center).length) }
            }
        // The star stays there: the telescope no longer coasts.
        try await test.clock.sleep(15)
        let end = try await test.watcher.measure().position
        #expect((end - center).length < tolerance + 1)
        #expect(farthest.withLock { $0 } < (place - center).length + 80)
        #expect(await test.mover.lastDirection == PerAxis(azimuth: .positive, altitude: .positive))
    }

    /// A telescope with much slack that still coasts when centering starts looks as if the star drifted. It is centered in
    /// steps all the same: moves planned ahead would throw the star far out.
    @Test func centersWhileCoasting() async throws {
        let test = try await TestTelescope { setup in
            setup.width = 960
            setup.height = 540
            setup.stars = [.init(position: Vector2(x: 300, y: 200), brightness: 800_000)]
            setup.response = PerAxis(azimuth: Vector2(x: -0.28, y: -0.02), altitude: Vector2(x: 0.015, y: -0.32))
            setup.backlash = PerAxis(azimuth: 1000, altitude: 1500)
            setup.drift = Vector2(x: 0.2, y: 0.6)
        }
        let measured = MountCalibration(
            response: PerAxis(azimuth: Vector2(x: -0.28, y: -0.02), altitude: Vector2(x: 0.015, y: -0.32)),
            backlash: PerAxis(azimuth: 1000, altitude: 1500))
        let star = try #require(try await test.stars().first)
        await test.watcher.follow(star, exposure: Exposure(seconds: 0.2, gain: 200))
        let steps = Mutex(0)
        try await Centerer(mover: test.mover, watcher: test.watcher, calibration: measured)
            .center(finish: PerAxis(azimuth: .positive, altitude: .positive), tolerance: tolerance) { _ in
                steps.withLock { $0 += 1 }
            }
        let end = try await test.watcher.measure().position
        #expect((end - Vector2(x: 480, y: 270)).length < tolerance + 3)
        #expect(steps.withLock { $0 } > 0)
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

    /// The first moves may be longer or shorter than planned, because the backlash may be taken up already or not.
    /// That must not be mistaken for a wrong calibration.
    @Test(arguments: Direction.allCases, [50.0, 100, 180])
    func centersWithUnknownBacklash(before: Direction, backlash: Double) async throws {
        let play = PerAxis(azimuth: backlash, altitude: backlash)
        let test = try await TestTelescope {
            $0.stars = [.init(position: Vector2(x: 310, y: 130), brightness: 300_000)]
            $0.backlash = play
        }
        // Another mover turns the gears, so that the centerer doesn't know.
        let other = MountMover(handControl: test.control, clock: test.clock)
        for axis in Axis.allCases {
            try await other.perform(AxisMove(axis: axis, direction: before, rate: 2, seconds: 1.6))
        }
        let star = try #require(try await test.stars().first)
        var fitting = calibration
        fitting.backlash = play
        try await center(test, starAt: star.position, calibration: fitting)
        let end = try #require(try await test.stars().first).position
        #expect((end - TestTelescope.center).length < tolerance + 0.5)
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

    /// A star that looks much brighter because of a longer exposure is still the same star.
    @Test func recognizesStarAfterExposureChange() async throws {
        let test = try await TestTelescope()
        try await test.watcher.followStarNearestCenter()
        try await test.telescope.camera.setExposure(seconds: 0.02, gain: 200)
        #expect((try await test.watcher.measure().position - TestTelescope.center).length < 1)
        try await test.telescope.camera.setExposure(seconds: 0.2, gain: 240)
        #expect((try await test.watcher.measure().position - TestTelescope.center).length < 1)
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

/// Pictures that go black.
private struct FadingFrames: FrameSource {
    /// The camera.
    let camera: any Camera
    /// Whether the pictures are black by now.
    let isFading: @Sendable () async -> Bool

    /// Takes pictures until one was begun late enough.
    /// - Parameter time: When the exposure may begin at the earliest.
    /// - Returns: The picture, or a black one.
    /// - Throws: `CameraError` when the camera is gone, or `CancellationError`.
    func frame(startingAfter time: Double) async throws -> Frame {
        let frame = try await DirectFrames(camera: camera).frame(startingAfter: time)
        guard await isFading() else { return frame }
        let image = GrayImage(
            width: frame.image.width, height: frame.image.height,
            pixels: [UInt16](repeating: 800, count: frame.image.pixels.count))
        return Frame(image: image, startTime: frame.startTime, exposure: frame.exposure)
    }
}

/// Random numbers that are the same each time.
private struct SeededGenerator: RandomNumberGenerator {
    /// What the next number follows from.
    var state: UInt64

    /// The next number, by the SplitMix64 method.
    /// - Returns: The number.
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

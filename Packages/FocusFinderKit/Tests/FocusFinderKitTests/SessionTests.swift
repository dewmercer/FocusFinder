// Packages/FocusFinderKit/Tests/FocusFinderKitTests/SessionTests.swift
//
// Purpose:
//   Tests of the session that ties camera, mount and focus together, in accelerated real time.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import HandControl
import Simulation
import Telescope
import Testing

/// Real time that runs faster, since camera and mount work at the same time here.
private struct FastClock: TelescopeClock {
    /// How many times faster it runs.
    private static let factor = 4.0
    /// The real clock.
    private let clock = SystemClock()

    /// The time in fast seconds.
    var now: Double { clock.now * Self.factor }

    /// Waits.
    /// - Parameter seconds: How long, in fast seconds.
    /// - Throws: `CancellationError` when the task is cancelled.
    func sleep(_ seconds: Double) async throws { try await clock.sleep(seconds / Self.factor) }
}

/// The session.
@MainActor @Suite(.serialized) struct SessionTests {
    /// The simulated telescope's time.
    private let clock = FastClock()
    /// Settings that nothing else uses.
    private let settings: UserDefaults
    /// Where the star is at the start.
    private let place = Vector2(x: 310, y: 130)

    /// Prepares empty settings.
    /// - Throws: An error when the system refuses them.
    init() throws { settings = try #require(UserDefaults(suiteName: "FocusFinderTests-\(UUID().uuidString)")) }

    /// A telescope with one star away from the center.
    /// - Parameter change: Changes the setup.
    /// - Returns: The telescope.
    private func telescope(_ change: (inout SimulatedTelescope.Setup) -> Void = { _ in }) -> SimulatedTelescope {
        var setup = SimulatedTelescope.Setup(
            width: 480, height: 360, stars: [.init(position: place, brightness: 1_000_000)],
            response: TestTelescope.response, backlash: PerAxis(azimuth: 50, altitude: 30), noise: 30)
        change(&setup)
        return SimulatedTelescope(setup, clock: clock)
    }

    /// A session with a telescope, connected and showing pictures.
    /// - Parameter telescope: The telescope.
    /// - Returns: The session.
    /// - Throws: An error when no picture comes.
    private func session(_ telescope: SimulatedTelescope) async throws -> TelescopeSession {
        let session = TelescopeSession(equipment: .simulated(telescope), settings: settings, clock: clock)
        await session.connect()
        try await wait { session.frame != nil }
        return session
    }

    /// Waits until something is true.
    /// - Parameter condition: What to wait for.
    /// - Throws: An error when it takes more than two minutes.
    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(120)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "Waited too long")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Saves the calibration that fits the usual telescope.
    private func saveCalibration() {
        var saved = SessionSettings()
        saved.calibration = MountCalibration(
            response: TestTelescope.response, backlash: PerAxis(azimuth: 50, altitude: 30))
        saved.save(to: settings)
    }

    /// Before calibrating, a click only chooses the star and says what to do first.
    @Test func asksForCalibrationFirst() async throws {
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place + Vector2(x: 8, y: -6))
        #expect(session.message.contains("Calibrate first") && session.activity == .idle)
        #expect(session.chosenStar != nil && !telescope.isMoving)
        #expect(await session.shutDown())
    }

    /// A click where there is no star does nothing but say so.
    @Test func reportsClickOnEmptySky() async throws {
        saveCalibration()
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: Vector2(x: 60, y: 300))
        #expect(session.message.contains("No star there") && session.activity == .idle)
        #expect(await session.shutDown())
    }

    /// Calibrating and then clicking on the star brings it to the center.
    @Test func calibratesAndCenters() async throws {
        let telescope = telescope()
        let session = try await session(telescope)
        session.calibrate()
        #expect(session.activity == .calibrating)
        try await wait { session.activity == .idle }
        #expect(session.calibration != nil, "\(session.message)")

        let star = try #require(session.stars.first)
        session.click(at: star.position)
        #expect(session.activity == .centering)
        try await wait { session.activity == .idle }
        #expect(session.message.contains("Centered"))
        let time = clock.now
        try await wait { (session.frame?.startTime ?? 0) > time }
        #expect((try #require(session.stars.first).position - TestTelescope.center).length < 6)
        #expect(await session.shutDown())
    }

    /// Stop ends centering at once, with the motors standing still.
    @Test func stops() async throws {
        saveCalibration()
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        try await wait { telescope.isMoving }
        session.stop()
        try await wait { session.activity == .idle }
        #expect(!telescope.isMoving && session.message == "Stopped.")
        #expect(await session.shutDown())
    }

    /// Centering that was stopped can go on with the same star.
    @Test func resumesCentering() async throws {
        saveCalibration()
        let telescope = telescope()
        let session = try await session(telescope)
        #expect(!session.canResumeCentering)
        session.click(at: place)
        try await wait { telescope.isMoving }
        #expect(!session.canResumeCentering)
        session.stop()
        try await wait { session.canResumeCentering }
        #expect(session.activity == .idle && !telescope.isMoving)
        session.resumeCentering()
        #expect(session.activity == .centering && !session.canResumeCentering)
        try await wait { session.activity == .idle }
        #expect(session.message.contains("Centered") && !session.canResumeCentering, "\(session.message)")
        #expect(await session.shutDown())
    }

    /// Pressing Stop several times in a row never meets the button that starts again.
    @Test func offersResumingOnlyAfterPause() async throws {
        saveCalibration()
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        try await wait { telescope.isMoving }
        for _ in 0..<5 {
            session.stop()
            let time = clock.now
            while clock.now < time + 0.7 {
                #expect(!session.canResumeCentering)
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        try await wait { session.canResumeCentering }
        #expect(await session.shutDown())
        #expect(!session.canResumeCentering)
    }

    /// Only centering can go on, not something else that was stopped.
    @Test func doesNotResumeCalibrating() async throws {
        let telescope = telescope()
        let session = try await session(telescope)
        session.calibrate()
        try await wait { telescope.isMoving }
        session.stop()
        try await wait { session.activity == .idle }
        let time = clock.now
        try await wait { clock.now > time + 3 }
        #expect(!session.canResumeCentering)
        #expect(await session.shutDown())
    }

    /// While it isn't certain that the motors stand still, Stop stays.
    @Test func doesNotResumeWithoutConfirmedStop() async throws {
        saveCalibration()
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        try await wait { telescope.isMoving }
        telescope.unplug()
        session.stop()
        try await wait { session.activity == .idle }
        let time = clock.now
        try await wait { clock.now > time + 3 }
        #expect(!session.canResumeCentering && session.message.contains("may still be moving"))
        #expect(await session.shutDown() == false)
    }

    /// Shutting down in the middle of a move stops the motors and turns the camera off.
    @Test func shutsDown() async throws {
        saveCalibration()
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        try await wait { telescope.isMoving }
        #expect(await session.shutDown())
        #expect(!telescope.isMoving && session.camera == .disconnected && session.mount == .disconnected)
        #expect(session.message.contains("Press Connect"))
        await #expect(throws: CameraError.disconnected) { try await telescope.camera.nextFrame() }
    }

    /// When the hand control's cable is pulled during a move, the warning stays on screen.
    @Test func warnsWhenUnpluggedDuringMove() async throws {
        saveCalibration()
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        try await wait { telescope.isMoving }
        telescope.unplug()
        try await wait { session.activity == .idle }
        #expect(session.message.contains("may still be moving") && session.mount == .disconnected)
        #expect(await session.shutDown() == false)
    }

    /// A failed calibration leaves the earlier one in place.
    @Test func keepsCalibrationAfterFailure() async throws {
        saveCalibration()
        let session = try await session(telescope { $0.stars = [] })
        let before = session.calibration
        session.calibrate()
        try await wait { session.activity == .idle }
        #expect(session.calibration == before && before != nil && session.message.contains("No star"))
        #expect(await session.shutDown())
    }

    /// Settings are the same in the next session.
    @Test func remembersSettings() throws {
        let session = TelescopeSession(equipment: .simulated(telescope()), settings: settings, clock: clock)
        #expect(session.settings.finish == PerAxis(azimuth: .positive, altitude: .positive))
        session.settings.finish.altitude = .negative
        session.settings.flipsHorizontally = true
        session.settings.exposure = 0.5
        let next = TelescopeSession(equipment: .simulated(telescope()), settings: settings, clock: clock)
        #expect(next.settings == session.settings && next.settings.finish.altitude == .negative)
    }

    /// Settings saved before the app could set the exposure are kept, the calibration above all.
    @Test func readsOlderSettings() throws {
        saveCalibration()
        let data = try #require(settings.data(forKey: "session"))
        var saved = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        saved["setsExposure"] = nil
        settings.set(try JSONSerialization.data(withJSONObject: saved), forKey: "session")
        let read = SessionSettings(from: settings)
        #expect(read.calibration != nil && read.setsExposure)
    }

    /// The exposure adapts to a star that is far too bright or too dim.
    @Test(arguments: [200_000.0, 100_000_000]) func setsExposure(brightness: Double) async throws {
        let telescope = telescope { $0.stars = [.init(position: place, brightness: brightness)] }
        let session = try await session(telescope)
        try await wait { session.stars.first.map { (0.3...0.75).contains($0.peak) } ?? false }
        #expect(session.settings.exposure != SessionSettings().exposure && session.exposureLimit == nil)
        #expect(await session.shutDown())
    }

    /// The exposure is the user's own when they want to set it themselves.
    @Test func leavesExposureToUser() async throws {
        let session = try await session(telescope { $0.stars = [.init(position: place, brightness: 100_000_000)] })
        session.settings.setsExposure = false
        session.settings.exposure = 0.3
        let time = clock.now
        try await wait { (session.frame?.startTime ?? 0) > time + 4 }
        #expect(session.settings.exposure == 0.3 && session.stars.first?.isSaturated == true)
        #expect(await session.shutDown())
    }

    /// While the mount moves, the exposure stays as it is, however bright the star.
    @Test func holdsExposureWhileMoving() async throws {
        saveCalibration()
        let session = try await session(telescope { $0.stars = [.init(position: place, brightness: 100_000_000)] })
        session.settings.exposure = 0.2
        session.click(at: place)
        #expect(session.activity == .centering)
        var exposures: Set<Double> = []
        try await wait {
            if session.activity == .centering { exposures.insert(session.settings.exposure) }
            return session.activity == .idle
        }
        #expect(exposures == [0.2] && session.message.contains("Centered"), "\(session.message)")
        try await wait { session.settings.exposure < 0.1 }
        #expect(await session.shutDown())
    }

    /// While focusing, the star's light gathers in ever fewer pixels; the exposure follows and the focus is found.
    @Test func setsExposureWhileFocusing() async throws {
        let telescope = telescope {
            $0.stars = [.init(position: place, brightness: 20_000_000)]
            $0.focus = .init(position: 19800, best: 20000, limits: 2000...40000)
        }
        let session = try await session(telescope)
        try await wait { session.stars.first.map { (0.3...0.75).contains($0.peak) } ?? false }
        let before = session.settings.exposure
        session.focus()
        try await wait { session.activity == .idle }
        #expect(session.message.contains("In focus") && abs(telescope.defocus) < 8, "\(session.message)")
        #expect(session.settings.exposure < before / 2 && session.stars.first?.isSaturated == false)
        #expect(await session.shutDown())
    }

    /// The motor focuses when there is one.
    @Test func focusesWithMotor() async throws {
        let telescope = telescope {
            $0.focus = .init(position: 19800, best: 20000, limits: 2000...40000)
        }
        let session = try await session(telescope)
        session.focus()
        #expect(session.activity == .focusing)
        try await wait { session.activity == .idle }
        #expect(session.message.contains("In focus") && abs(telescope.defocus) < 8, "\(session.message)")
        #expect(await session.shutDown())
    }

    /// Without a motor, following the advice leads to the best focus.
    @Test func guidesHand() async throws {
        let telescope = telescope { $0.focus = .init(position: 20200, best: 20000, hasMotor: false) }
        let session = try await session(telescope)
        session.focus()
        try await wait { session.activity == .guiding && session.advice != nil }
        guard case .trialTurn(let turns, let way) = session.advice else {
            Issue.record("Expected a trial turn")
            return
        }
        /// Turns the knob and waits for pictures of the result.
        /// - Parameters:
        ///   - turns: How far.
        ///   - way: Which way.
        /// - Throws: An error when no picture comes.
        func turn(_ turns: Double, _ way: KnobGuide.Turn) async throws {
            telescope.turnKnob(way == .clockwise ? turns : -turns)
            let time = clock.now
            try await wait { (session.frame?.startTime ?? 0) > time + 2.5 }
        }
        try await turn(turns, way)
        session.trialDone()
        try await wait { if case .turn = session.advice { true } else { false } }
        for _ in 0..<40 {
            guard case .turn(let turns, let way) = session.advice else { break }
            try await turn(max(turns * 0.8, 0.01), way)
        }
        #expect(session.advice == .inFocus && abs(telescope.defocus) < 15, "\(session.message)")
        #expect(session.settings.sizePerTurn != nil)
        session.stop()
        try await wait { session.activity == .idle }
        #expect(await session.shutDown())
    }

    /// With only a camera the app is still useful, and says what is missing.
    @Test func worksWithCameraOnly() async throws {
        let telescope = telescope()
        let equipment = Equipment(
            makeCamera: { telescope.camera }, openHandControl: { _ in throw HandControlError.notFound })
        let session = TelescopeSession(equipment: equipment, settings: settings, clock: clock)
        await session.connect()
        try await wait { session.frame != nil }
        #expect(session.message.contains("No hand control found") && session.mount == .disconnected)
        session.click(at: place)
        #expect(session.message.contains("Connect the hand control") && session.chosenStar != nil)
        #expect(await session.shutDown())
    }
}

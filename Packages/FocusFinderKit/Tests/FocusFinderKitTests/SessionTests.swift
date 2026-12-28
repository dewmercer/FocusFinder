// Packages/FocusFinderKit/Tests/FocusFinderKitTests/SessionTests.swift
//
// Purpose:
//   Tests of the session that ties camera, hand control and focus together, in accelerated real time.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import HandControl
import Simulation
import Telescope
import Testing

/// Real time that runs faster, since camera and motor work at the same time here.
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
@MainActor @Suite(.serialized) final class SessionTests {
    /// The simulated telescope's time.
    private let clock = FastClock()
    /// Settings that nothing else uses.
    private let settings: UserDefaults
    /// The settings' name.
    private let name = "FocusFinderTests-\(UUID().uuidString)"
    /// Where the star is at the start.
    private let place = Vector2(x: 310, y: 130)

    /// Prepares empty settings.
    /// - Throws: An error when the system refuses them.
    init() throws { settings = try #require(UserDefaults(suiteName: name)) }

    /// Leaves no settings behind on the Mac.
    deinit { UserDefaults.standard.removePersistentDomain(forName: name) }

    /// A telescope with one star away from the center.
    /// - Parameter change: Changes the setup.
    /// - Returns: The telescope.
    private func telescope(_ change: (inout SimulatedTelescope.Setup) -> Void = { _ in }) -> SimulatedTelescope {
        var setup = SimulatedTelescope.Setup(
            width: 480, height: 360, stars: [.init(position: place, brightness: 1_000_000)], noise: 30)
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

    /// A telescope with a focus motor and one star, well out of focus.
    /// - Returns: The telescope.
    private func blurredTelescope() -> SimulatedTelescope {
        telescope { $0.focus = .init(position: 19800, best: 20000, limits: 2000...40000) }
    }

    /// A click on or near a star chooses it and shows its width, and moves nothing.
    @Test func choosesStar() async throws {
        let telescope = telescope {
            $0.stars.append(.init(position: Vector2(x: 120, y: 280), brightness: 3_000_000))
        }
        let session = try await session(telescope)
        #expect(session.starWidth == nil)
        session.click(at: place + Vector2(x: 8, y: -6))
        #expect((try #require(session.chosenStar).position - place).length < 2)
        #expect(session.activity == .idle && !telescope.isMoving)
        let width = try #require(session.starWidth)
        // The simulated star's blur has a standard deviation of 2.5 pixels, so half its light is within 2.94.
        #expect(abs(width - 5.9) < 0.6)
        #expect(await session.shutDown())
    }

    /// A click where there is no star does nothing but say so.
    @Test func reportsClickOnEmptySky() async throws {
        let session = try await session(telescope())
        session.click(at: Vector2(x: 60, y: 300))
        #expect(session.message.contains("No star there") && session.chosenStar == nil)
        #expect(await session.shutDown())
    }

    /// Without a chosen star nothing is focused.
    @Test func needsChosenStar() async throws {
        let telescope = blurredTelescope()
        let session = try await session(telescope)
        session.focus()
        #expect(session.message.contains("Click a star first") && session.activity == .idle && !telescope.isMoving)
        #expect(await session.shutDown())
    }

    /// The width follows the focus also while nothing else is going on.
    @Test func updatesWidth() async throws {
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        let before = try #require(session.starWidth)
        telescope.turnKnob(0.1)
        try await wait { (session.starWidth ?? 0) > 2 * before }
        #expect(await session.shutDown())
    }

    /// Stop ends focusing with the motor standing still, and the star stays chosen for another try.
    @Test func stops() async throws {
        let telescope = blurredTelescope()
        let session = try await session(telescope)
        session.click(at: place)
        session.focus()
        try await wait { telescope.isMoving }
        session.stop()
        try await wait { session.activity == .idle }
        #expect(!telescope.isMoving && session.message == "Stopped." && session.chosenStar != nil)
        #expect(await session.shutDown())
    }

    /// Shutting down while focusing stops the motor and turns the camera off.
    @Test func shutsDown() async throws {
        let telescope = blurredTelescope()
        let session = try await session(telescope)
        session.click(at: place)
        session.focus()
        try await wait { telescope.isMoving }
        #expect(await session.shutDown())
        #expect(!telescope.isMoving && session.camera == .disconnected && session.hand == .disconnected)
        #expect(session.message.contains("Press Connect"))
        await #expect(throws: CameraError.disconnected) { try await telescope.camera.nextFrame() }
    }

    /// When the hand control's cable is pulled while focusing, the warning stays on screen.
    @Test func warnsWhenUnpluggedWhileFocusing() async throws {
        let telescope = blurredTelescope()
        let session = try await session(telescope)
        session.click(at: place)
        session.focus()
        try await wait { telescope.isMoving }
        telescope.unplug()
        try await wait { session.activity == .idle }
        #expect(session.message.contains("may still be moving") && session.hand == .disconnected)
        #expect(await session.shutDown() == false)
    }

    /// Settings are the same in the next session.
    @Test func remembersSettings() throws {
        let session = TelescopeSession(equipment: .simulated(telescope()), settings: settings, clock: clock)
        session.settings.flipsHorizontally = true
        session.settings.exposure = 0.5
        let next = TelescopeSession(equipment: .simulated(telescope()), settings: settings, clock: clock)
        #expect(next.settings == session.settings && next.settings.flipsHorizontally)
    }

    /// Settings of earlier versions are read: what they don't have keeps its first value, and what the app no longer
    /// knows, such as the mount's calibration, is left out.
    @Test func readsOlderSettings() throws {
        var saved: [String: Any] = ["exposure": 0.5, "gain": 120, "showsReticle": false]
        saved["calibration"] = ["backlash": ["azimuth": 50, "altitude": 30]]
        settings.set(try JSONSerialization.data(withJSONObject: saved), forKey: "session")
        let read = SessionSettings(from: settings)
        #expect(read.exposure == 0.5 && read.gain == 120 && !read.showsReticle && read.setsExposure)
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

    /// While focusing, the star's light gathers in ever fewer pixels; the exposure follows and the focus is found.
    @Test func setsExposureWhileFocusing() async throws {
        let telescope = telescope {
            $0.stars = [.init(position: place, brightness: 20_000_000)]
            $0.focus = .init(position: 19800, best: 20000, limits: 2000...40000)
        }
        let session = try await session(telescope)
        try await wait { session.stars.first.map { (0.3...0.75).contains($0.peak) } ?? false }
        let before = session.settings.exposure
        session.click(at: place)
        session.focus()
        try await wait { session.activity == .idle }
        #expect(session.message.contains("In focus") && abs(telescope.defocus) < 8, "\(session.message)")
        #expect(session.settings.exposure < before / 2 && session.stars.first?.isSaturated == false)
        #expect(await session.shutDown())
    }

    /// The motor focuses on the star that was clicked, and its width is kept up to date.
    @Test func focusesWithMotor() async throws {
        let telescope = blurredTelescope()
        let session = try await session(telescope)
        session.click(at: place)
        let before = try #require(session.starWidth)
        session.focus()
        #expect(session.activity == .focusing)
        var widths: Set<Double> = []
        try await wait {
            if session.activity == .focusing, let width = session.starWidth { widths.insert(width) }
            return session.activity == .idle
        }
        // The width shown changes with the pictures all the time, and ends small.
        let smallest = try #require(widths.min())
        #expect(widths.count > 10 && smallest < before / 4, "\(widths.count) widths, from \(before) to \(smallest)")
        try await wait { (session.starWidth ?? .infinity) < 8 }
        #expect(session.message.contains("In focus") && abs(telescope.defocus) < 8, "\(session.message)")
        #expect(await session.shutDown())
    }

    /// Without a motor, following the advice leads to the best focus.
    @Test func guidesHand() async throws {
        let telescope = telescope { $0.focus = .init(position: 20200, best: 20000, hasMotor: false) }
        let session = try await session(telescope)
        session.click(at: place)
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
        #expect(session.message.contains("No hand control found") && session.hand == .disconnected)
        session.click(at: place)
        #expect(session.starWidth != nil && !session.usesMotor)
        #expect(await session.shutDown())
    }
}

// Packages/FocusFinderKit/Tests/FocusFinderKitTests/DiscSessionTests.swift
//
// Purpose:
//   Tests of the session when the Moon, the Sun or a planet is focused on, in accelerated real time.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import Simulation
import Telescope
import Testing

/// The session with a disc.
@MainActor @Suite(.serialized) final class DiscSessionTests {
    /// The simulated telescope's time.
    private let clock = FastClock()
    /// Settings that nothing else uses.
    private let settings: UserDefaults
    /// The settings' name.
    private let name = "FocusFinderTests-\(UUID().uuidString)"
    /// A place on the disc.
    private let place = Vector2(x: 200, y: 180)

    /// Prepares empty settings.
    /// - Throws: An error when the system refuses them.
    init() throws { settings = try #require(UserDefaults(suiteName: name)) }

    /// Leaves no settings behind on the Mac.
    deinit { UserDefaults.standard.removePersistentDomain(forName: name) }

    /// A telescope with the half Moon, its bright rim in the picture, out of focus.
    /// - Parameter change: Changes the setup.
    /// - Returns: The telescope.
    private func telescope(_ change: (inout SimulatedTelescope.Setup) -> Void = { _ in }) -> SimulatedTelescope {
        var setup = SimulatedTelescope.Setup(
            width: 480, height: 360, stars: [],
            disc: SkyDisc(center: Vector2(x: -130, y: 200), radius: 400, brightness: 30000, surface: .halfMoon),
            focus: .init(position: 19800, best: 20000, limits: 2000...40000, blurPerStep: 0.15), noise: 100)
        change(&setup)
        return SimulatedTelescope(setup, clock: clock)
    }

    /// A session with a telescope, connected and showing pictures, set to discs.
    /// - Parameter telescope: The telescope.
    /// - Returns: The session.
    /// - Throws: An error when no picture comes.
    private func session(_ telescope: SimulatedTelescope) async throws -> TelescopeSession {
        let session = TelescopeSession(equipment: .simulated(telescope), settings: settings, clock: clock)
        session.use(.disc)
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

    /// A click on the disc chooses it and shows its edge's width; a click beside it doesn't.
    @Test func choosesDisc() async throws {
        let session = try await session(telescope())
        #expect(session.message.contains("Click the Moon"))
        session.focus()
        #expect(session.message.contains("first") && session.activity == .idle)
        session.click(at: Vector2(x: 440, y: 60))
        #expect(!session.hasTarget && session.message.contains("Click on the Moon"))
        session.click(at: place)
        #expect(session.hasTarget && session.chosenStar == nil && session.message.contains("Press Focus with Motor"))
        #expect(try #require(session.width) > 15)
        #expect(await session.shutDown())
    }

    /// With only stars in the picture, a click says that there is no edge.
    @Test func reportsMissingEdge() async throws {
        let session = try await session(
            telescope {
                $0.disc = nil
                $0.stars = [.init(position: place, brightness: 1_000_000)]
                $0.focus.position = 20000
            })
        session.click(at: place)
        #expect(!session.hasTarget && session.message.contains("No bright edge"))
        #expect(await session.shutDown())
    }

    /// The motor focuses on the disc that was clicked, and the width is kept up to date.
    @Test func focusesOnDisc() async throws {
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        let before = try #require(session.width)
        session.focus()
        #expect(session.activity == .focusing)
        try await wait { session.activity == .idle }
        #expect(session.message.contains("In focus. The edge is"), "\(session.message)")
        #expect(abs(telescope.defocus) < 10 && !telescope.isMoving, "\(telescope.defocus)")
        try await wait { (session.width ?? .infinity) < before / 3 }
        #expect(await session.shutDown())
    }

    /// Stop ends focusing with the motor standing still, and the disc stays chosen.
    @Test func stops() async throws {
        let telescope = telescope()
        let session = try await session(telescope)
        session.click(at: place)
        session.focus()
        try await wait { telescope.isMoving }
        session.use(.star)
        #expect(session.settings.target == .disc && session.activity == .focusing)
        session.stop()
        try await wait { session.activity == .idle }
        #expect(!telescope.isMoving && session.message == "Stopped." && session.hasTarget)
        #expect(await session.shutDown())
    }

    /// Without a motor, following the advice leads to the best focus. The picture is a third as high as a real camera's, and
    /// so is the blur.
    @Test(arguments: [-600.0, -250, 60, 250, 600]) func guidesHand(offset: Double) async throws {
        let telescope = telescope {
            $0.focus = .init(position: 20000 + offset, best: 20000, hasMotor: false, blurPerStep: 0.05)
        }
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
        #expect(session.advice == .inFocus && abs(telescope.defocus) < 60, "\(session.message) \(telescope.defocus)")
        #expect(session.settings.edgePerTurn != nil && session.settings.sizePerTurn == nil)
        session.stop()
        try await wait { session.activity == .idle }
        #expect(await session.shutDown())
    }

    /// The exposure adapts to a disc that is far too bright or too dim, also to a planet in a dark picture.
    @Test(arguments: [SkyDisc.Surface.halfMoon, .planet], [8000.0, 1_000_000])
    func setsExposure(surface: SkyDisc.Surface, brightness: Double) async throws {
        let telescope = telescope {
            $0.disc = SkyDisc(
                center: surface == .planet ? Vector2(x: 240, y: 180) : Vector2(x: -130, y: 200),
                radius: surface == .planet ? 35 : 400, brightness: brightness, surface: surface)
            $0.focus.position = 20000
        }
        let session = try await session(telescope)
        try await wait {
            guard let frame = session.frame else { return false }
            return (0.3...0.75).contains(DiscDetector.look(at: frame.image).brightest) && session.disc != nil
        }
        #expect(session.disc?.isSaturated == false && session.exposureLimit == nil)
        #expect(await session.shutDown())
    }

    /// Changing between stars and discs forgets what was chosen, and the choice is there in the next session.
    @Test func switchesTarget() async throws {
        let session = try await session(telescope())
        session.click(at: place)
        #expect(session.hasTarget)
        session.use(.star)
        #expect(!session.hasTarget && session.width == nil && session.message.contains("Click a star"))
        let time = clock.now
        try await wait { (session.frame?.startTime ?? 0) > time }
        #expect(session.disc == nil)
        session.use(.disc)
        #expect(session.stars.isEmpty)
        #expect(await session.shutDown())
        #expect(SessionSettings(from: settings).target == .disc)
    }

    /// Settings of earlier versions, which know no discs, mean stars.
    @Test func readsSettingsWithoutTarget() throws {
        settings.set(try JSONSerialization.data(withJSONObject: ["gain": 120, "sizePerTurn": 90.0]), forKey: "session")
        let read = SessionSettings(from: settings)
        #expect(read.target == .star && read.gain == 120 && read.sizePerTurn == 90 && read.edgePerTurn == nil)
    }
}

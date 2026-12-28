// Packages/FocusFinderKit/Tests/FocusFinderKitTests/SimulationTests.swift
//
// Purpose:
//   Tests of the simulated telescope, which the tests of focusing rely on.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import HandControl
import Simulation
import Testing

/// The simulated telescope.
@Suite struct SimulationTests {
    /// A telescope with one star in the middle and nothing that disturbs.
    private let quiet = SimulatedTelescope.Setup(
        width: 320, height: 240, stars: [.init(position: Vector2(x: 160, y: 120), brightness: 200_000)],
        noise: 30)

    /// Where the star is in the next picture.
    /// - Parameter telescope: The telescope.
    /// - Returns: The position of the brightest star.
    /// - Throws: An error when there is no star or no camera.
    private func star(_ telescope: SimulatedTelescope) async throws -> Star {
        try #require(StarDetector.stars(in: try await telescope.camera.nextFrame().image).first)
    }

    /// A star drifts when the mount isn't tracking.
    @Test func drifts() async throws {
        var setup = quiet
        setup.drift = Vector2(x: 10, y: -5)
        let clock = VirtualClock()
        let telescope = SimulatedTelescope(setup, clock: clock)
        _ = try await telescope.camera.open()
        let before = try await star(telescope).position
        try await clock.sleep(4)
        let moved = try await star(telescope).position - before
        // From the middle of one exposure to the middle of the next: 4.2 seconds.
        #expect((moved - Vector2(x: 42, y: -21)).length < 0.5)
    }

    /// Stars outside the picture, on any side, are simply not in it.
    @Test func leavesOutStarsOutsidePicture() async throws {
        var setup = quiet
        setup.stars = [(-500, 100), (900, 100), (100, -500), (100, 900)].map {
            .init(position: Vector2(x: $0.0, y: $0.1), brightness: 200_000)
        }
        let telescope = SimulatedTelescope(setup, clock: VirtualClock())
        _ = try await telescope.camera.open()
        #expect(StarDetector.stars(in: try await telescope.camera.nextFrame().image).isEmpty)
    }

    /// The star is smallest in focus and grows evenly away from it, whether by motor or by hand.
    @Test func blursOutOfFocus() async throws {
        var setup = quiet
        setup.focus = .init(position: 20000, best: 20000, limits: 2000...40000, blurPerStep: 0.025)
        let clock = VirtualClock()
        let telescope = SimulatedTelescope(setup, clock: clock)
        _ = try await telescope.camera.open()
        let sharp = try await star(telescope).halfFluxRadius
        let control = HandControl(transport: telescope.transport)
        var sizes: [Double] = []
        for position in [20600, 21200] {
            try await control.moveFocuser(to: position)
            while try await control.isFocuserMoving() { try await clock.sleep(0.2) }
            sizes.append(try await star(telescope).halfFluxRadius)
        }
        #expect(sharp < 4 && sizes[0] > 3 * sharp)
        #expect(abs(sizes[1] / sizes[0] - 2) < 0.2)
        telescope.turnKnob(-1.2)
        #expect(abs(try await star(telescope).halfFluxRadius - sharp) < 0.3)
    }

    /// The hand control side answers as a real one does, with and without a focus motor.
    @Test func answersHandControl() async throws {
        let telescope = SimulatedTelescope(quiet, clock: VirtualClock())
        let control = HandControl(transport: telescope.transport)
        #expect(try await control.connect() == "5.31")
        #expect(try await control.focuser() == nil)
        telescope.unplug()
        await #expect(throws: HandControlError.disconnected) { try await control.stopFocuser() }
    }
}

// Packages/FocusFinderKit/Tests/FocusFinderKitTests/DiscFocusTests.swift
//
// Purpose:
//   Tests of focusing on the Moon, the Sun and planets with the motor, on the simulated telescope.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Simulation
import Telescope
import Testing

/// Focusing on discs with the motor.
@Suite struct DiscFocusTests {
    /// Focuses.
    /// - Parameter test: The telescope.
    /// - Returns: Half the edge's width at the end.
    /// - Throws: What the focuser throws.
    private func focus(_ test: TestTelescope) async throws -> Double {
        let watcher = DiscWatcher(frames: DirectFrames(camera: test.telescope.camera), clock: test.clock)
        return try await AutoFocuser(handControl: test.control, watcher: watcher, clock: test.clock).run { _ in }
    }

    /// A telescope with a disc of which only the right part is in the picture.
    /// - Parameters:
    ///   - surface: What it looks like.
    ///   - offset: How far the focus is off at the start, in steps.
    ///   - brightness: Its brightest pixels.
    ///   - drift: How fast it drifts, in pixels per second.
    ///   - limits: How far the motor may go, or nil when it isn't calibrated.
    /// - Returns: The telescope.
    /// - Throws: `CameraError`, which the simulation doesn't.
    private func telescope(
        _ surface: SkyDisc.Surface, offset: Double, brightness: Double = 30000, drift: Vector2 = .zero,
        limits: ClosedRange<Int>? = 2000...40000
    ) async throws -> TestTelescope {
        try await TestTelescope { setup in
            setup.stars = []
            setup.disc = SkyDisc(
                center: Vector2(x: -130, y: 200), radius: 400, brightness: brightness, surface: surface)
            setup.drift = drift
            setup.focus = .init(position: 20000 + offset, best: 20000, limits: limits, backlash: 80, blurPerStep: 0.15)
            setup.noise = 300
        }
    }

    /// The sharpest position is found from either side, from close by and from far away.
    @Test(arguments: SkyDisc.Surface.allCases, [-600.0, -150, 0, 40, 400])
    func findsBestFocus(surface: SkyDisc.Surface, offset: Double) async throws {
        let test = try await telescope(surface, offset: offset)
        let size = try await focus(test)
        #expect(abs(test.telescope.defocus) < 10 && !test.telescope.isMoving, "\(test.telescope.defocus)")
        #expect(size < 10)
    }

    /// The disc may drift, because the mount isn't tracking.
    @Test func followsDriftingDisc() async throws {
        let test = try await telescope(.halfMoon, offset: -150, drift: Vector2(x: -0.8, y: 0.8))
        _ = try await focus(test)
        #expect(abs(test.telescope.defocus) < 10, "\(test.telescope.defocus)")
    }

    /// The focus is found also with a motor that isn't calibrated.
    @Test func focusesWithoutCalibration() async throws {
        let test = try await telescope(.sun, offset: 200, limits: nil)
        _ = try await focus(test)
        #expect(abs(test.telescope.defocus) < 10, "\(test.telescope.defocus)")
    }

    /// A planet that is entirely in the picture works as well.
    @Test(arguments: [-100.0, 100]) func focusesOnPlanet(offset: Double) async throws {
        let test = try await TestTelescope { setup in
            setup.stars = []
            setup.disc = SkyDisc(center: TestTelescope.center, radius: 35, brightness: 30000, surface: .planet)
            setup.focus = .init(position: 20000 + offset, best: 20000, limits: 2000...40000, blurPerStep: 0.15)
        }
        _ = try await focus(test)
        #expect(abs(test.telescope.defocus) < 10, "\(test.telescope.defocus)")
    }

    /// When the edge drifts out of the picture, focusing ends and the motor stands still.
    @Test func reportsLostDisc() async throws {
        let test = try await telescope(.sun, offset: 200, drift: Vector2(x: 25, y: 0))
        await #expect(throws: TelescopeError.discLost) { _ = try await focus(test) }
        #expect(!test.telescope.isMoving)
    }

    /// An overexposed disc isn't focused on, since its width would be wrong.
    @Test func reportsOverexposedDisc() async throws {
        let test = try await telescope(.fullMoon, offset: 200, brightness: 300_000)
        await #expect(throws: TelescopeError.discOverexposed) { _ = try await focus(test) }
        #expect(!test.telescope.isMoving)
    }
}

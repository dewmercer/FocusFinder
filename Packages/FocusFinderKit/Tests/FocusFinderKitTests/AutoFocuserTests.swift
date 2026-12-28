// Packages/FocusFinderKit/Tests/FocusFinderKitTests/AutoFocuserTests.swift
//
// Purpose:
//   Tests of focusing with the motor, on the simulated telescope.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import HandControl
import Simulation
import Telescope
import Testing

/// Focusing with the motor.
@Suite struct AutoFocuserTests {
    /// A telescope with a bright star and a focus motor.
    /// - Parameter focus: The focuser.
    /// - Returns: The telescope.
    /// - Throws: `CameraError`, which the simulation doesn't.
    private func telescope(_ focus: SimulatedTelescope.Focus) async throws -> TestTelescope {
        try await TestTelescope { setup in
            setup.stars = [.init(position: TestTelescope.center, brightness: 1_500_000)]
            setup.focus = focus
        }
    }

    /// Focuses.
    /// - Parameters:
    ///   - test: The telescope.
    ///   - clock: The clock to use, or nil for the telescope's own.
    /// - Returns: The star's size at the end.
    /// - Throws: What the focuser throws.
    private func focus(_ test: TestTelescope, clock: (any TelescopeClock)? = nil) async throws -> Double {
        try await test.watcher.followStarNearestCenter()
        return try await AutoFocuser(handControl: test.control, watcher: test.watcher, clock: clock ?? test.clock)
            .run { _ in }
    }

    /// The sharpest position is found from either side, from close by, and in spite of backlash. The star's blur grows ten times faster with some telescopes than with others.
    @Test(
        arguments: [(-60.0, 0.25), (-6, 0.25), (0, 0.25), (3, 0.25), (60, 0.25), (-40, 0.025), (30, 0.025)], [0.0, 150])
    func findsBestFocus(star: (radius: Double, blurPerStep: Double), backlash: Double) async throws {
        let best = 20000.0
        let test = try await telescope(
            .init(
                position: best + star.radius / star.blurPerStep, best: best, limits: 2000...40000, backlash: backlash,
                blurPerStep: star.blurPerStep))
        let size = try await focus(test)
        // The focus itself, behind the backlash, has to be right; the motor's position may differ.
        #expect(abs(test.telescope.defocus) * star.blurPerStep < 1)
        #expect(size < 4 && !test.telescope.isMoving)
    }

    /// Alignment stars are so bright that they overexpose the camera; their light seems to change a lot with focus.
    @Test(arguments: [1e7, 1e8], [-200.0, 200])
    func focusesOnOverexposedStar(brightness: Double, offset: Double) async throws {
        let test = try await TestTelescope { setup in
            setup.stars = [.init(position: TestTelescope.center, brightness: brightness)]
            setup.focus = .init(position: 20000 + offset, best: 20000, limits: 2000...40000)
        }
        _ = try await focus(test)
        #expect(abs(test.telescope.defocus) < 10)
    }

    /// When the best focus is out of reach, the user is told and the motor stays within its limits.
    @Test(arguments: [19000...20500, 21100...24000])
    func reportsFocusBeyondLimits(limits: ClosedRange<Int>) async throws {
        let isBelow = limits.upperBound < 21000
        let test = try await telescope(
            .init(position: isBelow ? 20400 : 21200, best: isBelow ? 20600 : 21000, limits: limits))
        await #expect(throws: TelescopeError.focusBeyondLimits) { _ = try await focus(test) }
        let position = try await test.control.focuserPosition()
        #expect(limits.contains(position) && !test.telescope.isMoving)
    }

    /// A best focus close to a limit is still found.
    @Test func findsFocusNearLimit() async throws {
        let test = try await telescope(.init(position: 19800, best: 20000, limits: 2000...20015))
        _ = try await focus(test)
        #expect(abs(test.telescope.defocus) < 8)
    }

    /// Cancelling stops the motor on its way.
    @Test func stopsWhenCancelled() async throws {
        let test = try await telescope(.init(position: 19800, best: 20000, limits: 2000...40000))
        try await test.watcher.followStarNearestCenter()
        let focuser = AutoFocuser(
            handControl: test.control, watcher: test.watcher, clock: CancellingClock(clock: test.clock))
        let task = Task { try await focuser.run { _ in } }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(!test.telescope.isMoving)
    }

    /// The focus is found also when the motor hasn't been calibrated, even close to its lowest position.
    @Test(arguments: [(19800.0, 20000.0), (20200, 20000), (150, 500)])
    func focusesWithoutCalibration(position: Double, best: Double) async throws {
        let test = try await telescope(.init(position: position, best: best, limits: nil))
        _ = try await focus(test)
        #expect(abs(test.telescope.defocus) < 8 && !test.telescope.isMoving)
    }

    /// Without calibration nobody knows where the motor's way ends, so it doesn't go far from where it was.
    @Test func staysNearbyWithoutCalibration() async throws {
        let test = try await telescope(.init(position: 20000, best: 12500, limits: nil, blurPerStep: 0.004))
        await #expect(throws: TelescopeError.focusTooFar) { _ = try await focus(test) }
        let position = try await test.control.focuserPosition()
        #expect((14000...26000).contains(position) && !test.telescope.isMoving)
    }

    /// Should the motor refuse to move without calibration, the user is told so.
    @Test func reportsRefusalWithoutCalibration() async throws {
        var refusing = SimulatedTelescope.Focus(limits: nil)
        refusing.refusesUncalibrated = true
        let test = try await telescope(refusing)
        await #expect(throws: HandControlError.focuserNotCalibrated) { _ = try await focus(test) }
    }

    /// A focuser that changes nothing doesn't keep the app busy for ever.
    @Test func givesUpWithoutEffect() async throws {
        let test = try await telescope(
            .init(position: 20000, best: 20000, limits: 2000...40000, backlash: 1_000_000))
        await #expect(throws: TelescopeError.focusNotFound) { _ = try await focus(test) }
    }
}

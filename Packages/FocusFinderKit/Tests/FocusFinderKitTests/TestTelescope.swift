// Packages/FocusFinderKit/Tests/FocusFinderKitTests/TestTelescope.swift
//
// Purpose:
//   A simulated telescope with everything around it, for the tests of calibrating, centering and focusing.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import HandControl
import Simulation
import Telescope
import Testing

/// Hands over the camera's pictures one after the other.
struct DirectFrames: FrameSource {
    /// The camera.
    let camera: any Camera

    /// Takes pictures until one was begun late enough.
    /// - Parameter time: When the exposure may begin at the earliest.
    /// - Returns: The picture.
    /// - Throws: `CameraError` when the camera is gone, or `CancellationError`.
    func frame(startingAfter time: Double) async throws -> Frame {
        while true {
            let frame = try await camera.nextFrame()
            if frame.startTime >= time { return frame }
        }
    }
}

/// A simulated telescope in virtual time, and the parts of the app that work with it.
struct TestTelescope {
    /// The clock.
    let clock = VirtualClock()
    /// The telescope.
    let telescope: SimulatedTelescope
    /// The hand control.
    let control: HandControl
    /// Moves the mount.
    let mover: MountMover
    /// Watches the star.
    let watcher: StarWatcher

    /// The picture's middle, which is also where the star is at the start unless a test says otherwise.
    static let center = Vector2(x: 240, y: 180)
    /// A picture that is turned by 30° and mirrored, at 0.4 pixels for each arcsecond.
    static let response = PerAxis(azimuth: Vector2(x: -0.346, y: 0.2), altitude: Vector2(x: 0.2, y: 0.346))

    /// Starts a telescope and its camera.
    /// - Parameter change: Changes the usual setup: one star in the middle, motors that are not quite as fast as
    ///   they should be, 50 and 30 arcseconds of backlash.
    /// - Throws: `CameraError`, which the simulation doesn't.
    init(_ change: (inout SimulatedTelescope.Setup) -> Void = { _ in }) async throws {
        var setup = SimulatedTelescope.Setup(
            width: 480, height: 360, stars: [.init(position: Self.center, brightness: 300_000)],
            response: Self.response, backlash: PerAxis(azimuth: 50, altitude: 30), noise: 30)
        change(&setup)
        telescope = SimulatedTelescope(setup, clock: clock)
        control = HandControl(transport: telescope.transport)
        mover = MountMover(handControl: control, clock: clock)
        watcher = StarWatcher(frames: DirectFrames(camera: telescope.camera), clock: clock)
        _ = try await telescope.camera.open()
    }

    /// Calibrates the mount.
    /// - Returns: The calibration.
    /// - Throws: What the calibrator throws.
    func calibrate() async throws -> MountCalibration {
        try await Calibrator(mover: mover, watcher: watcher).run { _ in }
    }

    /// The stars in the next picture.
    /// - Returns: The stars, the brightest first.
    /// - Throws: `CameraError` when the camera is gone.
    func stars() async throws -> [Star] { StarDetector.stars(in: try await telescope.camera.nextFrame().image) }
}

/// A clock whose waits cancel the task that waits.
final class CancellingClock: TelescopeClock {
    /// The clock that counts the time.
    let clock: VirtualClock

    /// A clock that cancels.
    /// - Parameter clock: The clock that counts the time.
    init(clock: VirtualClock) { self.clock = clock }

    /// The time in seconds.
    var now: Double { clock.now }

    /// Cancels the current task and waits.
    /// - Parameter seconds: How long.
    /// - Throws: `CancellationError`.
    func sleep(_ seconds: Double) async throws {
        withUnsafeCurrentTask { $0?.cancel() }
        try await clock.sleep(seconds)
    }
}

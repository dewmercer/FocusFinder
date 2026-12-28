// Packages/FocusFinderKit/Tests/FocusFinderKitTests/VideoCameraTests.swift
//
// Purpose:
//   Tests of the camera's own thread, with a driver that isn't connected to anything.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import Synchronization
import Telescope
import Testing

/// A driver whose pictures the test hands out one by one.
private final class FakeDriver: CameraDriver {
    /// What happens at the next read.
    enum Step {
        /// A picture with all pixels of this value.
        case picture(UInt16)
        /// No picture in time.
        case timeout
        /// An error.
        case failure(CameraError)
    }

    /// What the driver was told and has still to do.
    private struct State {
        /// The coming reads.
        var steps: [Step] = []
        /// The exposure settings received.
        var exposures: [Double] = []
        /// How many pictures were read.
        var reads = 0
        /// The longest wait asked for, in seconds.
        var longestTimeout = 0.0
        /// Whether it is open.
        var isOpen = false
    }

    /// The error that opening ends with, or nil.
    private let openError: CameraError?
    /// The state.
    private let state = Mutex(State())

    /// A driver.
    /// - Parameter openError: The error that opening ends with, or nil.
    init(openError: CameraError? = nil) { self.openError = openError }

    /// The exposure settings received.
    var exposures: [Double] { state.withLock { $0.exposures } }
    /// How many pictures were read.
    var reads: Int { state.withLock { $0.reads } }
    /// The longest wait asked for, in seconds.
    var longestTimeout: Double { state.withLock { $0.longestTimeout } }
    /// Whether it is open.
    var isOpen: Bool { state.withLock { $0.isOpen } }

    /// Adds a coming read.
    /// - Parameter step: What happens then.
    func add(_ step: Step) { state.withLock { $0.steps.append(step) } }

    /// Opens the camera.
    /// - Returns: What it says about itself: a sensor of 8 × 4 pixels.
    /// - Throws: The error that the test chose.
    func open() throws -> CameraDriverInfo {
        if let openError { throw openError }
        state.withLock { $0.isOpen = true }
        return CameraDriverInfo(
            camera: CameraInfo(name: "Fake", exposureRange: 0.001...10, gainRange: 0...100), width: 8, height: 4)
    }

    /// Remembers the exposure.
    /// - Parameters:
    ///   - seconds: The exposure time.
    ///   - gain: Not used.
    func setExposure(seconds: Double, gain: Int) { state.withLock { $0.exposures.append(seconds) } }

    /// Carries out the next step.
    /// - Parameters:
    ///   - buffer: Gets the picture.
    ///   - timeout: How long to wait; only remembered.
    /// - Returns: Whether there was a picture.
    /// - Throws: The error of the step.
    func read(into buffer: UnsafeMutableBufferPointer<UInt16>, timeout: Double) throws -> Bool {
        let step = state.withLock { state in
            state.longestTimeout = max(state.longestTimeout, timeout)
            return state.steps.isEmpty ? nil : state.steps.removeFirst()
        }
        switch step {
        case .picture(let value):
            buffer.update(repeating: value)
            state.withLock { $0.reads += 1 }
            return true
        case .failure(let error): throw error
        case .timeout, nil:
            Thread.sleep(forTimeInterval: 0.002)
            return false
        }
    }

    /// Closes the camera.
    func close() { state.withLock { $0.isOpen = false } }
}

/// The camera's thread.
@Suite struct VideoCameraTests {
    /// Waits until something is true.
    /// - Parameter condition: What to wait for.
    /// - Throws: An error when it takes more than half a minute.
    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "Waited too long")
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    /// Pictures arrive at half the sensor's size, with a start time before their arrival by the exposure time.
    @Test func deliversPictures() async throws {
        let driver = FakeDriver()
        let clock = VirtualClock()
        try await clock.sleep(100)
        let camera = VideoCamera(driver: driver, clock: clock)
        #expect(try await camera.open().name == "Fake")
        try await camera.setExposure(seconds: 2, gain: 10)
        driver.add(.picture(700))
        let frame = try await camera.nextFrame()
        #expect(frame.image.width == 4 && frame.image.height == 2 && frame.image.pixels.allSatisfy { $0 == 700 })
        #expect(frame.startTime <= 98 && frame.startTime > 97.5)
        #expect(driver.exposures == [2])
        await camera.close()
        #expect(!driver.isOpen)
    }

    /// After a change, the pictures that may still have the old exposure are left out: their time and brightness
    /// would be misjudged.
    @Test func skipsPicturesDuringExposureChange() async throws {
        let driver = FakeDriver()
        let camera = VideoCamera(driver: driver, clock: VirtualClock())
        _ = try await camera.open()
        try await camera.setExposure(seconds: 1, gain: 0)
        try await wait { driver.exposures == [1] }
        driver.add(.picture(1))
        #expect(try await camera.nextFrame().exposure == Exposure(seconds: 1, gain: 0))
        try await camera.setExposure(seconds: 0.1, gain: 5)
        try await wait { driver.exposures == [1, 0.1] }
        for value in [2, 3, 4] { driver.add(.picture(UInt16(value))) }
        let frame = try await camera.nextFrame()
        #expect(frame.image.pixels[0] == 4 && frame.exposure == Exposure(seconds: 0.1, gain: 5))
        await camera.close()
    }

    /// Whoever is slow gets the latest picture, not a queue of old ones.
    @Test func skipsOldPictures() async throws {
        let driver = FakeDriver()
        let camera = VideoCamera(driver: driver, clock: VirtualClock())
        _ = try await camera.open()
        for value in [1, 2, 3] { driver.add(.picture(UInt16(value))) }
        try await wait { driver.reads == 3 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(try await camera.nextFrame().image.pixels[0] == 3)
        // The next one is waited for, not the same one again.
        driver.add(.timeout)
        driver.add(.picture(4))
        #expect(try await camera.nextFrame().image.pixels[0] == 4)
        await camera.close()
    }

    /// A camera that is unplugged ends the waiting, now and later, and is closed.
    @Test func reportsUnplugging() async throws {
        let driver = FakeDriver()
        let camera = VideoCamera(driver: driver, clock: VirtualClock())
        _ = try await camera.open()
        driver.add(.failure(.disconnected))
        await #expect(throws: CameraError.disconnected) { try await camera.nextFrame() }
        await #expect(throws: CameraError.disconnected) { try await camera.nextFrame() }
        try await wait { !driver.isOpen }
        await camera.close()
    }

    /// Some cameras just fall silent when unplugged; that counts as unplugged too.
    @Test func noticesSilence() async throws {
        let camera = VideoCamera(driver: FakeDriver(), clock: VirtualClock())
        _ = try await camera.open()
        await #expect(throws: CameraError.disconnected) { try await camera.nextFrame() }
        await camera.close()
    }

    /// The driver is never asked to wait for long, so that closing is quick even with a long exposure.
    @Test func closesQuicklyDuringLongExposure() async throws {
        let driver = FakeDriver()
        let camera = VideoCamera(driver: driver, clock: VirtualClock())
        _ = try await camera.open()
        try await camera.setExposure(seconds: 10, gain: 0)
        try await wait { !driver.exposures.isEmpty }
        try await Task.sleep(for: .milliseconds(20))
        #expect(driver.longestTimeout <= 0.5)
        await camera.close()
    }

    /// Without a camera, opening says so.
    @Test func reportsMissingCamera() async throws {
        let camera = VideoCamera(driver: FakeDriver(openError: .notFound), clock: VirtualClock())
        await #expect(throws: CameraError.notFound) { try await camera.open() }
        await #expect(throws: CameraError.disconnected) { try await camera.nextFrame() }
        await camera.close()
    }

    /// Closing or cancelling ends the waiting for a picture that never comes.
    @Test func endsWaiting() async throws {
        let camera = VideoCamera(driver: FakeDriver(), clock: VirtualClock())
        _ = try await camera.open()
        let cancelled = Task { try await camera.nextFrame() }
        try await Task.sleep(for: .milliseconds(20))
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let closed = Task { try await camera.nextFrame() }
        try await Task.sleep(for: .milliseconds(20))
        await camera.close()
        await #expect(throws: CameraError.disconnected) { try await closed.value }
    }
}

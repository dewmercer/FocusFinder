// Packages/FocusFinderKit/Sources/Telescope/VideoCamera.swift
//
// Purpose:
//   Runs a camera's driver on a thread of its own and hands out its latest picture.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import Synchronization

/// What a driver says about its camera.
public struct CameraDriverInfo: Sendable {
    /// The camera's name and limits.
    public var camera: CameraInfo
    /// The width of the driver's pictures in pixels.
    public var width: Int
    /// The height of the driver's pictures in pixels.
    public var height: Int

    /// Information from a driver.
    /// - Parameters:
    ///   - camera: The camera's name and limits.
    ///   - width: The width of the driver's pictures in pixels. Valid range: 2 or more.
    ///   - height: The height of the driver's pictures in pixels. Valid range: 2 or more.
    public init(camera: CameraInfo, width: Int, height: Int) {
        self.camera = camera
        self.width = width
        self.height = height
    }
}

/// A maker's library for a camera. Its calls block, and all come from the same thread.
public protocol CameraDriver: AnyObject, Sendable {
    /// Opens the first camera found and starts its video, with the whole sensor in 16 bits.
    /// - Returns: What it says about itself.
    /// - Throws: `CameraError` when there is none or it can't be used.
    func open() throws -> CameraDriverInfo

    /// Sets the exposure time and the gain.
    /// - Parameters:
    ///   - seconds: The exposure time, within the camera's range.
    ///   - gain: The gain, within the camera's range.
    /// - Throws: `CameraError` when the camera refuses them.
    func setExposure(seconds: Double, gain: Int) throws

    /// Waits for a picture.
    /// - Parameters:
    ///   - buffer: Gets the pixels, row by row; holds a whole picture.
    ///   - timeout: How long to wait, in seconds. Valid range: above 0.
    /// - Returns: Whether a picture came in time.
    /// - Throws: `CameraError` when the camera is gone.
    func read(into buffer: UnsafeMutableBufferPointer<UInt16>, timeout: Double) throws -> Bool

    /// Stops the video and closes the camera. Does nothing when it isn't open.
    func close()
}

/// A camera whose driver runs on its own thread.
///
/// The thread reads all the time, so that no old picture waits in the driver and looks newer than it is: a
/// position of the focus motor is judged by pictures that began after it was reached.
public final class VideoCamera: Camera {
    /// How many pixels of the sensor are averaged into one, along each side. Even, so that color cameras give gray.
    private static let binning = 2
    /// How long a picture takes to come from the camera at most, in seconds. The start of an exposure is worked out
    /// from its arrival; taking it for a little too early only makes the app wait for one more picture.
    private static let transferTime = 0.1
    /// How long the driver may wait for a picture at a time, in seconds. Short, so that closing is quick.
    private static let slice = 0.25
    /// How many pictures after a change of the exposure may still have the old one: the picture being taken and one
    /// waiting in the driver.
    private static let outdatedPictures = 2
    /// Without a picture for three exposures and this many seconds, the camera counts as unplugged.
    private static let patience = 2.0

    /// What the thread and the callers share.
    private struct State {
        /// Whether the thread runs.
        var isRunning = false
        /// Whether the thread has been told to end.
        var shouldStop = false
        /// The exposure to set before the next read, or nil.
        var exposure: Exposure?
        /// The latest picture, or nil when it has been handed out.
        var latest: Frame?
        /// Those who wait for a picture.
        var waiting: [CheckedContinuation<Frame, any Error>] = []
        /// Those who wait for the thread to end.
        var closing: [CheckedContinuation<Void, Never>] = []
        /// Why no picture comes; nil while pictures come.
        var failure: (any Error)? = CameraError.disconnected
    }

    /// The driver, used only by the thread.
    private let driver: any CameraDriver
    /// The clock that pictures are timed with.
    private let clock: any TelescopeClock
    /// What the thread and the callers share.
    private let state = Mutex(State())

    /// A camera that isn't open yet.
    /// - Parameters:
    ///   - driver: Its driver.
    ///   - clock: The clock that pictures are timed with.
    public init(driver: any CameraDriver, clock: any TelescopeClock) {
        self.driver = driver
        self.clock = clock
    }

    /// Opens the camera and starts reading it. Call it once.
    /// - Returns: What it says about itself.
    /// - Throws: `CameraError` when there is none or it can't be used.
    public func open() async throws -> CameraInfo {
        try await withCheckedThrowingContinuation { continuation in
            state.withLock { $0.isRunning = true }
            let thread = Thread { self.run(continuation) }
            thread.name = "Camera"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    /// Sets how bright the pictures are, from one of the next pictures on. Those that come before it are left out.
    /// - Parameters:
    ///   - seconds: The exposure time, within the camera's range.
    ///   - gain: The gain, within the camera's range.
    /// - Throws: `CameraError` when the camera is gone.
    public func setExposure(seconds: Double, gain: Int) async throws {
        try state.withLock { state in
            if let failure = state.failure { throw failure }
            state.exposure = Exposure(seconds: seconds, gain: gain)
        }
    }

    /// Waits for the next picture. Only one task may wait at a time.
    /// - Returns: The latest picture that hasn't been returned before.
    /// - Throws: `CameraError` when the camera is gone, or `CancellationError`.
    public func nextFrame() async throws -> Frame {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let result: Result<Frame, any Error>? = state.withLock { state in
                    if Task.isCancelled { return .failure(CancellationError()) }
                    if let failure = state.failure { return .failure(failure) }
                    if let frame = state.latest {
                        state.latest = nil
                        return .success(frame)
                    }
                    state.waiting.append(continuation)
                    return nil
                }
                if let result { continuation.resume(with: result) }
            }
        } onCancel: {
            for waiting in takeWaiting() { waiting.resume(throwing: CancellationError()) }
        }
    }

    /// Ends the thread and waits until the driver is closed.
    public func close() async {
        await withCheckedContinuation { continuation in
            let isRunning = state.withLock { state in
                state.shouldStop = true
                if state.isRunning { state.closing.append(continuation) }
                return state.isRunning
            }
            if !isRunning { continuation.resume() }
        }
    }

    /// Removes those who wait for a picture.
    /// - Returns: Their continuations.
    private func takeWaiting() -> [CheckedContinuation<Frame, any Error>] {
        state.withLock { state in
            defer { state.waiting = [] }
            return state.waiting
        }
    }

    /// The thread: opens the driver, reads until told to stop or until the camera is gone, and closes the driver.
    /// - Parameter opened: Gets what the camera says about itself, or why it can't be opened.
    private func run(_ opened: CheckedContinuation<CameraInfo, any Error>) {
        var failure: any Error = CameraError.disconnected
        do {
            let info = try driver.open()
            state.withLock { $0.failure = nil }
            opened.resume(returning: info.camera)
            do { try read(width: info.width, height: info.height) } catch { failure = error }
        } catch {
            opened.resume(throwing: error)
        }
        driver.close()
        let closing = state.withLock { state in
            state.failure = failure
            state.latest = nil
            state.isRunning = false
            defer { state.closing = [] }
            return state.closing
        }
        for waiting in takeWaiting() { waiting.resume(throwing: failure) }
        for waiting in closing { waiting.resume() }
    }

    /// Reads pictures until told to stop.
    /// - Parameters:
    ///   - width: The width of the driver's pictures.
    ///   - height: The height of the driver's pictures.
    /// - Throws: `CameraError` when the camera is gone.
    private func read(width: Int, height: Int) throws {
        let buffer = UnsafeMutableBufferPointer<UInt16>.allocate(capacity: width * height)
        buffer.initialize(repeating: 0)
        defer { buffer.deallocate() }
        var current = Exposure(seconds: 0, gain: 0)
        var isFirst = true
        var outdated = 0
        var lastPicture = ContinuousClock.now
        while true {
            let (shouldStop, exposure) = state.withLock { state in
                defer { state.exposure = nil }
                return (state.shouldStop, state.exposure)
            }
            if shouldStop { return }
            if let exposure {
                try driver.setExposure(seconds: exposure.seconds, gain: exposure.gain)
                // Before the first setting the app has seen no pictures, so nothing can be mixed up.
                outdated = isFirst ? 0 : Self.outdatedPictures
                isFirst = false
                current = exposure
                lastPicture = .now
            }
            guard try driver.read(into: buffer, timeout: Self.slice) else {
                if ContinuousClock.now - lastPicture > .seconds(3 * current.seconds + Self.patience) {
                    throw CameraError.disconnected
                }
                continue
            }
            lastPicture = .now
            if outdated > 0 {
                outdated -= 1
                continue
            }
            let start = clock.now - current.seconds - Self.transferTime
            let image = GrayImage.binned(
                raw16: UnsafeBufferPointer(buffer), width: width, height: height, factor: Self.binning)
            let frame = Frame(image: image, startTime: start, exposure: current)
            let waiting = state.withLock { state in
                defer { state.waiting = [] }
                if state.waiting.isEmpty { state.latest = frame }
                return state.waiting
            }
            for continuation in waiting { continuation.resume(returning: frame) }
        }
    }
}

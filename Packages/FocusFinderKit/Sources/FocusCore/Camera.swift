// Packages/FocusFinderKit/Sources/FocusCore/Camera.swift
//
// Purpose:
//   What the app needs from a camera.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation

/// How long and how sensitively a picture is taken.
public struct Exposure: Sendable, Equatable {
    /// The exposure time in seconds. Valid range: above 0.
    public var seconds: Double
    /// The gain in the camera's steps of 0.1 dB. Valid range: 0 or more.
    public var gain: Int

    /// An exposure.
    /// - Parameters:
    ///   - seconds: The exposure time. Valid range: above 0.
    ///   - gain: The gain in steps of 0.1 dB. Valid range: 0 or more.
    public init(seconds: Double, gain: Int) {
        self.seconds = seconds
        self.gain = gain
    }

    /// How bright it makes a star, compared with one second at gain 0.
    public var light: Double { seconds * pow(10, Double(gain) / 200) }
}

/// A picture and how it was taken.
public struct Frame: Sendable {
    /// The picture.
    public let image: GrayImage
    /// When its exposure began, on the telescope's clock.
    public let startTime: Double
    /// The exposure that it was taken with.
    public let exposure: Exposure

    /// A picture and how it was taken.
    /// - Parameters:
    ///   - image: The picture.
    ///   - startTime: When its exposure began, on the telescope's clock.
    ///   - exposure: The exposure that it was taken with.
    public init(image: GrayImage, startTime: Double, exposure: Exposure) {
        self.image = image
        self.startTime = startTime
        self.exposure = exposure
    }
}

/// What a camera says about itself.
public struct CameraInfo: Sendable, Equatable {
    /// The model's name.
    public var name: String
    /// The exposure times it can use, in seconds.
    public var exposureRange: ClosedRange<Double>
    /// The gains it can use, in the camera's own steps.
    public var gainRange: ClosedRange<Int>

    /// Information about a camera.
    /// - Parameters:
    ///   - name: The model's name.
    ///   - exposureRange: The exposure times it can use, in seconds.
    ///   - gainRange: The gains it can use.
    public init(name: String, exposureRange: ClosedRange<Double>, gainRange: ClosedRange<Int>) {
        self.name = name
        self.exposureRange = exposureRange
        self.gainRange = gainRange
    }
}

/// A camera at the telescope.
public protocol Camera: Sendable {
    /// Starts the camera.
    /// - Returns: What it says about itself.
    /// - Throws: `CameraError` when there is none or it can't be used.
    func open() async throws -> CameraInfo

    /// Sets how bright the pictures are, from the next picture on.
    /// - Parameters:
    ///   - seconds: The exposure time, within the camera's range.
    ///   - gain: The gain, within the camera's range.
    /// - Throws: `CameraError` when the camera refuses.
    func setExposure(seconds: Double, gain: Int) async throws

    /// Waits for the next picture.
    /// - Returns: The latest picture that hasn't been returned before.
    /// - Throws: `CameraError` when the camera is gone, or `CancellationError`.
    func nextFrame() async throws -> Frame

    /// Turns the camera off.
    func close() async
}

/// A problem with the camera.
public enum CameraError: LocalizedError, Equatable, Sendable {
    /// No camera is plugged in.
    case notFound
    /// The camera was unplugged or turned off.
    case disconnected
    /// The camera reported a problem, with its description.
    case failed(String)

    /// What happened and what to do about it, for the user.
    public var errorDescription: String? {
        switch self {
        case .notFound:
            "No ZWO camera found. Check its USB cable, and close other programs that use the camera."
        case .disconnected: "The camera was disconnected."
        case .failed(let reason): "The camera reported a problem: \(reason)."
        }
    }
}

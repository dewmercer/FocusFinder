// Packages/FocusFinderKit/Sources/Telescope/StarWatcher.swift
//
// Purpose:
//   Follows one star from picture to picture and measures it.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// Where pictures come from.
public protocol FrameSource: Sendable {
    /// Waits for a picture.
    /// - Parameter time: When its exposure may begin at the earliest, on the telescope's clock.
    /// - Returns: The first such picture.
    /// - Throws: `CameraError` when the camera is gone, or `CancellationError`.
    func frame(startingAfter time: Double) async throws -> Frame
}

/// Follows a star, also when there are others.
public actor StarWatcher: SizeSource {
    /// How many times brighter or dimmer a star may look and still be the same.
    private static let brightnessFactor = 2.5
    /// How far the star may be from where it is expected, as a fraction of the picture's shorter side.
    private static let searchRadius = 0.35
    /// How many pictures without the star are put up with, for a passing cloud or a bump.
    private static let allowedMisses = 3
    /// Where the pictures come from.
    private let frames: any FrameSource
    /// The clock that the pictures are timed with.
    private let clock: any TelescopeClock
    /// Where the star was seen last, how bright for its picture's exposure, and whether too bright for the camera; nil
    /// before a star was chosen.
    private var target: (position: Vector2, brightness: Double, isSaturated: Bool)?

    /// A watcher that doesn't follow a star yet.
    /// - Parameters:
    ///   - frames: Where the pictures come from.
    ///   - clock: The clock that they are timed with.
    public init(frames: any FrameSource, clock: any TelescopeClock) {
        self.frames = frames
        self.clock = clock
    }

    /// Where the star was seen last, in pixels; nil before a star was chosen.
    public var position: Vector2? { target?.position }

    /// Chooses the star to follow.
    /// - Parameters:
    ///   - star: The star, as seen just now.
    ///   - exposure: The exposure of the picture that it was seen in.
    public func follow(_ star: Star, exposure: Exposure) {
        target = (star.position, star.flux / exposure.light, star.isSaturated)
    }

    /// Measures the star's size in pictures begun from now on.
    /// - Parameter count: How many pictures to combine. Valid range: 1 or more.
    /// - Returns: The middle one of the star's half-flux radii, in pixels.
    /// - Throws: `TelescopeError.starLost` when the star is gone, `CameraError`, or `CancellationError`.
    public func size(frames count: Int) async throws -> Double {
        var sizes: [Double] = []
        var misses = 0
        while sizes.count < count {
            let frame = try await nextFrame()
            if let star = find(in: frame) {
                sizes.append(star.halfFluxRadius)
                remember(star, in: frame)
            } else {
                misses += 1
                if misses > Self.allowedMisses { throw TelescopeError.starLost }
            }
        }
        return sizes.sorted()[sizes.count / 2]
    }

    /// Remembers where the star was seen and how bright it was.
    /// - Parameters:
    ///   - star: The star.
    ///   - frame: The picture that it was seen in.
    private func remember(_ star: Star, in frame: Frame) {
        target = (star.position, star.flux / frame.exposure.light, star.isSaturated)
    }

    /// Waits for a picture begun from now on.
    /// - Returns: The picture.
    /// - Throws: `CameraError` when the camera is gone, or `CancellationError`.
    private func nextFrame() async throws -> Frame {
        try Task.checkCancellation()
        return try await frames.frame(startingAfter: clock.now)
    }

    /// Finds the star in a picture: the one that best matches the expected place and brightness.
    /// - Parameter frame: The picture.
    /// - Returns: The star, or nil when it isn't there or the picture's edge cuts it off.
    private func find(in frame: Frame) -> Star? {
        guard let target else { return nil }
        let radius = Self.searchRadius * Double(min(frame.image.width, frame.image.height))
        let matches = StarDetector.stars(in: frame.image).compactMap { star -> (star: Star, mismatch: Double)? in
            let distance = (star.position - target.position).length / radius
            // The light of an overexposed star can't be measured: the sharper it gets, the more of it is lost.
            let isMeasured = !star.isSaturated && !target.isSaturated
            let change = star.flux / frame.exposure.light / target.brightness
            let brightness = isMeasured ? abs(log(change)) / log(Self.brightnessFactor) : 0
            guard !star.touchesEdge, distance <= 1, brightness <= 1 else { return nil }
            return (star, distance + brightness)
        }
        return matches.min { $0.mismatch < $1.mismatch }?.star
    }
}

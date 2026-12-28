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

/// Where a star was, how large, and when: the mean of a few pictures.
public struct Sighting: Sendable, Equatable {
    /// The star's position in pixels.
    public var position: Vector2
    /// The star's half-flux radius in pixels.
    public var size: Double
    /// The middle of the time over which it was measured, on the telescope's clock.
    public var time: Double
}

/// Follows a star, also when there are others.
public actor StarWatcher {
    /// How many times brighter or dimmer a star may look and still be the same.
    private static let brightnessFactor = 2.5
    /// How far the star may be from where it is expected, as a fraction of the picture's shorter side.
    private static let searchRadius = 0.35
    /// The same after a move whose effect is uncertain.
    private static let wideSearchRadius = 0.7
    /// How many pictures without the star are put up with, for a passing cloud or a bump.
    private static let allowedMisses = 3
    /// The fewest pictures that a drift is measured from.
    private static let driftFrames = 5
    /// Stars with at least this fraction of the brightest one's light are good enough to calibrate with.
    private static let goodBrightness = 0.2

    /// Where the pictures come from.
    private let frames: any FrameSource
    /// The clock that the pictures are timed with.
    private let clock: any TelescopeClock
    /// Where the star is expected at `time`, how bright, and whether too bright for the camera; nil before a star was
    /// chosen.
    private var target: (position: Vector2, flux: Double, isSaturated: Bool, time: Double)?
    /// Whether the star has to be searched for widely, because it isn't known well where the last move took it.
    private var isUncertain = false
    /// How fast the star drifts, in pixels per second.
    public private(set) var drift = Vector2.zero
    /// The picture's width and height in pixels; 0 before the first picture.
    private var pictureSize = Vector2.zero

    /// A watcher that doesn't follow a star yet.
    /// - Parameters:
    ///   - frames: Where the pictures come from.
    ///   - clock: The clock that they are timed with.
    public init(frames: any FrameSource, clock: any TelescopeClock) {
        self.frames = frames
        self.clock = clock
    }

    /// Where the star was seen last or is expected, in pixels; nil before a star was chosen.
    public var position: Vector2? { target?.position }
    /// The middle of the picture in pixels.
    public var center: Vector2 { pictureSize * 0.5 }
    /// The picture's shorter side in pixels.
    public var shorterSide: Double { min(pictureSize.x, pictureSize.y) }

    /// Chooses the star to follow.
    /// - Parameter star: The star, as seen just now.
    public func follow(_ star: Star) {
        target = (star.position, star.flux, star.isSaturated, clock.now)
        drift = .zero
        isUncertain = false
    }

    /// Chooses the star nearest the center, leaving out dim ones and those at the edge.
    /// - Throws: `TelescopeError.noStar` when there is none, `CameraError`, or `CancellationError`.
    public func followStarNearestCenter() async throws {
        let stars = StarDetector.stars(in: try await nextImage().image).filter { !$0.touchesEdge }
        let bright = stars.filter { $0.flux >= Self.goodBrightness * stars[0].flux }
        guard let star = StarDetector.nearest(to: center, in: bright, within: .infinity) else {
            throw TelescopeError.noStar
        }
        follow(star)
    }

    /// Tells where the star will be after a move, so that it is looked for there.
    /// - Parameters:
    ///   - position: The position in pixels.
    ///   - isUncertain: Whether the star may well be somewhere else.
    public func expect(at position: Vector2, isUncertain: Bool = false) {
        self.isUncertain = isUncertain
        target?.position = position
        target?.time = clock.now
    }

    /// Measures the star in pictures begun from now on.
    /// - Parameter count: How many pictures to combine. Valid range: 1 or more.
    /// - Returns: The mean position and the middle size.
    /// - Throws: `TelescopeError.starLost` when the star is gone, `CameraError`, or `CancellationError`.
    public func measure(frames count: Int = 3) async throws -> Sighting {
        let sightings = try await sightings { $0.count >= count }
        let mean = sightings.reduce(Vector2.zero) { $0 + $1.star.position } * (1 / Double(sightings.count))
        let time = sightings.reduce(0) { $0 + $1.time } / Double(sightings.count)
        let sizes = sightings.map(\.star.halfFluxRadius).sorted()
        return Sighting(position: mean, size: sizes[sizes.count / 2], time: time)
    }

    /// Measures how the star drifts while the mount is left alone, and allows for it from then on.
    /// - Parameter seconds: How long to look. Valid range: above 0.
    /// - Throws: `TelescopeError.starLost` when the star is gone, `CameraError`, or `CancellationError`.
    public func measureDrift(seconds: Double) async throws {
        let sightings = try await sightings { seen in
            guard let first = seen.first, let last = seen.last else { return false }
            return seen.count >= Self.driftFrames && last.time - first.time >= seconds
        }
        var estimator = DriftEstimator()
        for sighting in sightings { estimator.add(time: sighting.time, position: sighting.star.position) }
        drift = estimator.velocity ?? .zero
    }

    /// Looks at the star again and again.
    /// - Parameter isEnough: Gets everything seen so far and decides whether to stop.
    /// - Returns: The star in each picture, and when each exposure began.
    /// - Throws: `TelescopeError.starLost` when the star is gone, `CameraError`, or `CancellationError`.
    private func sightings(
        until isEnough: ([(star: Star, time: Double)]) -> Bool
    ) async throws -> [(star: Star, time: Double)] {
        var seen: [(star: Star, time: Double)] = []
        var misses = 0
        while !isEnough(seen) {
            let frame = try await nextImage()
            if let star = find(in: frame) {
                seen.append((star, frame.startTime))
                target = (star.position, star.flux, star.isSaturated, frame.startTime)
                isUncertain = false
            } else {
                misses += 1
                if misses > Self.allowedMisses { throw TelescopeError.starLost }
            }
        }
        return seen
    }

    /// Waits for a picture begun from now on.
    /// - Returns: The picture.
    /// - Throws: `CameraError` when the camera is gone, or `CancellationError`.
    private func nextImage() async throws -> Frame {
        try Task.checkCancellation()
        let frame = try await frames.frame(startingAfter: clock.now)
        pictureSize = Vector2(x: Double(frame.image.width), y: Double(frame.image.height))
        return frame
    }

    /// Finds the star in a picture: the one that best matches the expected place and brightness.
    /// - Parameter frame: The picture.
    /// - Returns: The star, or nil when it isn't there or the picture's edge cuts it off.
    private func find(in frame: Frame) -> Star? {
        guard let target else { return nil }
        let expected = target.position + drift * (frame.startTime - target.time)
        let radius = (isUncertain ? Self.wideSearchRadius : Self.searchRadius) * shorterSide
        let matches = StarDetector.stars(in: frame.image).compactMap { star -> (star: Star, mismatch: Double)? in
            let distance = (star.position - expected).length / radius
            // The light of an overexposed star can't be measured: the sharper it gets, the more of it is lost.
            let isMeasured = !star.isSaturated && !target.isSaturated
            let brightness = isMeasured ? abs(log(star.flux / target.flux)) / log(Self.brightnessFactor) : 0
            guard !star.touchesEdge, distance <= 1, brightness <= 1 else { return nil }
            return (star, distance + brightness)
        }
        return matches.min { $0.mismatch < $1.mismatch }?.star
    }
}

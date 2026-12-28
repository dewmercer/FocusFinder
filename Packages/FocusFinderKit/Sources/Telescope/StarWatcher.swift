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
    /// How far a star may jump at rest before it is watched for longer, in pixels.
    private static let calm = 0.7
    /// How long a jumping star's drift is watched, in seconds.
    private static let restlessDriftTime = 4.0
    /// How many pictures a position is the mean of: the fewest and the most.
    private static let measuredFrames = 3...12
    /// How often the drift is measured again at most until it no longer changes.
    private static let driftChecks = 6
    /// How much two measurements of a steady drift may differ, as a fraction.
    private static let steadiness = 0.15
    /// How many times its uncertainty a drift has to be to count as one.
    private static let significance = 3.0
    /// Stars with at least this fraction of the brightest one's light are good enough to calibrate with.
    private static let goodBrightness = 0.2

    /// Where the pictures come from.
    private let frames: any FrameSource
    /// The clock that the pictures are timed with.
    private let clock: any TelescopeClock
    /// Where the star is expected at `time`, how bright for its picture's exposure, and whether too bright for the camera; nil before a star was
    /// chosen.
    private var target: (position: Vector2, brightness: Double, isSaturated: Bool, time: Double)?
    /// Whether the star has to be searched for widely, because it isn't known well where the last move took it.
    private var isUncertain = false
    /// How fast the star drifts, in pixels per second.
    public private(set) var drift = Vector2.zero
    /// How far the star jumps from picture to picture at rest, because of the air or vibrations: the standard deviation
    /// along each side, in pixels. 0 until the drift was measured.
    public private(set) var unrest = 0.0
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
    /// - Parameters:
    ///   - star: The star, as seen just now.
    ///   - exposure: The exposure of the picture that it was seen in.
    public func follow(_ star: Star, exposure: Exposure) {
        target = (star.position, star.flux / exposure.light, star.isSaturated, clock.now)
        drift = .zero
        unrest = 0
        isUncertain = false
    }

    /// Chooses the star nearest the center, leaving out dim ones and those at the edge.
    /// - Throws: `TelescopeError.noStar` when there is none, `CameraError`, or `CancellationError`.
    public func followStarNearestCenter() async throws {
        let frame = try await nextImage()
        let stars = StarDetector.stars(in: frame.image).filter { !$0.touchesEdge }
        let bright = stars.filter { $0.flux >= Self.goodBrightness * stars[0].flux }
        guard let star = StarDetector.nearest(to: center, in: bright, within: .infinity) else {
            throw TelescopeError.noStar
        }
        follow(star, exposure: frame.exposure)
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

    /// Tells that the star may be farther away than usual, because it isn't known how far a move takes it.
    public func searchWidely() { isUncertain = true }

    /// Looks for the star in one picture, wherever it is.
    /// - Returns: The star, or nil when it isn't there.
    /// - Throws: `CameraError`, or `CancellationError`.
    public func look() async throws -> Star? {
        let frame = try await nextImage()
        guard let star = find(in: frame, within: .infinity) else { return nil }
        remember(star, in: frame)
        return star
    }

    /// Finds the star again after a move that was cut short, so that nobody knows how far it got.
    /// - Returns: The star.
    /// - Throws: `TelescopeError.starLost` when it is gone, `CameraError`, or `CancellationError`.
    public func findAgain() async throws -> Star {
        isUncertain = true
        guard let star = try await sightings(until: { !$0.isEmpty }).first?.star else { throw TelescopeError.starLost }
        return star
    }

    /// Measures the star in pictures begun from now on.
    /// - Parameter count: How many pictures to combine, or nil for as many as the star's jumping calls for. Valid
    ///   range: 1 or more.
    /// - Returns: The mean position and the middle size.
    /// - Throws: `TelescopeError.starLost` when the star is gone, `CameraError`, or `CancellationError`.
    public func measure(frames count: Int? = nil) async throws -> Sighting {
        let count = count ?? steadyFrames
        let sightings = try await sightings { $0.count >= count }
        let mean = sightings.reduce(Vector2.zero) { $0 + $1.star.position } * (1 / Double(sightings.count))
        let time = sightings.reduce(0) { $0 + $1.time } / Double(sightings.count)
        let sizes = sightings.map(\.star.halfFluxRadius).sorted()
        return Sighting(position: mean, size: sizes[sizes.count / 2], time: time)
    }

    /// How many pictures even out the star's jumping.
    private var steadyFrames: Int {
        let wanted = pow(unrest / Self.calm * 2, 2).rounded(.up)
        return Int(min(max(wanted, Double(Self.measuredFrames.lowerBound)), Double(Self.measuredFrames.upperBound)))
    }

    /// How uncertain the distance between two measured positions is, as a standard deviation in pixels.
    public var uncertainty: Double { unrest * (2 / Double(steadyFrames)).squareRoot() }

    /// Measures how the star drifts while the mount is left alone, and allows for it from then on. Right after a move
    /// the telescope may still coast, which looks like a drift that gets slower, so a drift has to be steady to count.
    /// - Parameter seconds: How long to look. Valid range: above 0.
    /// - Throws: `TelescopeError.starLost` when the star is gone, `CameraError`, or `CancellationError`.
    public func measureDrift(seconds: Double) async throws {
        var (velocity, error) = try await watchDrift(seconds: seconds)
        if unrest > Self.calm {
            (velocity, error) = try await watchDrift(seconds: max(seconds, Self.restlessDriftTime))
        }
        for _ in 0..<Self.driftChecks where velocity.length > Self.significance * error {
            let before = (velocity: velocity, error: error)
            (velocity, error) = try await watchDrift(seconds: seconds)
            let allowed = Self.steadiness * velocity.length + 2 * (before.error + error)
            if (velocity - before.velocity).length <= allowed { break }
        }
        // Mere jumping looks like a small drift, which would add up to a large error during a move.
        drift = velocity.length > Self.significance * error ? velocity : .zero
    }

    /// Takes the star for standing still from now on.
    public func ignoreDrift() { drift = .zero }

    /// Watches the star at rest, and measures its drift and how far it jumps.
    /// - Parameter seconds: How long to look. Valid range: above 0.
    /// - Returns: The drift in pixels per second, and its standard error.
    /// - Throws: `TelescopeError.starLost` when the star is gone, `CameraError`, or `CancellationError`.
    private func watchDrift(seconds: Double) async throws -> (velocity: Vector2, error: Double) {
        let sightings = try await sightings { seen in
            guard let first = seen.first, let last = seen.last else { return false }
            return seen.count >= Self.driftFrames && last.time - first.time >= seconds
        }
        var estimator = DriftEstimator()
        for sighting in sightings { estimator.add(time: sighting.time, position: sighting.star.position) }
        let velocity = estimator.velocity ?? .zero
        let count = Double(sightings.count)
        let middle = sightings.reduce(0) { $0 + $1.time } / count
        let mean = sightings.reduce(Vector2.zero) { $0 + $1.star.position } * (1 / count)
        var squares = 0.0
        var spread = 0.0
        for sighting in sightings {
            let rest = sighting.star.position - mean - velocity * (sighting.time - middle)
            squares += rest.x * rest.x + rest.y * rest.y
            spread += (sighting.time - middle) * (sighting.time - middle)
        }
        unrest = (squares / 2 / max(count - 2, 1)).squareRoot()
        return (velocity, unrest * (2 / max(spread, .leastNonzeroMagnitude)).squareRoot())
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
            if let star = find(in: frame, within: isUncertain ? Self.wideSearchRadius : Self.searchRadius) {
                seen.append((star, frame.startTime))
                remember(star, in: frame)
            } else {
                misses += 1
                if misses > Self.allowedMisses { throw TelescopeError.starLost }
            }
        }
        return seen
    }

    /// Remembers where the star was seen and how bright it was.
    /// - Parameters:
    ///   - star: The star.
    ///   - frame: The picture that it was seen in.
    private func remember(_ star: Star, in frame: Frame) {
        target = (star.position, star.flux / frame.exposure.light, star.isSaturated, frame.startTime)
        isUncertain = false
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
    /// - Parameters:
    ///   - frame: The picture.
    ///   - reach: How far from the expected place it may be, as a fraction of the picture's shorter side. Valid
    ///     range: above 0; infinity for anywhere.
    /// - Returns: The star, or nil when it isn't there or the picture's edge cuts it off.
    private func find(in frame: Frame, within reach: Double) -> Star? {
        guard let target else { return nil }
        let expected = target.position + drift * (frame.startTime - target.time)
        let radius = reach * shorterSide
        let matches = StarDetector.stars(in: frame.image).compactMap { star -> (star: Star, mismatch: Double)? in
            let distance = (star.position - expected).length / radius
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

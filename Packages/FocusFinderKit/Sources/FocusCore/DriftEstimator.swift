// Packages/FocusFinderKit/Sources/FocusCore/DriftEstimator.swift
//
// Purpose:
//   Measures how fast a star drifts through the picture while the mount stands still.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// Fits a straight, steady movement to a star's positions.
public struct DriftEstimator: Sendable {
    /// When and where the star was seen.
    private var sightings: [(time: Double, position: Vector2)] = []

    /// An estimator that has seen nothing.
    public init() {}

    /// Adds a sighting of the star.
    /// - Parameters:
    ///   - time: When, in seconds on any clock.
    ///   - position: Where, in pixels.
    public mutating func add(time: Double, position: Vector2) { sightings.append((time, position)) }

    /// The star's speed in pixels per second, by least squares, or nil before it was seen at two different times.
    public var velocity: Vector2? {
        guard !sightings.isEmpty else { return nil }
        let count = Double(sightings.count)
        let meanTime = sightings.reduce(0) { $0 + $1.time } / count
        let mean = sightings.reduce(Vector2.zero) { $0 + $1.position } * (1 / count)
        var spread = 0.0
        var movement = Vector2.zero
        for sighting in sightings {
            let time = sighting.time - meanTime
            spread += time * time
            movement += (sighting.position - mean) * time
        }
        return spread > 1e-9 ? movement * (1 / spread) : nil
    }
}

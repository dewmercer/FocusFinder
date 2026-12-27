// Packages/FocusFinderKit/Tests/FocusFinderKitTests/TestImages.swift
//
// Purpose:
//   Draws the artificial pictures that the star detection tests measure.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// A picture being drawn, in floating point so that light adds up.
struct Canvas {
    /// The picture's width and height in pixels.
    let width: Int, height: Int
    /// The brightness of each pixel, row by row.
    var values: [Double]
    /// The state of the noise generator, so that every run draws the same noise.
    private var seed: UInt64 = 0x9E37_79B9_7F4A_7C15

    /// An evenly lit picture.
    /// - Parameters:
    ///   - width: Width in pixels. Valid range: above 0.
    ///   - height: Height in pixels. Valid range: above 0.
    ///   - background: The brightness everywhere. Valid range: 0 to 65535.
    init(width: Int = 400, height: Int = 300, background: Double = 1000) {
        self.width = width
        self.height = height
        values = Array(repeating: background, count: width * height)
    }

    /// Adds light to every pixel.
    /// - Parameter light: The brightness to add at a pixel's column and row.
    mutating func add(_ light: (Double, Double) -> Double) {
        for y in 0..<height {
            for x in 0..<width { values[y * width + x] += light(Double(x), Double(y)) }
        }
    }

    /// Adds a star in focus.
    /// - Parameters:
    ///   - center: Its middle.
    ///   - peak: The brightness of its middle.
    ///   - sigma: Its blur in pixels. Valid range: above 0.
    mutating func addStar(at center: Vector2, peak: Double, sigma: Double) {
        add { x, y in
            peak * exp(-(pow(x - center.x, 2) + pow(y - center.y, 2)) / (2 * sigma * sigma))
        }
    }

    /// Adds a star far out of focus: a ring with the dark shadow of the secondary mirror.
    /// - Parameters:
    ///   - center: Its middle.
    ///   - brightness: The brightness of the ring.
    ///   - outer: The ring's outer radius in pixels.
    ///   - inner: The shadow's radius in pixels. Valid range: 0 to `outer`.
    mutating func addRing(at center: Vector2, brightness: Double, outer: Double, inner: Double) {
        add { x, y in
            let radius = hypot(x - center.x, y - center.y)
            return radius <= outer && radius >= inner ? brightness : 0
        }
    }

    /// Adds noise with a normal distribution.
    /// - Parameter sigma: Its standard deviation. Valid range: 0 or more.
    mutating func addNoise(sigma: Double) {
        for index in values.indices {
            let radius = sqrt(-2 * log(max(uniform(), 1e-12)))
            values[index] += sigma * radius * cos(2 * .pi * uniform())
        }
    }

    /// The next random number (SplitMix64).
    /// - Returns: A number from 0 up to 1.
    private mutating func uniform() -> Double {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }

    /// The finished picture.
    var image: GrayImage {
        GrayImage(width: width, height: height, pixels: values.map { UInt16(min(max($0.rounded(), 0), 65535)) })
    }
}

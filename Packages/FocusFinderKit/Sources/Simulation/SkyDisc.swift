// Packages/FocusFinderKit/Sources/Simulation/SkyDisc.swift
//
// Purpose:
//   The Moon, the Sun or a planet as the simulated telescope shows it.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// A large object in the simulated sky.
public struct SkyDisc: Sendable {
    /// What it looks like.
    public enum Surface: String, Sendable, CaseIterable {
        /// Evenly bright up to its rim.
        case fullMoon
        /// Lit from the right, with an uneven line between day and night down its middle.
        case halfMoon
        /// Somewhat darker toward its rim.
        case sun
        /// Much darker toward its rim, like Jupiter.
        case planet

        /// How bright it is on the way from its middle to its rim.
        /// - Parameter height: The height of the place above the disc's edge, as seen from the side: 1 in the middle, 0
        ///   at the rim. Valid range: 0 to 1.
        /// - Returns: The brightness as a fraction of the brightest.
        fileprivate func brightness(height: Double) -> Double {
            switch self {
            case .fullMoon, .halfMoon: 1
            case .sun: 0.3 + 0.93 * height - 0.23 * height * height
            case .planet: 0.15 + 0.85 * height
            }
        }
    }

    /// Where its middle is in the picture at the start, in pixels. It may be outside the picture.
    public var center: Vector2
    /// Its radius in pixels.
    public var radius: Double
    /// Its brightest pixels at the usual exposure, above the sky.
    public var brightness: Double
    /// What it looks like.
    public var surface: Surface

    /// A disc.
    /// - Parameters:
    ///   - center: Where its middle is in the picture at the start, in pixels.
    ///   - radius: Its radius in pixels. Valid range: above 0.
    ///   - brightness: Its brightest pixels at the usual exposure. Valid range: above 0.
    ///   - surface: What it looks like.
    public init(center: Vector2, radius: Double, brightness: Double, surface: Surface) {
        self.center = center
        self.radius = radius
        self.brightness = brightness
        self.surface = surface
    }

    /// How many steps a pixel is divided into across the rim.
    private static let steps = 2
    /// The size of the hills along the line between day and night, in pixels.
    private static let hills = 12.0

    /// Adds the disc's light to a picture.
    ///
    /// The rim is blurred as a straight edge would be, which is right as long as the blur is small beside the disc.
    /// - Parameters:
    ///   - values: The picture's pixels, row by row.
    ///   - width: The picture's width in pixels.
    ///   - shift: How far the disc has moved, in pixels.
    ///   - ring: The outer and the inner radius of the ring that a star out of focus shows, in pixels. Valid range: 0 or
    ///     more.
    ///   - sharpest: The blur in focus, as a standard deviation in pixels. Valid range: above 0.
    ///   - light: How much light there is, as a multiple of the usual. Valid range: above 0.
    func draw(
        on values: inout [Float], width: Int, shift: Vector2, ring: (outer: Double, inner: Double), sharpest: Double,
        light: Double
    ) {
        let middle = center + shift
        let reach = ring.outer + 5 * sharpest
        let profile = profile(ring: ring, sharpest: sharpest, reach: reach)
        for index in values.indices {
            let x = Double(index % width) - middle.x
            let y = Double(index / width) - middle.y
            let place = ((x * x + y * y).squareRoot() - radius + reach) * Double(Self.steps)
            let part: Double
            if place < 0 {
                let height = max(1 - (x * x + y * y) / (radius * radius), 0).squareRoot()
                part = surface.brightness(height: height)
            } else {
                let step = Int(place)
                guard step + 1 < profile.count else { continue }
                part = profile[step] + (place - Double(step)) * (profile[step + 1] - profile[step])
            }
            values[index] += Float(brightness * light * part * (surface == .halfMoon ? Self.daylight(x, y, radius) : 1))
        }
    }

    /// The brightness across the blurred rim.
    /// - Parameters:
    ///   - ring: The ring that a star out of focus shows.
    ///   - sharpest: The blur in focus.
    ///   - reach: How far from the rim to begin and to end, in pixels.
    /// - Returns: The brightness in steps of `1 / steps` pixels, from the inside out.
    private func profile(ring: (outer: Double, inner: Double), sharpest: Double, reach: Double) -> [Double] {
        let size = 1 / Double(Self.steps)
        let half = Int(reach / size)
        /// A round spot's light, added up along lines.
        /// - Parameters:
        ///   - radius: The spot's radius.
        ///   - x: The line's distance from its middle.
        /// - Returns: The length of the line in the spot.
        func chord(_ radius: Double, _ x: Double) -> Double { max(radius * radius - x * x, 0).squareRoot() }
        let offsets = (-half...half).map { Double($0) * size }
        let air = offsets.map { exp(-$0 * $0 / (2 * sharpest * sharpest)) }
        var spread = air
        if ring.outer > size {
            let lines = offsets.map { chord(ring.outer, $0) - chord(ring.inner, $0) }
            spread = offsets.indices.map { index in
                var sum = 0.0
                for other in offsets.indices {
                    let place = index - other + half
                    if air.indices.contains(place) { sum += lines[other] * air[place] }
                }
                return sum
            }
        }
        let total = spread.reduce(0, +)
        return (0...2 * half).map { index in
            let distance = Double(index - half) * size
            return zip(offsets, spread).reduce(0) { sum, item in
                let place = (radius + distance - item.0) / radius
                guard place < 1 else { return sum }
                return sum + item.1 * surface.brightness(height: max(1 - place * place, 0).squareRoot())
            } / total
        }
    }

    /// How much light falls on a place of the half Moon.
    /// - Parameters:
    ///   - x: How far right of the middle it is, in pixels.
    ///   - y: How far below the middle it is, in pixels.
    ///   - radius: The Moon's radius in pixels.
    /// - Returns: The light as a fraction of full daylight.
    private static func daylight(_ x: Double, _ y: Double, _ radius: Double) -> Double {
        // Hills catch the light before the plains do. Close to the rim they are seen from the side and hardly matter.
        let rest = 1 - (x * x + y * y) / (radius * radius)
        let sun = x / radius + 0.12 * hill(x / hills, y / hills) * min(max(rest, 0) * 4, 1)
        return min(max(sun, 0) * 3, 1)
    }

    /// The height of the ground, which changes smoothly from place to place.
    /// - Parameters:
    ///   - x: The place's column, in sizes of a hill.
    ///   - y: The place's row, in sizes of a hill.
    /// - Returns: The height from -1 to 1.
    private static func hill(_ x: Double, _ y: Double) -> Double {
        let (column, row) = (x.rounded(.down), y.rounded(.down))
        /// The height at a corner of the grid.
        /// - Parameters:
        ///   - dx: 0 for the left, 1 for the right.
        ///   - dy: 0 for the upper, 1 for the lower.
        /// - Returns: The height from -1 to 1.
        func corner(_ dx: Double, _ dy: Double) -> Double {
            var hash = UInt64(bitPattern: Int64(column + dx) &* 73_856_093 ^ Int64(row + dy) &* 19_349_663)
            hash = (hash ^ (hash >> 30)) &* 0xBF58_476D_1CE4_E5B9
            hash = (hash ^ (hash >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((hash ^ (hash >> 31)) >> 11) / Double(1 << 52) - 1
        }
        let (right, down) = (x - column, y - row)
        let upper = corner(0, 0) * (1 - right) + corner(1, 0) * right
        let lower = corner(0, 1) * (1 - right) + corner(1, 1) * right
        return upper * (1 - down) + lower * down
    }
}

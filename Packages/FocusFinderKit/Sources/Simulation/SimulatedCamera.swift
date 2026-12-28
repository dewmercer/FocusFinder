// Packages/FocusFinderKit/Sources/Simulation/SimulatedCamera.swift
//
// Purpose:
//   The simulated camera: draws the stars as the telescope shows them.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// A camera at the simulated telescope.
struct SimulatedCamera: Camera {
    /// The exposure time for which the stars' brightness is given, in seconds.
    static let usualExposure = 0.2
    /// The gain for which the stars' brightness is given, in steps of 0.1 dB as on ZWO's cameras.
    static let usualGain = 200
    /// The brightness of an empty sky at the usual exposure.
    private static let background = 800.0
    /// The blur of a star in focus, as a standard deviation in pixels. It stands for the air's unrest.
    private static let sharpest = 2.5
    /// The size of the secondary mirror's shadow, as a fraction of the ring.
    private static let shadow = 0.35

    /// Noise with a standard deviation of 1, used over and over from different places.
    private static let noise: [Float] = {
        var generator = SystemRandomNumberGenerator()
        return (0..<(1 << 17)).map { _ in
            let radius = sqrt(-2 * log(Float.random(in: 1e-7...1, using: &generator)))
            return radius * cos(2 * .pi * Float.random(in: 0...1, using: &generator))
        }
    }()

    /// The telescope that the camera looks through.
    let telescope: SimulatedTelescope

    /// Turns the camera on.
    /// - Returns: What it says about itself.
    func open() async throws -> CameraInfo {
        telescope.setCamera(isOn: true)
        return CameraInfo(name: "Simulated Camera", exposureRange: 0.001...10, gainRange: 0...600)
    }

    /// Sets how bright the pictures are.
    /// - Parameters:
    ///   - seconds: The exposure time.
    ///   - gain: The gain.
    /// - Throws: `CameraError.disconnected` when the camera is off.
    func setExposure(seconds: Double, gain: Int) async throws {
        guard telescope.cameraIsOn else { throw CameraError.disconnected }
        telescope.exposure = (seconds, gain)
    }

    /// Takes the next picture.
    /// - Returns: The picture.
    /// - Throws: `CameraError.disconnected` when the camera is off, or `CancellationError`.
    func nextFrame() async throws -> Frame {
        let start = telescope.clock.now
        let exposure = telescope.exposure
        // The stars are drawn where they are in the middle of the exposure.
        try await telescope.clock.sleep(exposure.seconds / 2)
        let view = telescope.view()
        try await telescope.clock.sleep(exposure.seconds / 2)
        guard telescope.cameraIsOn else { throw CameraError.disconnected }
        let light = exposure.seconds / Self.usualExposure * pow(10, Double(exposure.gain - Self.usualGain) / 200)
        return Frame(
            image: draw(shift: view.shift + unrest(), defocus: view.defocus, light: light), startTime: start,
            exposure: Exposure(seconds: exposure.seconds, gain: exposure.gain))
    }

    /// How far the air throws the stars in one picture.
    /// - Returns: The shift in pixels.
    private func unrest() -> Vector2 {
        /// The shift along one side.
        /// - Returns: The shift in pixels.
        func part() -> Double { Double(Self.noise.randomElement() ?? 0) * telescope.setup.unrest }
        return Vector2(x: part(), y: part())
    }

    /// Turns the camera off.
    func close() async { telescope.setCamera(isOn: false) }

    /// Draws the picture.
    /// - Parameters:
    ///   - shift: How far the stars have moved, in pixels.
    ///   - defocus: The distance from best focus, in steps of the focuser.
    ///   - light: How much light there is, as a multiple of the usual. Valid range: above 0.
    /// - Returns: The picture.
    private func draw(shift: Vector2, defocus: Double, light: Double) -> GrayImage {
        let setup = telescope.setup
        var values = [Float](repeating: Float(Self.background * light), count: setup.width * setup.height)
        let profile = Self.profile(outer: abs(defocus) * setup.focus.blurPerStep)
        for star in setup.stars {
            let center = star.position + shift
            let column = Int(center.x)
            let row = Int(center.y)
            let columns = (column - profile.count..<column + profile.count).clamped(to: 0..<setup.width)
            let rows = (row - profile.count..<row + profile.count).clamped(to: 0..<setup.height)
            let brightness = star.brightness * light
            for y in rows {
                for x in columns {
                    let radius = (Vector2(x: Double(x), y: Double(y)) - center).length
                    let ring = Int(radius)
                    guard ring + 1 < profile.count else { continue }
                    let part = radius - Double(ring)
                    let value = profile[ring] * (1 - part) + profile[ring + 1] * part
                    values[y * setup.width + x] += Float(brightness * value)
                }
            }
        }
        let noise = Self.noise
        let offset = Int.random(in: 0..<noise.count)
        let strength = Float(setup.noise)
        let pixels = values.indices.map { index in
            UInt16(min(max(values[index] + strength * noise[(index + offset) & (noise.count - 1)], 0), 65520))
        }
        return GrayImage(width: setup.width, height: setup.height, pixels: pixels)
    }

    /// How a star's light spreads out from its middle.
    /// - Parameter outer: The outer radius of its ring, in pixels. Valid range: 0 or more.
    /// - Returns: The brightness at each whole pixel from the middle, for a star whose pixels add up to 1.
    private static func profile(outer: Double) -> [Double] {
        // Close to focus a blurred spot, further away a ring with soft edges.
        let spread = (sharpest * sharpest + pow(0.637 * outer, 2)).squareRoot()
        let isRing = outer > 4 * sharpest
        let reach = Int(isRing ? outer + 4 * sharpest : 5 * spread) + 2
        let values = (0..<reach).map { radius -> Double in
            let radius = Double(radius)
            guard isRing else { return exp(-radius * radius / (2 * spread * spread)) }
            let rim = 1 / (1 + exp((radius - outer) / (sharpest / 2)))
            let hole = 1 / (1 + exp((radius - shadow * outer) / (sharpest / 2)))
            return max(rim - hole, 0)
        }
        // Rings of 1 pixel: the light at a radius counts for the whole circumference.
        let sum = values.enumerated().reduce(0) { sum, item in
            sum + item.element * (item.offset == 0 ? .pi / 4 : 2 * .pi * Double(item.offset))
        }
        return values.map { $0 / sum }
    }
}

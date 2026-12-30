// Packages/FocusFinderKit/Tests/FocusFinderKitTests/DiscDetectorTests.swift
//
// Purpose:
//   Tests of finding the rim of the Moon, the Sun and planets and measuring how sharp it is.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Simulation
import Testing

/// Finding and measuring discs.
@Suite struct DiscDetectorTests {
    /// A disc that is entirely in the picture, off its middle.
    private static let whole = (center: Vector2(x: 260, y: 220), radius: 150.0)
    /// A disc much larger than the picture, of which only the right rim is in it.
    private static let cut = (center: Vector2(x: -250, y: 260), radius: 640.0)

    /// Takes a picture of a disc.
    /// - Parameters:
    ///   - surface: What the disc looks like.
    ///   - place: Where it is and how large.
    ///   - blur: The radius of the blur in pixels. Valid range: 0 or more.
    ///   - exposure: The exposure time in seconds; 0.2 is the usual.
    /// - Returns: The picture.
    /// - Throws: `CameraError`, which the simulation doesn't.
    private func picture(
        _ surface: SkyDisc.Surface, _ place: (center: Vector2, radius: Double), blur: Double = 0, exposure: Double = 0.2
    ) async throws -> GrayImage {
        let setup = SimulatedTelescope.Setup(
            width: 640, height: 480, stars: [],
            disc: SkyDisc(center: place.center, radius: place.radius, brightness: 30000, surface: surface),
            focus: .init(position: 20000 + blur, best: 20000, blurPerStep: 1), noise: 300)
        let camera = SimulatedTelescope(setup, clock: VirtualClock()).camera
        _ = try await camera.open()
        try await camera.setExposure(seconds: exposure, gain: 200)
        return try await camera.nextFrame().image
    }

    /// The rim is found when the whole disc is in the picture and when only a part of it is.
    @Test(arguments: SkyDisc.Surface.allCases, [false, true])
    func findsRim(surface: SkyDisc.Surface, isCut: Bool) async throws {
        let place = isCut ? Self.cut : Self.whole
        let disc = try #require(DiscDetector.look(at: try await picture(surface, place)).disc)
        #expect(abs(disc.radius / place.radius - 1) < 0.05, "\(disc.radius)")
        #expect((disc.center - place.center).length < 0.05 * place.radius)
        #expect(!disc.isSaturated && disc.rim.count >= 4)
        #expect(disc.rim.allSatisfy { abs(($0 - place.center).length - place.radius) < 4 })
    }

    /// The edge gets wider with every bit of blur.
    @Test(arguments: SkyDisc.Surface.allCases, [false, true])
    func widensOutOfFocus(surface: SkyDisc.Surface, isCut: Bool) async throws {
        var widths: [Double] = []
        for blur in [0.0, 5, 10, 20, 40] {
            let image = try await picture(surface, isCut ? Self.cut : Self.whole, blur: blur)
            widths.append(try #require(DiscDetector.look(at: image).disc).edgeWidth)
        }
        #expect(zip(widths, widths.dropFirst()).allSatisfy { $1 > 1.1 * $0 }, "\(widths)")
    }

    /// The width doesn't depend on the exposure.
    @Test func ignoresExposure() async throws {
        let usual = try #require(DiscDetector.look(at: try await picture(.sun, Self.cut)).disc)
        let short = try #require(DiscDetector.look(at: try await picture(.sun, Self.cut, exposure: 0.1)).disc)
        #expect(abs(short.edgeWidth / usual.edgeWidth - 1) < 0.05)
    }

    /// A disc that is too bright for the camera is reported as such.
    @Test func noticesOverexposure() async throws {
        let look = DiscDetector.look(at: try await picture(.fullMoon, Self.cut, exposure: 1))
        #expect(look.disc?.isSaturated == true && look.brightest > 0.99)
    }

    /// Without a rim nothing is measured: only the line between day and night, only the disc's inside, or only sky.
    @Test(arguments: [0.0, 10, 30]) func refusesPicturesWithoutRim(blur: Double) async throws {
        let around = (center: Vector2(x: 320, y: 240), radius: 1400.0)
        for surface in SkyDisc.Surface.allCases {
            let disc = DiscDetector.look(at: try await picture(surface, around, blur: blur)).disc
            #expect(disc == nil, "\(surface) \(disc.map { "\($0.radius) \($0.edgeWidth)" } ?? "")")
        }
        let away = (center: Vector2(x: 3000, y: 240), radius: 1400.0)
        #expect(DiscDetector.look(at: try await picture(.sun, away, blur: blur)).disc == nil)
    }

    /// A star in focus is no disc.
    @Test func refusesStar() {
        var canvas = Canvas()
        canvas.addStar(at: Vector2(x: 200, y: 150), peak: 40000, sigma: 2.5)
        canvas.addNoise(sigma: 30)
        #expect(DiscDetector.look(at: canvas.image).disc == nil)
    }

    /// Pictures too small to measure are no problem.
    @Test(arguments: [0, 1, 5, 40]) func acceptsTinyPictures(size: Int) {
        let image = GrayImage(width: size, height: size, pixels: Array(repeating: 500, count: size * size))
        #expect(DiscDetector.look(at: image).disc == nil)
    }
}

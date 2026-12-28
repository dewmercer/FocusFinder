// Packages/FocusFinderKit/Tests/FocusFinderKitTests/StarDetectorTests.swift
//
// Purpose:
//   Tests of the picture type and of finding and measuring stars.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Testing

/// Finding and measuring stars.
@Suite struct StarDetectorTests {
    /// A star's position is right to a fifth of a pixel in a noisy picture.
    @Test func measuresPosition() throws {
        var canvas = Canvas()
        canvas.addStar(at: Vector2(x: 151.3, y: 88.6), peak: 8000, sigma: 3)
        canvas.addNoise(sigma: 100)
        let stars = StarDetector.stars(in: canvas.image)
        #expect(stars.count == 1)
        let star = try #require(stars.first)
        #expect((star.position - Vector2(x: 151.3, y: 88.6)).length < 0.2)
        #expect(!star.isSaturated && !star.touchesEdge)
    }

    /// A ring from a star far out of focus is one star, at the middle of the ring.
    @Test func ringIsOneStar() throws {
        var canvas = Canvas()
        canvas.addRing(at: Vector2(x: 200, y: 150), brightness: 1500, outer: 40, inner: 15)
        canvas.addNoise(sigma: 100)
        let stars = StarDetector.stars(in: canvas.image)
        #expect(stars.count == 1)
        #expect((try #require(stars.first).position - Vector2(x: 200, y: 150)).length < 0.5)
    }

    /// Stars come out with the brightest first.
    @Test func sortsByBrightness() {
        var canvas = Canvas()
        canvas.addStar(at: Vector2(x: 80, y: 80), peak: 3000, sigma: 3)
        canvas.addStar(at: Vector2(x: 300, y: 200), peak: 9000, sigma: 3)
        canvas.addNoise(sigma: 50)
        let stars = StarDetector.stars(in: canvas.image)
        #expect(stars.count == 2)
        #expect(stars.first.map { $0.position.x > 200 } == true)
    }

    /// Noise alone and a single hot pixel are not stars.
    @Test func ignoresNoiseAndHotPixels() {
        var canvas = Canvas()
        canvas.addNoise(sigma: 100)
        canvas.values[150 * canvas.width + 200] = 60000
        #expect(StarDetector.stars(in: canvas.image).isEmpty)
    }

    /// An evenly dark picture without any noise has no stars.
    @Test func handlesFlatPicture() {
        #expect(StarDetector.stars(in: Canvas(background: 0).image).isEmpty)
        #expect(StarDetector.stars(in: Canvas(width: 3, height: 2).image).isEmpty)
    }

    /// The half-flux radius grows with the blur: 1.177 times sigma for a round Gaussian star.
    @Test(arguments: [2.0, 4.0, 8.0]) func sizeFollowsBlur(sigma: Double) throws {
        var canvas = Canvas()
        canvas.addStar(at: Vector2(x: 200, y: 150), peak: 20000, sigma: sigma)
        canvas.addNoise(sigma: 30)
        let star = try #require(StarDetector.stars(in: canvas.image).first)
        #expect(abs(star.halfFluxRadius - 1.177 * sigma) < 0.12 * sigma)
    }

    /// A clipped star and one cut off by the picture's edge are marked.
    @Test func flagsSaturationAndEdges() throws {
        var canvas = Canvas()
        canvas.addStar(at: Vector2(x: 200, y: 150), peak: 90000, sigma: 4)
        canvas.addStar(at: Vector2(x: 1, y: 40), peak: 8000, sigma: 4)
        let stars = StarDetector.stars(in: canvas.image)
        #expect(stars.count == 2)
        #expect(stars.first?.isSaturated == true && stars.first?.touchesEdge == false)
        #expect(stars.last?.isSaturated == false && stars.last?.touchesEdge == true)
    }

    /// The nearest star is found only within the distance asked for.
    @Test func findsNearest() {
        let stars = [Vector2(x: 10, y: 10), Vector2(x: 50, y: 10)].map {
            Star(position: $0, halfFluxRadius: 2, flux: 1000, peak: 0.5, isSaturated: false, touchesEdge: false)
        }
        #expect(StarDetector.nearest(to: Vector2(x: 44, y: 10), in: stars, within: 10) == stars[1])
        #expect(StarDetector.nearest(to: Vector2(x: 30, y: 10), in: stars, within: 10) == nil)
    }

    /// Binning averages blocks and drops what is left over at the edges.
    @Test func binsBlocks() {
        let raw: [UInt16] = [
            0, 4, 65535, 65535, 9,
            8, 12, 65535, 65535, 9,
            9, 9, 9, 9, 9,
        ]
        let image = raw.withUnsafeBufferPointer { GrayImage.binned(raw16: $0, width: 5, height: 3, factor: 2) }
        #expect(image.width == 2 && image.height == 1)
        #expect(image.pixels == [6, 65535])
    }
}

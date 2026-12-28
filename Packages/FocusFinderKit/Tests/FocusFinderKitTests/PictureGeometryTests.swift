// Packages/FocusFinderKit/Tests/FocusFinderKitTests/PictureGeometryTests.swift
//
// Purpose:
//   Tests of where the picture is shown in the window and what a click on it hits.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Testing

/// The picture in the window.
@Suite struct PictureGeometryTests {
    /// The picture's size.
    private let picture = Vector2(x: 1920, y: 1080)

    /// A click on a shown star hits that star, however the picture is flipped and whatever the window's shape.
    @Test(
        arguments: [(false, false), (true, false), (false, true), (true, true)],
        [(800.0, 600.0), (300, 900), (1920, 1080)])
    func clickHitsStar(flips: (Bool, Bool), window: (Double, Double)) throws {
        let geometry = PictureGeometry(
            picture: picture, view: Vector2(x: window.0, y: window.1), flipsHorizontally: flips.0,
            flipsVertically: flips.1)
        let star = Vector2(x: 412.3, y: 877.6)
        let hit = try #require(geometry.picturePoint(at: geometry.viewPoint(of: star)))
        #expect((hit - star).length < 1e-6)
    }

    /// The picture is fitted into the window's middle, and its corners are where they should be.
    @Test func fitsPicture() {
        let geometry = PictureGeometry(
            picture: picture, view: Vector2(x: 960, y: 740), flipsHorizontally: false, flipsVertically: false)
        #expect(geometry.scale == 0.5 && geometry.origin == Vector2(x: 0, y: 100))
        // The middle of the first pixel, a quarter of a point from the corner.
        #expect(geometry.viewPoint(of: .zero) == Vector2(x: 0.25, y: 100.25))
        let mirrored = PictureGeometry(
            picture: picture, view: Vector2(x: 960, y: 740), flipsHorizontally: true, flipsVertically: false)
        #expect(mirrored.viewPoint(of: .zero) == Vector2(x: 959.75, y: 100.25))
    }

    /// The center of the picture is shown in the middle of the window, also when flipped.
    @Test func keepsCenter() {
        let geometry = PictureGeometry(
            picture: picture, view: Vector2(x: 700, y: 500), flipsHorizontally: true, flipsVertically: true)
        let center = geometry.viewPoint(of: Vector2(x: 959.5, y: 539.5))
        #expect((center - Vector2(x: 350, y: 250)).length < 1e-9)
    }

    /// Zooming enlarges the picture around its center, and clicks still hit the star that is shown there.
    @Test(arguments: [1.0, 2, 4, 8]) func zooms(zoom: Double) throws {
        let geometry = PictureGeometry(
            picture: picture, view: Vector2(x: 960, y: 740), flipsHorizontally: true, flipsVertically: false,
            zoom: zoom)
        #expect(geometry.scale == 0.5 * zoom)
        let center = geometry.viewPoint(of: Vector2(x: 959.5, y: 539.5))
        #expect((center - Vector2(x: 480, y: 370)).length < 1e-9)
        // Mirrored: a star 40 pixels to the right of the center is shown to the left of it.
        let star = Vector2(x: 999.5, y: 549.5)
        let shown = geometry.viewPoint(of: star)
        #expect((shown - Vector2(x: 480 - 20 * zoom, y: 370 + 5 * zoom)).length < 1e-9)
        #expect((try #require(geometry.picturePoint(at: shown)) - star).length < 1e-6)
    }

    /// A click beside the picture hits nothing, and neither does one in a window without size.
    @Test func ignoresClicksOutside() {
        let geometry = PictureGeometry(
            picture: picture, view: Vector2(x: 960, y: 740), flipsHorizontally: false, flipsVertically: false)
        #expect(geometry.picturePoint(at: Vector2(x: 400, y: 50)) == nil)
        #expect(geometry.picturePoint(at: Vector2(x: 400, y: 700)) == nil)
        let empty = PictureGeometry(picture: picture, view: .zero, flipsHorizontally: false, flipsVertically: false)
        #expect(empty.picturePoint(at: .zero) == nil)
    }
}

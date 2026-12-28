// Packages/FocusFinderKit/Tests/FocusFinderKitTests/StarWatcherTests.swift
//
// Purpose:
//   Tests of following and measuring one star from picture to picture.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Simulation
import Telescope
import Testing

/// Following a star.
@Suite struct StarWatcherTests {
    /// The chosen star is measured, not the brighter one beside it, also when both drift because nothing tracks them.
    @Test func staysWithChosenStar() async throws {
        let test = try await TestTelescope { setup in
            setup.stars = [
                .init(position: Vector2(x: 150, y: 180), brightness: 200_000),
                .init(position: Vector2(x: 210, y: 180), brightness: 2_000_000),
            ]
            setup.drift = Vector2(x: 8, y: -5)
        }
        let star = try #require(try await test.stars().last)
        await test.watcher.follow(star, exposure: Exposure(seconds: 0.2, gain: 200))
        let start = test.clock.now
        for _ in 0..<5 { _ = try await test.watcher.size(frames: 4) }
        let position = try #require(await test.watcher.position)
        let expected = star.position + Vector2(x: 8, y: -5) * (test.clock.now - start)
        #expect((position - expected).length < 5)
    }

    /// A star that looks much brighter because of a longer exposure is still the same star.
    @Test func recognizesStarAfterExposureChange() async throws {
        let test = try await TestTelescope()
        try await test.followStar()
        try await test.telescope.camera.setExposure(seconds: 1, gain: 200)
        #expect(try await test.watcher.size(frames: 3) < 4)
    }

    /// A star that drifts out of the picture is reported as lost.
    @Test func reportsLostStar() async throws {
        let test = try await TestTelescope { $0.drift = Vector2(x: 60, y: 0) }
        try await test.followStar()
        await #expect(throws: TelescopeError.starLost) { _ = try await test.watcher.size(frames: 200) }
    }
}

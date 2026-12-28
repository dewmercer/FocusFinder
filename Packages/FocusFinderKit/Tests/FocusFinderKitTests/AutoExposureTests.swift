// Packages/FocusFinderKit/Tests/FocusFinderKitTests/AutoExposureTests.swift
//
// Purpose:
//   Tests of choosing the exposure time.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Testing

/// Choosing the exposure time.
@Suite struct AutoExposureTests {
    /// The exposure times allowed here, in seconds.
    private let range = 0.0001...1.0

    /// Shows pictures of a star until the exposure time stays the same.
    /// - Parameters:
    ///   - auto: What chooses the time.
    ///   - seconds: The time at the start; the chosen one afterwards.
    ///   - rate: How bright the star gets in a second, as a fraction of the brightest possible; nil without a star.
    ///   - sky: How bright the sky gets in a second.
    /// - Returns: How many pictures it took.
    private func settle(
        _ auto: inout AutoExposure, _ seconds: inout Double, rate: Double?, sky: Double = 0.01
    ) -> Int {
        var unchanged = 0
        var pictures = 0
        while unchanged < 10, pictures < 200 {
            pictures += 1
            let next = auto.seconds(
                after: Exposure(seconds: seconds, gain: 200), star: rate.map { min($0 * seconds, 1) },
                sky: min(sky * seconds, 1), range: range)
            unchanged = next == nil ? unchanged + 1 : 0
            if let next { seconds = next }
        }
        return pictures - unchanged
    }

    /// From far too bright and far too dim, it soon finds a time that makes the star bright but not overexposed.
    @Test(arguments: [0.0002, 0.02, 1.0], [0.8, 20, 1000])
    func findsExposure(start: Double, rate: Double) {
        var auto = AutoExposure()
        var seconds = start
        let pictures = settle(&auto, &seconds, rate: rate)
        #expect((0.3...0.75).contains(rate * seconds), "\(seconds) s")
        #expect(pictures <= 30 && auto.limit == nil)
    }

    /// A star too bright for the shortest time, or too dim for the longest, is reported.
    @Test func reportsLimits() {
        var auto = AutoExposure()
        var seconds = 0.2
        _ = settle(&auto, &seconds, rate: 50_000)
        #expect(seconds == range.lowerBound && auto.limit == .tooBright)
        _ = settle(&auto, &seconds, rate: 0.05)
        #expect(seconds == range.upperBound && auto.limit == .tooDim)
        _ = settle(&auto, &seconds, rate: 2)
        #expect(auto.limit == nil)
    }

    /// Without a star it looks longer, but not until the sky is bright; an overexposed sky makes it look shorter.
    @Test func looksForStars() {
        var auto = AutoExposure()
        var seconds = 0.001
        _ = settle(&auto, &seconds, rate: nil, sky: 0.01)
        #expect(seconds == range.upperBound)
        seconds = 0.001
        _ = settle(&auto, &seconds, rate: nil, sky: 5)
        #expect((0.1...0.75).contains(5 * seconds))
        seconds = 1
        _ = settle(&auto, &seconds, rate: nil, sky: 5)
        #expect((0.1...0.75).contains(5 * seconds))
    }

    /// A twinkling star that flares up now and then doesn't change the exposure.
    @Test func ignoresFlares() {
        var auto = AutoExposure()
        for peak in [0.5, 1, 0.45, 0.6, 1, 0.5, 0.1, 0.5, 0.6] {
            #expect(
                auto.seconds(after: Exposure(seconds: 0.1, gain: 0), star: peak, sky: 0.01, range: range) == nil)
        }
    }

    /// Pictures from before a change of the exposure don't count for the next one.
    @Test func forgetsOldPictures() {
        var auto = AutoExposure()
        for _ in 0..<2 {
            _ = auto.seconds(after: Exposure(seconds: 0.1, gain: 300), star: 1, sky: 0.01, range: range)
        }
        let first = auto.seconds(after: Exposure(seconds: 0.1, gain: 0), star: 0.1, sky: 0.01, range: range)
        #expect(first == nil)
        _ = auto.seconds(after: Exposure(seconds: 0.1, gain: 0), star: 0.1, sky: 0.01, range: range)
        let third = auto.seconds(after: Exposure(seconds: 0.1, gain: 0), star: 0.1, sky: 0.01, range: range)
        #expect((third ?? 0) > 0.3)
    }
}

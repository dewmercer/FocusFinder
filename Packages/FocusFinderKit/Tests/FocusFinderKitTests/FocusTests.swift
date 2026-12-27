// Packages/FocusFinderKit/Tests/FocusFinderKitTests/FocusTests.swift
//
// Purpose:
//   Tests of finding the best focus from star sizes, with a motor and by hand.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import Testing

/// The size of a star some way from focus.
/// - Parameters:
///   - distance: The distance from best focus, in any unit.
///   - slope: How fast the star grows far from focus, in pixels per unit.
///   - sharpest: The size in focus, in pixels.
/// - Returns: The half-flux radius in pixels.
private func size(at distance: Double, slope: Double, sharpest: Double = 4) -> Double {
    (sharpest * sharpest + slope * slope * distance * distance).squareRoot()
}

/// Finding the sharpest position of a focus motor.
@Suite struct FocusCurveTests {
    /// The sharpest position is found among noisy sizes.
    @Test func findsBestPosition() throws {
        var curve = FocusCurve()
        for (index, position) in stride(from: 19000.0, through: 21000, by: 200).enumerated() {
            let noise = index.isMultiple(of: 2) ? 1.05 : 0.95
            curve.add(position: position, size: size(at: position - 20130, slope: 0.03) * noise)
        }
        let best = try #require(curve.best)
        #expect(abs(best.position - 20130) < 40)
        #expect(best.size < 8)
    }

    /// Sizes that only shrink or only grow don't show where the best focus is.
    @Test func needsBothSides() {
        var curve = FocusCurve()
        for position in stride(from: 1000.0, through: 2000, by: 200) {
            curve.add(position: position, size: size(at: position - 3000, slope: 0.03))
        }
        #expect(curve.best == nil && !curve.hasPassedBest)
    }

    /// Best focus counts as passed only after the star has clearly grown again, three times.
    @Test func noticesPassingBest() {
        var curve = FocusCurve()
        var passed: [Bool] = []
        for position in stride(from: 0.0, through: 1000, by: 100) {
            curve.add(position: position, size: size(at: position - 500, slope: 0.03))
            passed.append(curve.hasPassedBest)
        }
        // The first clearly larger size is at 600; the third is at 800.
        #expect(passed == [false, false, false, false, false, false, false, false, true, true, true])
    }

    /// One bad measurement on the way doesn't count as passing the best focus.
    @Test func ignoresOneOutlier() {
        var curve = FocusCurve()
        for (position, size) in [(0.0, 30.0), (100, 25), (200, 40), (300, 15), (400, 10)] {
            curve.add(position: position, size: size)
        }
        #expect(!curve.hasPassedBest)
    }
}

/// Guiding the user's hand on the focus knob.
@Suite struct KnobGuideTests {
    /// How fast the star grows, in pixels for each turn.
    private let slope = 60.0

    /// Shows the guide the star while the knob turns and for a moment afterwards.
    /// - Parameters:
    ///   - guide: The guide.
    ///   - from: Where the knob starts, in turns clockwise from best focus.
    ///   - to: Where it stops.
    ///   - slope: How fast the star grows, or nil for the usual.
    private func turn(_ guide: inout KnobGuide, from: Double, to: Double, slope: Double? = nil) {
        for step in 0...40 {
            guide.observe(size: size(at: from + (to - from) * Double(step) / 40, slope: slope ?? self.slope))
        }
        for _ in 0..<5 { guide.observe(size: size(at: to, slope: slope ?? self.slope)) }
    }

    /// The advice's direction and number of turns.
    /// - Parameter guide: The guide.
    /// - Returns: The turns, positive for clockwise; nil when the advice is something else.
    private func turns(_ guide: KnobGuide) -> Double? {
        guard case .turn(let turns, let direction) = guide.advice else { return nil }
        return direction == .clockwise ? turns : -turns
    }

    /// The guide first asks for a small turn, because a blurred star doesn't show which side it is on.
    @Test func startsWithTrialTurn() {
        var guide = KnobGuide(sizePerTurn: nil)
        guide.observe(size: 30)
        #expect(guide.advice == .trialTurn(0.125, .clockwise))
    }

    /// When the trial makes the star smaller, the way on is the same.
    @Test func continuesWhenSharper() throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: -1, to: -0.875)
        guide.trialDone()
        #expect(abs(try #require(turns(guide)) - 0.875) < 0.08)
    }

    /// When the trial makes the star larger, the way is back.
    @Test func reversesWhenBlurrier() throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: 0.5, to: 0.625)
        guide.trialDone()
        #expect(abs(try #require(turns(guide)) + 0.625) < 0.08)
    }

    /// The size before the trial is no proof that the best focus was passed: the way is still back afterwards.
    @Test(arguments: [0.0, 0.05, 0.15, 0.3])
    func keepsWayBackAfterGrowingTrial(start: Double) throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: start, to: start + 0.25, slope: 20)
        guide.trialDone()
        #expect(try #require(turns(guide)) < 0)
        turn(&guide, from: start + 0.25, to: start + 0.25, slope: 20)
        #expect(try #require(turns(guide)) < 0)
    }

    /// Following the advice in its direction, but not exactly, leads to the best focus from either side, however
    /// fast the star grows, and "in focus" isn't said before.
    @Test(arguments: [-0.4, -0.13, -0.02, 0, 0.02, 0.1, 0.4], [20.0, 60, 170])
    func leadsToFocus(start: Double, slope: Double) throws {
        var guide = KnobGuide(sizePerTurn: nil)
        var knob = start
        var isDone = false
        for _ in 0..<60 where !isDone {
            let next: Double
            switch guide.advice {
            case .trialTurn(let turns, _): next = knob + turns
            case .trialTooSmall: next = knob + 0.125
            case .turn(let turns, let way): next = knob + max(turns * 0.8, 0.01) * (way == .clockwise ? 1 : -1)
            case .inFocus:
                isDone = true
                continue
            }
            turn(&guide, from: knob, to: next, slope: slope)
            knob = next
            switch guide.advice {
            case .trialTurn, .trialTooSmall: guide.trialDone()
            default: break
            }
        }
        #expect(isDone && size(at: knob, slope: slope) < 1.15 * size(at: 0, slope: slope))
    }

    /// When the trial goes through focus, the way is back by what was too much.
    @Test func returnsAfterPassingFocusInTrial() throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: -0.05, to: 0.075, slope: 120)
        guide.trialDone()
        #expect(abs(try #require(turns(guide)) + 0.075) < 0.03)
    }

    /// A trial that hardly changes the star says nothing.
    @Test func asksForLargerTrial() {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: -1, to: -0.99)
        guide.trialDone()
        #expect(guide.advice == .trialTooSmall)
    }

    /// The remaining turns count down while the user turns, and "in focus" appears only after the star has been
    /// at its smallest, grown, and come back.
    @Test func reachesFocusOnlyAfterPassingIt() throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: -1, to: -0.875)
        guide.trialDone()
        turn(&guide, from: -0.875, to: -0.3)
        #expect(abs(try #require(turns(guide)) - 0.3) < 0.05)
        turn(&guide, from: -0.3, to: 0)
        #expect(guide.advice != .inFocus)
        turn(&guide, from: 0, to: 0.12)
        #expect(try #require(turns(guide)) < 0)
        turn(&guide, from: 0.12, to: 0)
        #expect(guide.advice == .inFocus)
        turn(&guide, from: 0, to: -0.3)
        #expect(guide.advice != .inFocus)
    }

    /// When a star turns out even smaller than what was taken for the best focus, "in focus" is withdrawn.
    @Test func withdrawsWrongBest() throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: -1, to: -0.875)
        guide.trialDone()
        // Most of the way, then back a little: that looks like having passed the best focus.
        turn(&guide, from: -0.875, to: -0.2)
        turn(&guide, from: -0.2, to: -0.35)
        for position in stride(from: -0.35, through: -0.1, by: 0.005) {
            guide.observe(size: size(at: position, slope: slope))
        }
        #expect(guide.advice != .inFocus)
    }

    /// Turning the wrong way after the trial isn't mistaken for passing the best focus.
    @Test func noticesTurningAway() throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: -1, to: -0.875)
        guide.trialDone()
        turn(&guide, from: -0.875, to: -1.25)
        #expect(abs(try #require(turns(guide)) - 1.25) < 0.1)
    }

    /// The size change for each turn is learned, so that the next time a smaller trial is enough.
    @Test func learnsSizePerTurn() throws {
        var guide = KnobGuide(sizePerTurn: nil)
        turn(&guide, from: -1, to: -0.875)
        guide.trialDone()
        let learned = try #require(guide.sizePerTurn)
        #expect(abs(learned - slope) < 0.1 * slope)
        #expect(KnobGuide(sizePerTurn: learned).advice == .trialTurn(0.0625, .clockwise))
    }
}

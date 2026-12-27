// Packages/FocusFinderKit/Sources/FocusCore/KnobGuide.swift
//
// Purpose:
//   Tells the user which way and how far to turn the focus knob.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// Guides the user's hand to the best focus.
///
/// A blurred star looks the same on both sides of focus, so the guide first asks for a small trial turn and sees
/// what it does to the star. It says that the star is in focus only after it has seen the star at its smallest,
/// growing again and coming back.
public struct KnobGuide: Sendable {
    /// Which way to turn the knob, seen from behind the telescope.
    public enum Turn: Sendable, Equatable {
        /// To the right.
        case clockwise
        /// To the left.
        case counterclockwise

        /// The other way.
        public var opposite: Turn { self == .clockwise ? .counterclockwise : .clockwise }
    }

    /// What the user should do next.
    public enum Advice: Sendable, Equatable {
        /// Turn the knob by this many turns and say when it is done.
        case trialTurn(Double, Turn)
        /// The trial hardly changed the star: do the same turn again and say when it is done.
        case trialTooSmall
        /// Turn the knob; the number of turns is an estimate that is updated all the time.
        case turn(Double, Turn)
        /// Leave the knob alone.
        case inFocus
    }

    /// The first trial turn, before anything is known about the telescope, in turns.
    private static let firstTrial = 0.125
    /// The trial turn when it only has to show the direction, in turns.
    private static let shortTrial = 0.0625
    /// The least change of size that shows a direction, as a fraction.
    private static let clearChange = 0.05
    /// Sizes up to this many times the best count as in focus.
    private static let sharpEnough = 1.10
    /// Sizes from this many times the smallest count as clearly larger.
    private static let blurredAgain = 1.15
    /// A size below this many times the best shows that the best wasn't the best yet.
    private static let sharperThanBest = 0.9
    /// Any telescope's stars are close to focus when they are smaller than this, in pixels.
    private static let surelyClose = 6.0
    /// A star also counts as close to focus when it is this many turns away from it.
    private static let closeTurns = 0.3
    /// Growing to this many times its size, and for this many pictures, shows that the advice was wrong.
    private static let wrongWay = (growth: 2.0, pictures: 15)
    /// How many of the latest sizes are combined, to even out the flicker of the air.
    private static let window = 5

    /// What the trial turn showed.
    private struct Trial {
        /// The star's size before and after it, in pixels.
        let before: Double, after: Double
        /// Whether the star was clearly smaller in between.
        let wentThroughFocus: Bool
        /// How far the knob was turned.
        let turns: Double

        /// Whether the trial went away from the focus.
        var grew: Bool { after > before }

        /// How much the star grows for each turn.
        /// - Parameter best: The star's size in focus, or 0 when it isn't known, which gives too low a value for a
        ///   trial close to the focus.
        /// - Returns: The growth in pixels for each turn.
        func sizePerTurn(best: Double) -> Double {
            let start = KnobGuide.blur(before, best: best)
            let end = KnobGuide.blur(after, best: best)
            return (wentThroughFocus ? start + end : abs(end - start)) / turns
        }
    }

    /// How much a star grows for each turn away from focus, in pixels; nil until it is learned.
    public private(set) var sizePerTurn: Double?
    /// What the user should do now.
    public private(set) var advice: Advice

    /// The turns made in the trial so far, all clockwise.
    private var trialTurns: Double
    /// The latest sizes, oldest first.
    private var recent: [Double] = []
    /// The size before the trial.
    private var initial: Double?
    /// What the trial showed; nil until it is done.
    private var trial: Trial?
    /// The way to the best focus, once the trial has shown it.
    private var way = Turn.clockwise
    /// The smallest size since the trial began or, after it, since the way last changed.
    private var smallest = Double.infinity
    /// The size when the way last changed, and the number of pictures since then.
    private var turning = (size: 0.0, pictures: 0)
    /// The size in focus; nil until the star has been seen on both sides of it.
    private var best: Double?
    /// Whether the star was in focus at the last look.
    private var isSharp = false

    /// A guide at the start of focusing.
    /// - Parameter sizePerTurn: What an earlier guide learned, or nil. Valid range: above 0.
    public init(sizePerTurn: Double?) {
        self.sizePerTurn = sizePerTurn
        trialTurns = sizePerTurn == nil ? Self.firstTrial : Self.shortTrial
        advice = .trialTurn(trialTurns, .clockwise)
    }

    /// Takes the star's size in a new picture.
    /// - Parameter size: The half-flux radius in pixels. Valid range: above 0.
    public mutating func observe(size: Double) {
        recent.append(size)
        if recent.count > Self.window { recent.removeFirst() }
        let size = current
        if initial == nil { initial = size }
        smallest = min(smallest, size)
        turning.pictures += 1
        if let trial { update(size, after: trial) }
    }

    /// Learns from the trial turn that the user has just finished.
    public mutating func trialDone() {
        guard let initial, trial == nil else { return }
        let size = current
        // In the middle of the trial the star was clearly smaller than at both ends.
        let wentThroughFocus = smallest * Self.blurredAgain < min(initial, size)
        guard wentThroughFocus || abs(size - initial) > Self.clearChange * initial else {
            advice = .trialTooSmall
            trialTurns += sizePerTurn == nil ? Self.firstTrial : Self.shortTrial
            return
        }
        let trial = Trial(before: initial, after: size, wentThroughFocus: wentThroughFocus, turns: trialTurns)
        self.trial = trial
        if wentThroughFocus { best = smallest }
        sizePerTurn = max(sizePerTurn ?? 0, trial.sizePerTurn(best: best ?? 0))
        go(wentThroughFocus || trial.grew ? .counterclockwise : .clockwise, from: size)
        update(size, after: trial)
    }

    /// The middle one of the latest sizes.
    private var current: Double { recent.sorted()[recent.count / 2] }

    /// The part of a star's size that comes from being out of focus.
    /// - Parameters:
    ///   - size: The size in pixels. Valid range: above 0.
    ///   - best: The size in focus, or 0 when it isn't known.
    /// - Returns: The blur in pixels, 0 in focus.
    private static func blur(_ size: Double, best: Double) -> Double {
        max(size * size - best * best, 0).squareRoot()
    }

    /// Changes the way that the user is told to turn.
    /// - Parameters:
    ///   - way: The new way.
    ///   - size: The star's size now, in pixels.
    private mutating func go(_ way: Turn, from size: Double) {
        self.way = way
        smallest = size
        turning = (size, 0)
    }

    /// Works out the advice after the trial.
    /// - Parameters:
    ///   - size: The star's size now, in pixels.
    ///   - trial: What the trial showed.
    private mutating func update(_ size: Double, after trial: Trial) {
        if let best {
            if size < Self.sharperThanBest * best {
                // The star is still getting smaller, so what looked like the best focus was the user's hand going
                // back and forth.
                self.best = nil
                isSharp = false
                go(way, from: size)
            } else if size <= Self.sharpEnough * best {
                isSharp = true
            } else if isSharp, size > Self.blurredAgain * best {
                isSharp = false
                go(way.opposite, from: size)
            } else if !isSharp, size > Self.wrongWay.growth * turning.size, turning.pictures >= Self.wrongWay.pictures {
                go(way.opposite, from: size)
            }
        } else if size > Self.blurredAgain * smallest, wasClose(after: trial) {
            best = smallest
            go(way.opposite, from: size)
        }
        if let best { sizePerTurn = trial.sizePerTurn(best: min(best, trial.before, trial.after)) }
        guard let sizePerTurn else { return }
        advice = isSharp ? .inFocus : .turn(Self.blur(size, best: best ?? 0) / sizePerTurn, way)
    }

    /// Whether the smallest star since the trial can have been in focus. If not, it grows again because the user
    /// turned the wrong way.
    /// - Parameter trial: What the trial showed.
    /// - Returns: Whether the star was close to focus.
    private func wasClose(after trial: Trial) -> Bool {
        // The focus lies beyond the place where a trial began that made the star larger.
        if trial.grew, smallest > Self.sharpEnough * trial.before { return false }
        return smallest < Self.surelyClose || smallest < 0.6 * min(trial.before, trial.after)
            || smallest < Self.closeTurns * (sizePerTurn ?? 0)
    }
}

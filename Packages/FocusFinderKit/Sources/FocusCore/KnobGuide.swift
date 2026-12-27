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
    private static let firstTrial = 0.25
    /// The trial turn when it only has to show the direction, in turns.
    private static let shortTrial = 0.125
    /// The least change of size that shows a direction, as a fraction.
    private static let clearChange = 0.05
    /// Sizes up to this many times the smallest count as in focus.
    private static let sharpEnough = 1.10
    /// Sizes from this many times the smallest count as out of focus again.
    private static let blurredAgain = 1.15
    /// How many of the latest sizes are combined, to even out the flicker of the air.
    private static let window = 5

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
    /// The smallest size seen.
    private var smallest = Double.infinity
    /// The size at the end of the trial; nil during the trial.
    private var sizeAfterTrial: Double?
    /// The way to the best focus, once the trial has shown it.
    private var way = Turn.clockwise
    /// Whether `smallest` is known to be the best focus.
    private var hasSeenBest = false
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
        if sizeAfterTrial != nil { update(size) }
    }

    /// Learns from the trial turn that the user has just finished.
    public mutating func trialDone() {
        guard let initial, sizeAfterTrial == nil else { return }
        let size = current
        // In the middle of the trial the star was clearly smaller than at both ends.
        let wentThroughFocus = smallest * Self.blurredAgain < min(initial, size)
        guard wentThroughFocus || abs(size - initial) > Self.clearChange * initial else {
            advice = .trialTooSmall
            trialTurns += sizePerTurn == nil ? Self.firstTrial : Self.shortTrial
            return
        }
        hasSeenBest = wentThroughFocus
        way = wentThroughFocus || size > initial ? .counterclockwise : .clockwise
        if sizePerTurn == nil {
            let change = wentThroughFocus ? blur(initial) + blur(size) : abs(size - initial)
            sizePerTurn = change / trialTurns
        }
        sizeAfterTrial = size
        update(size)
    }

    /// The middle one of the latest sizes.
    private var current: Double { recent.sorted()[recent.count / 2] }

    /// The part of a star's size that comes from being out of focus.
    /// - Parameter size: The size in pixels. Valid range: above 0.
    /// - Returns: The blur in pixels, 0 in focus.
    private func blur(_ size: Double) -> Double {
        hasSeenBest || sizeAfterTrial == nil ? max(size * size - smallest * smallest, 0).squareRoot() : size
    }

    /// Works out the advice after the trial.
    /// - Parameter size: The star's size now, in pixels.
    private mutating func update(_ size: Double) {
        guard let sizeAfterTrial, let sizePerTurn else { return }
        if !hasSeenBest {
            // The star has grown again. That means it passed the best focus only if it had come close to it;
            // otherwise the knob went the wrong way.
            let cameClose = smallest < 0.6 * sizeAfterTrial || smallest < 0.15 * sizePerTurn
            if cameClose, size > Self.blurredAgain * smallest {
                hasSeenBest = true
                way = way.opposite
            }
        } else if size <= Self.sharpEnough * smallest {
            isSharp = true
        } else if isSharp, size > Self.blurredAgain * smallest {
            isSharp = false
            way = way.opposite
        }
        advice = isSharp ? .inFocus : .turn(blur(size) / sizePerTurn, way)
    }
}

// Packages/FocusFinderKit/Sources/Simulation/SimulatedTelescope.swift
//
// Purpose:
//   A telescope that exists only in the computer: its gears, focus and drift.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import HandControl
import Synchronization

/// A simulated mount, focus motor and camera. It answers the same bytes as a real hand control, so that everything
/// but the USB cable is used as with a real telescope.
public final class SimulatedTelescope: Sendable {
    /// A star in the sky.
    public struct SkyStar: Sendable {
        /// Where it is in the picture at the start, in pixels.
        public var position: Vector2
        /// All its light at the usual exposure: the sum of its pixels.
        public var brightness: Double

        /// A star.
        /// - Parameters:
        ///   - position: Where it is in the picture at the start, in pixels.
        ///   - brightness: The sum of its pixels at the usual exposure. Valid range: above 0.
        public init(position: Vector2, brightness: Double) {
            self.position = position
            self.brightness = brightness
        }
    }

    /// The focuser.
    public struct Focus: Sendable {
        /// Where it is at the start.
        public var position: Double
        /// Where the stars are sharpest.
        public var best: Double
        /// How far the motor may go, or nil when it hasn't been calibrated.
        public var limits: ClosedRange<Int>?
        /// Whether there is a focus motor; without one only the knob moves the focus.
        public var hasMotor: Bool
        /// How far the motor turns after a change of direction before the focus follows.
        public var backlash: Double
        /// How much the outer radius of a star's ring grows for each step away from focus, in pixels.
        public var blurPerStep: Double

        /// A focuser.
        /// - Parameters:
        ///   - position: Where it is at the start.
        ///   - best: Where the stars are sharpest.
        ///   - limits: How far the motor may go, or nil when it hasn't been calibrated.
        ///   - hasMotor: Whether there is a focus motor.
        ///   - backlash: How far the motor turns before the focus follows. Valid range: 0 or more.
        ///   - blurPerStep: How much the radius of a star's ring grows for each step, in pixels. Valid range: above 0.
        ///     The default is about right for a C8 at f/10 with pixels of 4 µm: a turn of 1000 steps moves the mirror
        ///     by 0.75 mm and the focus 26 times as far.
        public init(
            position: Double = 20000, best: Double = 20000, limits: ClosedRange<Int>? = nil, hasMotor: Bool = true,
            backlash: Double = 0, blurPerStep: Double = 0.24
        ) {
            self.position = position
            self.best = best
            self.limits = limits
            self.hasMotor = hasMotor
            self.backlash = backlash
            self.blurPerStep = blurPerStep
        }
    }

    /// Everything that can be chosen about the telescope.
    public struct Setup: Sendable {
        /// The picture's width in pixels.
        public var width: Int
        /// The picture's height in pixels.
        public var height: Int
        /// The stars.
        public var stars: [SkyStar]
        /// How far the stars move for each arcsecond of positive motion, in pixels.
        public var response: PerAxis<Vector2>
        /// The backlash in arcseconds.
        public var backlash: PerAxis<Double>
        /// How fast the motors really are, as a multiple of the speed they should have.
        public var speed: PerAxis<Double>
        /// How fast the stars drift, in pixels per second.
        public var drift: Vector2
        /// The focuser.
        public var focus: Focus
        /// The noise of the picture, as a standard deviation.
        public var noise: Double

        /// A telescope's properties.
        /// - Parameters:
        ///   - width: The picture's width in pixels. Valid range: 16 or more.
        ///   - height: The picture's height in pixels. Valid range: 16 or more.
        ///   - stars: The stars.
        ///   - response: How far the stars move for each arcsecond of positive motion, in pixels.
        ///   - backlash: The backlash in arcseconds. Valid range: 0 or more.
        ///   - speed: How fast the motors really are, as a multiple. Valid range: above 0.
        ///   - drift: How fast the stars drift, in pixels per second.
        ///   - focus: The focuser.
        ///   - noise: The noise of the picture. Valid range: 0 or more.
        public init(
            width: Int, height: Int, stars: [SkyStar], response: PerAxis<Vector2>, backlash: PerAxis<Double>,
            speed: PerAxis<Double> = PerAxis(azimuth: 1, altitude: 1), drift: Vector2 = .zero,
            focus: Focus = Focus(hasMotor: false), noise: Double
        ) {
            self.width = width
            self.height = height
            self.stars = stars
            self.response = response
            self.backlash = backlash
            self.speed = speed
            self.drift = drift
            self.focus = focus
            self.noise = noise
        }
    }

    /// Something driven through gears with play: it follows its motor only once the slack is used up.
    private struct Gear {
        /// Where the motor is.
        var motor = 0.0
        /// Where the driven part is; from 0 to `play` behind the motor.
        var output = 0.0
        /// The play between them.
        let play: Double

        /// Turns the motor.
        /// - Parameter distance: How far; negative for the negative direction.
        mutating func turn(_ distance: Double) {
            motor += distance
            output = min(max(output, motor - play), motor)
        }
    }

    /// What changes over time.
    private struct State {
        /// When the rest of the state was last brought up to date.
        var time: Double
        /// When the telescope was started.
        let start: Double
        /// Both axes, in arcseconds.
        var axes: PerAxis<Gear>
        /// The speed of both motors in arcseconds per second; 0 when they stand still.
        var speeds = PerAxis(azimuth: 0.0, altitude: 0.0)
        /// The focus motor and the focus it drives.
        var focus: Gear
        /// How far the user has turned the focus by hand.
        var knob = 0.0
        /// Where the focus motor is going.
        var focusTarget: Double
        /// Whether the hand control's cable is plugged in.
        var isPluggedIn = true
        /// Whether the camera is on.
        var cameraIsOn = false
        /// The camera's exposure time in seconds.
        var exposure = SimulatedCamera.usualExposure
        /// The camera's gain.
        var gain = SimulatedCamera.usualGain
    }

    /// The speed of the focus motor, in positions per second.
    private static let focusSpeed = 1000.0
    /// How far the focus moves for a turn of the knob.
    private static let focusPerTurn = 1000.0

    /// The telescope's properties.
    let setup: Setup
    /// The clock that it moves by.
    let clock: any TelescopeClock
    /// What changes over time.
    private let state: Mutex<State>

    /// The simulated hand control's end of the USB cable.
    public var transport: any SerialTransport { SimulatedTransport(telescope: self) }
    /// The simulated camera.
    public var camera: any Camera { SimulatedCamera(telescope: self) }

    /// Starts a telescope.
    /// - Parameters:
    ///   - setup: Its properties.
    ///   - clock: The clock that it moves by.
    public init(_ setup: Setup, clock: any TelescopeClock) {
        self.setup = setup
        self.clock = clock
        var focus = Gear(play: setup.focus.backlash)
        focus.motor = setup.focus.position
        focus.output = setup.focus.position
        let now = clock.now
        state = Mutex(
            State(
                time: now, start: now,
                axes: PerAxis(
                    azimuth: Gear(play: setup.backlash.azimuth), altitude: Gear(play: setup.backlash.altitude)),
                focus: focus, focusTarget: setup.focus.position))
    }

    /// Whether any motor is running.
    public var isMoving: Bool {
        withState { $0.speeds != PerAxis(azimuth: 0, altitude: 0) || $0.focus.motor != $0.focusTarget }
    }

    /// How far the focus is from its best; negative below it.
    public var defocus: Double { view().defocus }

    /// Turns the focus knob by hand.
    /// - Parameter turns: How far; positive for clockwise.
    public func turnKnob(_ turns: Double) { withState { $0.knob += turns * Self.focusPerTurn } }

    /// Pulls the hand control's cable. The motors go on turning, as they would.
    public func unplug() { withState { $0.isPluggedIn = false } }

    /// Whether the hand control's cable is plugged in.
    var isPluggedIn: Bool { withState { $0.isPluggedIn } }

    /// Sets the speed of an axis.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - speed: The speed in arcseconds per second; negative for the negative direction.
    func setSpeed(_ axis: Axis, _ speed: Double) { withState { $0.speeds[axis] = speed * setup.speed[axis] } }

    /// Where the focus motor is.
    var focusMotor: Double { withState { $0.focus.motor } }

    /// Whether the focus motor has arrived.
    var focusHasArrived: Bool { withState { $0.focus.motor == $0.focusTarget } }

    /// Sends the focus motor to a position, or stops it.
    /// - Parameter position: The position, or nil to stop.
    func moveFocus(to position: Double?) { withState { $0.focusTarget = position ?? $0.focus.motor } }

    /// Turns the camera on or off.
    /// - Parameter isOn: Whether it should be on.
    func setCamera(isOn: Bool) { withState { $0.cameraIsOn = isOn } }

    /// Whether the camera is on.
    var cameraIsOn: Bool { withState { $0.cameraIsOn } }

    /// The camera's exposure time in seconds and its gain.
    var exposure: (seconds: Double, gain: Int) {
        get { withState { ($0.exposure, $0.gain) } }
        set {
            withState {
                $0.exposure = newValue.seconds
                $0.gain = newValue.gain
            }
        }
    }

    /// Where the stars are now and how blurred.
    /// - Returns: How far the stars have moved, and the distance from best focus.
    func view() -> (shift: Vector2, defocus: Double) {
        withState { state in
            let shift =
                setup.response.azimuth * state.axes.azimuth.output
                + setup.response.altitude * state.axes.altitude.output
                + setup.drift * (state.time - state.start)
            return (shift, state.focus.output + state.knob - setup.focus.best)
        }
    }

    /// Brings the state up to date and uses it.
    /// - Parameter body: Gets the state as it is now.
    /// - Returns: What `body` returns.
    private func withState<Result: Sendable>(_ body: @Sendable (inout sending State) -> Result) -> Result {
        let now = clock.now
        return state.withLock { state in
            let elapsed = max(now - state.time, 0)
            state.time = max(now, state.time)
            for axis in Axis.allCases { state.axes[axis].turn(state.speeds[axis] * elapsed) }
            let distance = state.focusTarget - state.focus.motor
            let step = min(abs(distance), Self.focusSpeed * elapsed)
            if step == abs(distance) {
                state.focus.turn(distance)
                state.focus.motor = state.focusTarget
            } else {
                state.focus.turn(distance < 0 ? -step : step)
            }
            return body(&state)
        }
    }
}

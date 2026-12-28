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
        /// Whether the motor refuses to move when it hasn't been calibrated.
        public var refusesUncalibrated = false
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
        /// How fast each of the hand control's rates really is, as a multiple of what the app takes it for; the first
        /// entry is a standstill. The manuals of Celestron's mounts give different speeds for the same rate.
        public var rates = [Double](repeating: 1, count: 10)
        /// How long after a command the motors begin to turn, in seconds. Valid range: 0 or more.
        public var startDelay = 0.0
        /// How long the motors take to reach their speed, in seconds. Valid range: 0 or more.
        public var ramp = 0.0
        /// How far the telescope creeps along while the motors only take up the slack, as a fraction of their way. Valid
        /// range: 0 to 1.
        public var creep = 0.0
        /// Over how long a way of the motors the gears grip more and more firmly at the end of the slack, in arcseconds.
        /// Valid range: 0 or more; at most the backlash.
        public var softness = 0.0
        /// How slowly the telescope settles after the gears have turned: the time in which all but about a third of
        /// the way is made, in seconds. Valid range: 0 or more.
        public var settling = 0.0
        /// How far the air's unrest throws the stars about from picture to picture, as a standard deviation in pixels
        /// along each side. Valid range: 0 or more.
        public var unrest = 0.0
        /// How fast the stars drift, in pixels per second.
        public var drift: Vector2
        /// The focuser.
        public var focus: Focus

        /// How long a motor would have to run at full speed to get as far as it does with its gentle start.
        /// - Parameter time: For how long it has been running, in seconds; negative before it starts.
        /// - Returns: The time in seconds.
        func fullSpeedTime(_ time: Double) -> Double {
            guard time > 0 else { return 0 }
            return time < ramp ? time * time / (2 * ramp) : time - ramp / 2
        }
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

        /// How far soft gears have moved the driven part before they gripped fully.
        var early = 0.0

        /// Where the telescope is when the gears drag it along a little inside the play.
        /// - Parameter creep: How much, as a fraction of the motor's way. Valid range: 0 to 1.
        /// - Returns: The position.
        func position(creep: Double) -> Double { output + early + creep * (motor - output) }

        /// Turns the motor.
        /// - Parameters:
        ///   - distance: How far; negative for the negative direction.
        ///   - softness: Over how long a way the gears grip more and more firmly at the end of the play. Valid range: 0
        ///     or more.
        mutating func turn(_ distance: Double, softness: Double = 0) {
            if softness > 0, distance != 0 {
                // How much of the soft part is behind the motor, before and after.
                let left = distance > 0 ? play - (motor - output) : motor - output
                let before = max(softness - left, 0)
                let after = min(max(softness - left + abs(distance), 0), softness)
                // The speed rises evenly from 0 to the motor's own.
                let way = (after * after - before * before) / (2 * softness)
                early += distance > 0 ? way : -way
            }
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
        /// When each motor begins to turn after the last command, in seconds of the telescope's clock.
        var starts = PerAxis(azimuth: 0.0, altitude: 0.0)
        /// How far the telescope still is behind each axis's gears, in arcseconds.
        var behind = PerAxis(azimuth: 0.0, altitude: 0.0)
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
    func setSpeed(_ axis: Axis, _ speed: Double) {
        withState {
            $0.speeds[axis] = speed * setup.speed[axis]
            $0.starts[axis] = $0.time + setup.startDelay
        }
    }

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
                setup.response.azimuth
                * (state.axes.azimuth.position(creep: setup.creep) - state.behind.azimuth)
                + setup.response.altitude
                * (state.axes.altitude.position(creep: setup.creep) - state.behind.altitude)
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
            for axis in Axis.allCases {
                let running =
                    setup.fullSpeedTime(now - state.starts[axis])
                    - setup.fullSpeedTime(now - elapsed - state.starts[axis])
                let before = state.axes[axis].position(creep: setup.creep)
                state.axes[axis].turn(state.speeds[axis] * running, softness: setup.softness)
                let way =
                    state.behind[axis] + state.axes[axis].position(creep: setup.creep)
                    - before
                state.behind[axis] = setup.settling > 0 ? way * exp(-elapsed / setup.settling) : 0
            }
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

// FocusFinder/AppModel.swift
//
// Purpose:
//   Chooses between the real and the simulated telescope and holds the session with it.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import HandControl
import Observation
import Simulation
import Telescope

/// What the app's windows and menus share.
///
/// Launch arguments for trying the app without hardware: `-simulated YES` starts with the simulated telescope, and
/// `-simulatedFocusMotor NO` leaves out its focus motor, so that focusing by hand can be tried.
@MainActor @Observable final class AppModel {
    /// The defaults key and launch argument for starting with the simulated telescope.
    private static let simulatedKey = "simulated"
    /// The defaults key and launch argument for the simulated focus motor.
    private static let focusMotorKey = "simulatedFocusMotor"
    /// Where the simulation's settings are saved, apart from those of the real telescope.
    private static let simulationSuite = "org.davemercer.FocusFinder.simulation"

    /// The session with the telescope.
    private(set) var session: TelescopeSession
    /// The simulated telescope, or nil when real devices are used.
    private(set) var simulation: SimulatedTelescope?
    /// The USB serial ports found at the last look.
    private(set) var ports: [SerialPortInfo] = []
    /// Whether switching to the other telescope is under way.
    private(set) var isSwitching = false

    /// A model that isn't connected yet.
    init() {
        UserDefaults.standard.register(defaults: [Self.focusMotorKey: true])
        (session, simulation) = Self.makeSession(simulated: UserDefaults.standard.bool(forKey: Self.simulatedKey))
    }

    /// Connects whatever isn't connected.
    func connect() async {
        findPorts()
        await session.connect()
    }

    /// Looks for USB serial ports.
    func findPorts() { ports = PortFinder.ports() }

    /// Switches between the real and the simulated telescope.
    /// - Parameter simulated: Whether to use the simulated one.
    func use(simulated: Bool) async {
        guard !isSwitching, simulated != (simulation != nil) else { return }
        isSwitching = true
        _ = await session.shutDown()
        (session, simulation) = Self.makeSession(simulated: simulated)
        isSwitching = false
        await connect()
    }

    /// Makes a session.
    /// - Parameter simulated: Whether to use the simulated telescope.
    /// - Returns: The session and the simulated telescope, if any.
    private static func makeSession(simulated: Bool) -> (TelescopeSession, SimulatedTelescope?) {
        let clock = SystemClock()
        guard simulated else {
            let equipment = Equipment.usb { VideoCamera(driver: ASICameraDriver(), clock: clock) }
            return (TelescopeSession(equipment: equipment, settings: .standard, clock: clock), nil)
        }
        let telescope = SimulatedTelescope(simulatedSetup, clock: clock)
        let settings = UserDefaults(suiteName: simulationSuite) ?? .standard
        return (TelescopeSession(equipment: .simulated(telescope), settings: settings, clock: clock), telescope)
    }

    /// The simulated telescope: a few stars, slightly turned and mirrored, a little out of focus.
    private static var simulatedSetup: SimulatedTelescope.Setup {
        SimulatedTelescope.Setup(
            width: 960, height: 540,
            stars: [
                .init(position: Vector2(x: 640, y: 180), brightness: 1_200_000),
                .init(position: Vector2(x: 250, y: 330), brightness: 500_000),
                .init(position: Vector2(x: 430, y: 90), brightness: 250_000),
                .init(position: Vector2(x: 790, y: 430), brightness: 350_000),
                .init(position: Vector2(x: 1200, y: 200), brightness: 900_000),
            ],
            response: PerAxis(azimuth: Vector2(x: -0.6, y: 0.1), altitude: Vector2(x: 0.1, y: 0.6)),
            backlash: PerAxis(azimuth: 70, altitude: 40),
            focus: .init(
                position: 20150, best: 20000, limits: 2000...40000,
                hasMotor: UserDefaults.standard.bool(forKey: focusMotorKey), backlash: 80),
            noise: 60)
    }
}

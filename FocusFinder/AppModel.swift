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

/// What the simulated telescope points at.
enum SimulatedSky: String, CaseIterable {
    /// A few stars.
    case stars = "Stars"
    /// The half Moon, of which only the bright rim is in the picture.
    case halfMoon = "Half Moon"
    /// The Sun, of which only the upper rim is in the picture.
    case sun = "Sun"
    /// A planet, entirely in the picture.
    case planet = "Planet"

    /// The disc in the picture, or nil for stars.
    var disc: SkyDisc? {
        switch self {
        case .stars: nil
        case .halfMoon: SkyDisc(center: Vector2(x: -20, y: 290), radius: 700, brightness: 30000, surface: .halfMoon)
        case .sun: SkyDisc(center: Vector2(x: 480, y: 840), radius: 700, brightness: 30000, surface: .sun)
        case .planet: SkyDisc(center: Vector2(x: 480, y: 270), radius: 60, brightness: 30000, surface: .planet)
        }
    }
}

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
    /// What the simulated telescope points at.
    private(set) var sky = SimulatedSky.stars
    /// Whether switching to the other telescope is under way.
    private(set) var isSwitching = false

    /// A model that isn't connected yet.
    init() {
        UserDefaults.standard.register(defaults: [Self.focusMotorKey: true])
        (session, simulation) = Self.makeSession(
            simulated: UserDefaults.standard.bool(forKey: Self.simulatedKey), sky: .stars)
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
        guard simulated != (simulation != nil) else { return }
        await restart(simulated: simulated)
    }

    /// Points the simulated telescope at something else, and has the session focus on stars or discs accordingly.
    /// - Parameter sky: What to point at.
    func show(_ sky: SimulatedSky) async {
        guard !isSwitching, simulation != nil, sky != self.sky else { return }
        self.sky = sky
        await restart(simulated: true)
        session.use(sky == .stars ? .star : .disc)
    }

    /// Ends the session and begins another one.
    /// - Parameter simulated: Whether to use the simulated telescope.
    private func restart(simulated: Bool) async {
        guard !isSwitching else { return }
        isSwitching = true
        _ = await session.shutDown()
        (session, simulation) = Self.makeSession(simulated: simulated, sky: sky)
        isSwitching = false
        await connect()
    }

    /// Makes a session.
    /// - Parameters:
    ///   - simulated: Whether to use the simulated telescope.
    ///   - sky: What the simulated telescope points at.
    /// - Returns: The session and the simulated telescope, if any.
    private static func makeSession(simulated: Bool, sky: SimulatedSky) -> (TelescopeSession, SimulatedTelescope?) {
        let clock = SystemClock()
        guard simulated else {
            let equipment = Equipment.usb { VideoCamera(driver: ASICameraDriver(), clock: clock) }
            return (TelescopeSession(equipment: equipment, settings: .standard, clock: clock), nil)
        }
        let telescope = SimulatedTelescope(simulatedSetup(sky), clock: clock)
        let settings = UserDefaults(suiteName: simulationSuite) ?? .standard
        return (TelescopeSession(equipment: .simulated(telescope), settings: settings, clock: clock), telescope)
    }

    /// The simulated telescope, a little out of focus.
    /// - Parameter sky: What it points at.
    /// - Returns: Its properties.
    private static func simulatedSetup(_ sky: SimulatedSky) -> SimulatedTelescope.Setup {
        SimulatedTelescope.Setup(
            width: 960, height: 540,
            stars: sky != .stars
                ? []
                : [
                    .init(position: Vector2(x: 640, y: 180), brightness: 1_200_000),
                    .init(position: Vector2(x: 250, y: 330), brightness: 500_000),
                    .init(position: Vector2(x: 430, y: 90), brightness: 250_000),
                    .init(position: Vector2(x: 790, y: 430), brightness: 350_000),
                    .init(position: Vector2(x: 1200, y: 200), brightness: 900_000),
                ],
            disc: sky.disc,
            focus: .init(
                position: 20150, best: 20000, limits: 2000...40000,
                hasMotor: UserDefaults.standard.bool(forKey: focusMotorKey), backlash: 80),
            noise: 60)
    }
}

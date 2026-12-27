// Packages/FocusFinderKit/Sources/HandControlCheck/main.swift
//
// Purpose:
//   Command-line tool that checks a real hand control, and moves the telescope a little when asked.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation
import HandControl

/// How far the test move goes: rate 2 is about 60 arcseconds per second.
let testRate = 2
/// How long the test move lasts, in seconds.
let testTime = 0.5

/// Stops the azimuth axis, trying again when the hand control doesn't confirm it.
/// - Parameter control: The hand control.
/// - Returns: Whether the stop was confirmed.
func stops(_ control: HandControl) async -> Bool {
    for _ in 0..<3 where (try? await control.stop(.azimuth)) != nil { return true }
    return false
}

/// Checks the hand control and prints what it finds.
/// - Parameters:
///   - path: The port to use, or nil for the first one that looks like a hand control.
///   - moves: Whether to offer a small move.
/// - Throws: `HandControlError` when there is no hand control or it doesn't answer.
func check(path: String?, moves: Bool) async throws {
    let ports = PortFinder.ports()
    for port in ports { print("Port: \(port.path)\(port.isLikelyHandControl ? " (likely a hand control)" : "")") }
    guard let path = path ?? ports.first(where: \.isLikelyHandControl)?.path else { throw HandControlError.notFound }

    let control = HandControl(transport: try SerialPort(path: path))
    let info = try await control.connect()
    print("Hand control \(info.version), motors \(info.azimuthMotor) and \(info.altitudeMotor)")
    print("Aligned: \(info.isAligned ? "yes" : "no")")
    if let focuser = try await control.focuser() {
        let limits = focuser.limits.map { "\($0.lowerBound) to \($0.upperBound)" } ?? "none, not calibrated"
        print("Focus motor at \(focuser.position), limits \(limits)")
    } else {
        print("No focus motor")
    }
    if moves {
        print("This turns the telescope right by about half an arcminute. Type yes to go on:")
        if readLine() == "yes" {
            do {
                try await control.move(.azimuth, .positive, rate: testRate)
                try await Task.sleep(for: .seconds(testTime))
            } catch {
                print("The move failed: \(error.localizedDescription)")
            }
            print(
                await stops(control)
                    ? "Moved and stopped." : "STOP NOT CONFIRMED. Switch off the telescope if it moves.")
        }
    }
    await control.close()
}

/// The arguments after the tool's name.
let arguments = CommandLine.arguments.dropFirst()
if arguments.contains("--help") {
    print("usage: hand-control-check [--move] [port]")
    exit(0)
}
do {
    try await check(path: arguments.first { !$0.hasPrefix("--") }, moves: arguments.contains("--move"))
} catch {
    print(error.localizedDescription)
    exit(1)
}

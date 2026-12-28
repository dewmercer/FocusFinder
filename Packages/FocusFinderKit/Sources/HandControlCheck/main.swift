// Packages/FocusFinderKit/Sources/HandControlCheck/main.swift
//
// Purpose:
//   Command-line tool that checks a real hand control and its focus motor. It moves nothing.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation
import HandControl

/// Checks the hand control and prints what it finds.
/// - Parameter path: The port to use, or nil for the first one that looks like a hand control.
/// - Throws: `HandControlError` when there is no hand control or it doesn't answer.
func check(path: String?) async throws {
    let ports = PortFinder.ports()
    for port in ports { print("Port: \(port.path)\(port.isLikelyHandControl ? " (likely a hand control)" : "")") }
    guard let path = path ?? ports.first(where: \.isLikelyHandControl)?.path else { throw HandControlError.notFound }

    let control = HandControl(transport: try SerialPort(path: path))
    print("Hand control \(try await control.connect())")
    if let focuser = try await control.focuser() {
        let limits = focuser.limits.map { "\($0.lowerBound) to \($0.upperBound)" } ?? "none, not calibrated"
        print("Focus motor at \(focuser.position), limits \(limits)")
    } else {
        print("No focus motor")
    }
    await control.close()
}

/// The arguments after the tool's name.
let arguments = CommandLine.arguments.dropFirst()
if arguments.contains("--help") {
    print("usage: hand-control-check [port]")
    exit(0)
}
do {
    try await check(path: arguments.first { !$0.hasPrefix("--") })
} catch {
    print(error.localizedDescription)
    exit(1)
}

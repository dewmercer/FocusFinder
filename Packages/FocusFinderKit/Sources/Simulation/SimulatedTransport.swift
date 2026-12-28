// Packages/FocusFinderKit/Sources/Simulation/SimulatedTransport.swift
//
// Purpose:
//   The hand control's side of the USB cable in the simulation.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import HandControl

/// Takes the bytes that the app sends and answers as a hand control would.
struct SimulatedTransport: SerialTransport {
    /// How long the hand control takes to answer, in seconds.
    private static let delay = 0.02

    /// The telescope that the hand control belongs to.
    let telescope: SimulatedTelescope

    /// Carries out a command.
    /// - Parameters:
    ///   - command: The command's bytes.
    ///   - replyLength: The length of the reply without the final `#`.
    ///   - timeout: How long the app waits, in seconds.
    /// - Returns: The reply.
    /// - Throws: `HandControlError.timeout` for a device that isn't there, `.badReply` for an unknown command and
    ///   `.disconnected` when the cable was pulled.
    func exchange(_ command: [UInt8], replyLength: Int, timeout: Double) async throws -> [UInt8] {
        guard telescope.isPluggedIn else { throw HandControlError.disconnected }
        // A hand control finishes what it was sent, even when nobody waits for the answer any more.
        try? await telescope.clock.sleep(Self.delay)
        let reply: [UInt8]?
        switch command.first {
        case 0x4B where command.count == 2: reply = [command[1]]
        case 0x56: reply = [5, 31]
        case 0x50 where command.count == 8 && command[2] == 0x12 && telescope.setup.focus.hasMotor:
            reply = focuser(command)
        default: reply = nil
        }
        guard let reply else {
            try await telescope.clock.sleep(timeout)
            throw HandControlError.timeout
        }
        guard reply.count == replyLength else { throw HandControlError.badReply }
        return reply
    }

    /// Does nothing; a simulated cable can be used again.
    func close() async {}

    /// Carries out a command for the focus motor.
    /// - Parameter command: The 8 bytes of a pass-through command.
    /// - Returns: The reply, or nil when the motor doesn't know the command.
    private func focuser(_ command: [UInt8]) -> [UInt8]? {
        let limits = telescope.setup.focus.limits
        switch command[3] {
        case 0xFE: return [7, 15, 0, 1]
        case 0x01: return Self.bytes(Int(telescope.focusMotor.rounded()), count: 3)
        case 0x02:
            if limits != nil || !telescope.setup.focus.refusesUncalibrated {
                telescope.moveFocus(to: command[4...6].reduce(0) { $0 * 256 + Double($1) })
            }
            return []
        case 0x13: return [telescope.focusHasArrived ? 0xFF : 0x00]
        case 0x24 where command[4] == 0:
            telescope.moveFocus(to: nil)
            return []
        case 0x2C: return Self.bytes(limits?.lowerBound ?? 0, count: 4) + Self.bytes(limits?.upperBound ?? 0, count: 4)
        default: return nil
        }
    }

    /// A number as bytes.
    /// - Parameters:
    ///   - number: The number. Valid range: 0 or more.
    ///   - count: How many bytes. Valid range: 1 to 8.
    /// - Returns: The bytes, the highest first.
    private static func bytes(_ number: Int, count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(number >> ($0 * 8) & 0xFF) }
    }
}

// Packages/FocusFinderKit/Sources/HandControl/HandControlCommand.swift
//
// Purpose:
//   The hand control's commands as bytes.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore

/// A command to the hand control.
///
/// The commands for motors use the hand control's pass-through: `P`, the number of bytes that follow for the device,
/// the device, its command, three bytes of data and the length of the reply. They were taken from INDI's Celestron
/// driver (celestrondriver.cpp, https://github.com/indilib/indi).
struct HandControlCommand {
    /// The bytes to send.
    let bytes: [UInt8]
    /// How many bytes come back, without the final `#`.
    let replyLength: Int

    /// Something on the telescope that the hand control passes commands on to.
    enum Device: UInt8 {
        /// The motor that turns the telescope left and right.
        case azimuthMotor = 0x10
        /// The motor that tilts the telescope.
        case altitudeMotor = 0x11
        /// The focus motor.
        case focuser = 0x12

        /// The motor of an axis.
        /// - Parameter axis: The axis.
        init(_ axis: Axis) { self = axis == .azimuth ? .azimuthMotor : .altitudeMotor }
    }

    /// The byte that `echo` sends.
    static let echoByte: UInt8 = 0x2A
    /// Asks the hand control to send a byte back.
    static let echo = HandControlCommand(bytes: [0x4B, echoByte], replyLength: 1)
    /// Asks for the hand control's version.
    static let version = HandControlCommand(bytes: [0x56], replyLength: 2)
    /// Asks whether the mount is aligned.
    static let isAligned = HandControlCommand(bytes: [0x4A], replyLength: 1)

    /// Asks a device for its version.
    /// - Parameters:
    ///   - device: The device.
    ///   - length: How long the version is in bytes: 2 for the motors, 4 for the focuser.
    /// - Returns: The command.
    static func deviceVersion(_ device: Device, length: Int) -> HandControlCommand {
        passThrough(device, 0xFE, replyLength: length)
    }

    /// Starts or stops a motor.
    /// - Parameters:
    ///   - device: The device.
    ///   - direction: Which way it turns.
    ///   - rate: How fast. Valid range: 0 (stop) to 9.
    /// - Returns: The command.
    static func move(_ device: Device, _ direction: Direction, rate: Int) -> HandControlCommand {
        passThrough(device, direction == .positive ? 0x24 : 0x25, data: [UInt8(rate)])
    }

    /// Sends the focuser to a position.
    /// - Parameter position: The position. Valid range: 0 to 0xFFFFFF.
    /// - Returns: The command.
    static func moveFocuser(to position: Int) -> HandControlCommand {
        let data = [position >> 16, position >> 8, position].map { UInt8($0 & 0xFF) }
        return passThrough(.focuser, 0x02, data: data)
    }

    /// Asks for the focuser's position in 3 bytes.
    static let focuserPosition = passThrough(.focuser, 0x01, replyLength: 3)
    /// Asks whether the focuser has arrived: 0xFF when it has.
    static let focuserHasArrived = passThrough(.focuser, 0x13, replyLength: 1)
    /// Asks for the lowest and highest position the focuser may go to, in 4 bytes each.
    static let focuserLimits = passThrough(.focuser, 0x2C, replyLength: 8)

    /// A command for a device.
    /// - Parameters:
    ///   - device: The device.
    ///   - command: The device's command.
    ///   - data: The bytes that go with it. Valid range: up to 3 bytes.
    ///   - replyLength: How many bytes come back. Valid range: 0 to 255.
    /// - Returns: The command.
    private static func passThrough(
        _ device: Device, _ command: UInt8, data: [UInt8] = [], replyLength: Int = 0
    ) -> HandControlCommand {
        let padding = [UInt8](repeating: 0, count: 3 - data.count)
        let head = [0x50, UInt8(data.count + 1), device.rawValue, command]
        return HandControlCommand(bytes: head + data + padding + [UInt8(replyLength)], replyLength: replyLength)
    }
}

// Packages/FocusFinderKit/Sources/HandControl/HandControlCommand.swift
//
// Purpose:
//   The hand control's commands as bytes.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// A command to the hand control.
///
/// The commands for the focus motor use the hand control's pass-through: `P`, the number of bytes that follow for the device,
/// the device, its command, three bytes of data and the length of the reply. They were taken from INDI's Celestron
/// driver (celestrondriver.cpp, https://github.com/indilib/indi).
struct HandControlCommand {
    /// The bytes to send.
    let bytes: [UInt8]
    /// How many bytes come back, without the final `#`.
    let replyLength: Int

    /// The byte that `echo` sends.
    static let echoByte: UInt8 = 0x2A
    /// Asks the hand control to send a byte back.
    static let echo = HandControlCommand(bytes: [0x4B, echoByte], replyLength: 1)
    /// Asks for the hand control's version.
    static let version = HandControlCommand(bytes: [0x56], replyLength: 2)

    /// The focus motor's address.
    private static let focuser: UInt8 = 0x12

    /// Asks for the focuser's version in 4 bytes, which also shows whether there is one.
    static let focuserVersion = passThrough(0xFE, replyLength: 4)
    /// Stops the focuser: a move at rate 0.
    static let stopFocuser = passThrough(0x24, data: [0])

    /// Sends the focuser to a position.
    /// - Parameter position: The position. Valid range: 0 to 0xFFFFFF.
    /// - Returns: The command.
    static func moveFocuser(to position: Int) -> HandControlCommand {
        let data = [position >> 16, position >> 8, position].map { UInt8($0 & 0xFF) }
        return passThrough(0x02, data: data)
    }

    /// Asks for the focuser's position in 3 bytes.
    static let focuserPosition = passThrough(0x01, replyLength: 3)
    /// Asks whether the focuser has arrived: 0xFF when it has.
    static let focuserHasArrived = passThrough(0x13, replyLength: 1)
    /// Asks for the lowest and highest position the focuser may go to, in 4 bytes each.
    static let focuserLimits = passThrough(0x2C, replyLength: 8)

    /// A command for the focus motor.
    /// - Parameters:
    ///   - command: The motor's command.
    ///   - data: The bytes that go with it. Valid range: up to 3 bytes.
    ///   - replyLength: How many bytes come back. Valid range: 0 to 255.
    /// - Returns: The command.
    private static func passThrough(
        _ command: UInt8, data: [UInt8] = [], replyLength: Int = 0
    ) -> HandControlCommand {
        let padding = [UInt8](repeating: 0, count: 3 - data.count)
        let head = [0x50, UInt8(data.count + 1), focuser, command]
        return HandControlCommand(bytes: head + data + padding + [UInt8(replyLength)], replyLength: replyLength)
    }
}

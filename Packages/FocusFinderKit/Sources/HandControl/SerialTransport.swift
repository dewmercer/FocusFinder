// Packages/FocusFinderKit/Sources/HandControl/SerialTransport.swift
//
// Purpose:
//   What the hand control is reached through, and what can go wrong with it.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation

/// A line to the hand control that carries one command and its reply at a time.
public protocol SerialTransport: Sendable {
    /// Sends a command and waits for its reply. Commands sent at the same time wait for each other.
    /// - Parameters:
    ///   - command: The bytes to send.
    ///   - replyLength: How many bytes the reply has, without the `#` that ends it. Valid range: 0 or more.
    ///   - timeout: How long to wait for the reply, in seconds. Valid range: above 0.
    /// - Returns: The reply without the final `#`.
    /// - Throws: `HandControlError.timeout` when the reply doesn't come in time, `.badReply` when it doesn't end
    ///   with `#`, and `.disconnected` when the line is closed or the cable was pulled.
    func exchange(_ command: [UInt8], replyLength: Int, timeout: Double) async throws -> [UInt8]

    /// Closes the line. Later exchanges fail with `HandControlError.disconnected`.
    func close() async
}

/// A problem with the hand control.
public enum HandControlError: LocalizedError, Equatable, Sendable {
    /// No hand control is plugged in.
    case notFound
    /// The port can't be opened, with the reason.
    case cannotOpen(String)
    /// The hand control didn't answer.
    case timeout
    /// The answer isn't one that a hand control gives.
    case badReply
    /// The cable was pulled or the connection closed.
    case disconnected
    /// The focus motor doesn't move, and it hasn't been calibrated.
    case focuserNotCalibrated

    /// What happened and what to do about it, for the user.
    public var errorDescription: String? {
        switch self {
        case .notFound:
            "No hand control found. Check that it is on and its USB cable is plugged in. "
                + "macOS may also need the PL2303 Serial app from the App Store."
        case .cannotOpen(let reason): "Can't open the hand control's port: \(reason)."
        case .timeout: "The hand control doesn't answer. Check that the telescope is on."
        case .badReply:
            "The hand control's answer makes no sense. Unplug its USB cable, plug it in again and reconnect."
        case .disconnected: "The hand control was disconnected."
        case .focuserNotCalibrated:
            "The focus motor doesn't move without calibration. On the hand control choose Menu, Focuser, Calibration, "
                + "then try again."
        }
    }
}

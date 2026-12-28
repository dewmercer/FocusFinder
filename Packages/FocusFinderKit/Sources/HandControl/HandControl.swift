// Packages/FocusFinderKit/Sources/HandControl/HandControl.swift
//
// Purpose:
//   The NexStar+ hand control: moves the focus motor.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// The state of the focus motor.
public struct FocuserInfo: Sendable, Equatable {
    /// Where it is. One turn of the knob is about 1000.
    public var position: Int
    /// Where it may go, or nil when it hasn't been calibrated.
    public var limits: ClosedRange<Int>?

    /// The state of a focus motor.
    /// - Parameters:
    ///   - position: Where it is.
    ///   - limits: Where it may go, or nil when it hasn't been calibrated.
    public init(position: Int, limits: ClosedRange<Int>?) {
        self.position = position
        self.limits = limits
    }
}

/// A Celestron NexStar+ hand control.
public actor HandControl {
    /// The longest time that the hand control takes to answer, in seconds, by Celestron's description.
    private static let timeout = 3.5

    /// The positions that can be sent to the focus motor.
    private static let focuserPositions = 0...0xFFFFFF

    /// The line to the hand control.
    private let transport: any SerialTransport

    /// A hand control at the end of a line.
    /// - Parameter transport: The line.
    public init(transport: any SerialTransport) { self.transport = transport }

    /// Checks that a hand control answers.
    /// - Returns: Its version, such as "5.31".
    /// - Throws: `HandControlError` when it doesn't answer as a hand control does.
    public func connect() async throws -> String {
        guard try await send(.echo) == [HandControlCommand.echoByte] else { throw HandControlError.badReply }
        return try await send(.version).map(String.init).joined(separator: ".")
    }

    /// Closes the line.
    public func close() async { await transport.close() }

    /// Reads the state of the focus motor.
    /// - Returns: Its state, or nil when there is no focus motor.
    /// - Throws: `HandControlError` when the hand control fails.
    public func focuser() async throws -> FocuserInfo? {
        do {
            _ = try await send(.focuserVersion)
        } catch HandControlError.timeout, HandControlError.badReply {
            return nil
        }
        return FocuserInfo(position: try await focuserPosition(), limits: try await focuserLimits())
    }

    /// Reads where the focus motor is.
    /// - Returns: Its position.
    /// - Throws: `HandControlError` when it doesn't answer.
    public func focuserPosition() async throws -> Int { Self.number(try await send(.focuserPosition)[...]) }

    /// Sends the focus motor to a position, or to the nearest limit when that is beyond its limits. Without
    /// calibration it has none: then the caller has to see to it that the motor doesn't go too far.
    /// - Parameter position: The position.
    /// - Throws: `HandControlError` when it doesn't answer.
    public func moveFocuser(to position: Int) async throws {
        let limits = try await focuserLimits() ?? Self.focuserPositions
        let target = min(max(position, limits.lowerBound), limits.upperBound)
        _ = try await send(.moveFocuser(to: target))
    }

    /// Whether the focus motor is on its way to a position.
    /// - Returns: False once it has arrived.
    /// - Throws: `HandControlError` when it doesn't answer.
    public func isFocuserMoving() async throws -> Bool { try await send(.focuserHasArrived) != [0xFF] }

    /// Stops the focus motor.
    /// - Throws: `HandControlError` when the hand control doesn't confirm it.
    public func stopFocuser() async throws { _ = try await send(.stopFocuser) }

    /// Reads how far the focus motor may go.
    /// - Returns: The limits, or nil when it hasn't been calibrated.
    /// - Throws: `HandControlError` when it doesn't answer.
    private func focuserLimits() async throws -> ClosedRange<Int>? {
        let reply = try await send(.focuserLimits)
        let low = Self.number(reply[..<4])
        let high = Self.number(reply[4...])
        return low < high ? low...high : nil
    }

    /// Sends a command.
    /// - Parameter command: The command.
    /// - Returns: The reply.
    /// - Throws: `HandControlError` when the exchange fails.
    private func send(_ command: HandControlCommand) async throws -> [UInt8] {
        try await transport.exchange(command.bytes, replyLength: command.replyLength, timeout: Self.timeout)
    }

    /// A number from its bytes.
    /// - Parameter bytes: The bytes, the highest first. Valid range: up to 7 bytes.
    /// - Returns: The number.
    private static func number(_ bytes: ArraySlice<UInt8>) -> Int { bytes.reduce(0) { $0 << 8 | Int($1) } }
}

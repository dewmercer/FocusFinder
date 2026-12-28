// Packages/FocusFinderKit/Tests/FocusFinderKitTests/HandControlTests.swift
//
// Purpose:
//   Tests of the hand control's protocol and of the serial port, the latter through a pseudo-terminal.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Darwin
import FocusCore
import Foundation
import HandControl
import Synchronization
import Testing

/// A transport that answers from a list and remembers what it was sent.
private final class ScriptedTransport: SerialTransport {
    /// The answers by command; a command without one times out.
    private let answers: [[UInt8]: [UInt8]]
    /// The commands received.
    private let log = Mutex<[[UInt8]]>([])

    /// A transport with its answers.
    /// - Parameter answers: The reply to each command, without the final `#`.
    init(_ answers: [[UInt8]: [UInt8]] = [:]) { self.answers = answers }

    /// The commands received, oldest first.
    var commands: [[UInt8]] { log.withLock { $0 } }

    /// Answers a command.
    /// - Parameters:
    ///   - command: The command.
    ///   - replyLength: The length of the reply.
    ///   - timeout: Not used.
    /// - Returns: The answer.
    /// - Throws: `HandControlError.timeout` when there is none.
    func exchange(_ command: [UInt8], replyLength: Int, timeout: Double) async throws -> [UInt8] {
        log.withLock { $0.append(command) }
        guard let answer = answers[command] else { throw HandControlError.timeout }
        #expect(answer.count == replyLength)
        return answer
    }

    /// Does nothing.
    func close() async {}
}

/// The version request to a motor or the focuser.
/// - Parameters:
///   - device: The device's address.
///   - length: The length of the reply.
/// - Returns: The command.
private func version(_ device: UInt8, _ length: UInt8) -> [UInt8] { [0x50, 1, device, 0xFE, 0, 0, 0, length] }

/// Answers of a hand control with working motors.
private let mountAnswers: [[UInt8]: [UInt8]] = [
    [0x4B, 0x2A]: [0x2A], [0x56]: [5, 31], [0x4A]: [0],
    version(0x10, 2): [7, 11], version(0x11, 2): [7, 11],
    [0x50, 2, 0x10, 0x24, 1, 0, 0, 0]: [], [0x50, 2, 0x11, 0x25, 2, 0, 0, 0]: [],
    [0x50, 2, 0x10, 0x24, 0, 0, 0, 0]: [],
]

/// Answers of a focuser at position 20000 with limits from 2000 to 40000.
private let focuserAnswers: [[UInt8]: [UInt8]] = [
    version(0x12, 4): [7, 15, 0, 1],
    [0x50, 1, 0x12, 0x01, 0, 0, 0, 3]: [0x00, 0x4E, 0x20],
    [0x50, 1, 0x12, 0x2C, 0, 0, 0, 8]: [0, 0, 0x07, 0xD0, 0, 0, 0x9C, 0x40],
    [0x50, 1, 0x12, 0x13, 0, 0, 0, 1]: [0],
    [0x50, 2, 0x12, 0x24, 0, 0, 0, 0]: [],
    [0x50, 4, 0x12, 0x02, 0, 0x23, 0x45, 0]: [],
    [0x50, 4, 0x12, 0x02, 0, 0x9C, 0x40, 0]: [],
]

/// The hand control's commands.
@Suite struct HandControlTests {
    /// Connecting reports versions and whether the mount is aligned.
    @Test func connects() async throws {
        let info = try await HandControl(transport: ScriptedTransport(mountAnswers)).connect()
        let expected = HandControlInfo(
            version: "5.31", azimuthMotor: "7.11", altitudeMotor: "7.11", isAligned: false)
        #expect(info == expected)
    }

    /// Something else on the port is not taken for a hand control.
    @Test func rejectsWrongEcho() async {
        let control = HandControl(transport: ScriptedTransport([[0x4B, 0x2A]: [0x00]]))
        await #expect(throws: HandControlError.badReply) { try await control.connect() }
    }

    /// Moves and stops are sent as the protocol wants them, and nothing faster than rate 2.
    @Test func movesAndStops() async throws {
        let transport = ScriptedTransport(mountAnswers)
        let control = HandControl(transport: transport)
        try await control.move(.azimuth, .positive, rate: 1)
        try await control.move(.altitude, .negative, rate: 5)
        try await control.stop(.azimuth)
        #expect(
            transport.commands == [
                [0x50, 2, 0x10, 0x24, 1, 0, 0, 0], [0x50, 2, 0x11, 0x25, 2, 0, 0, 0],
                [0x50, 2, 0x10, 0x24, 0, 0, 0, 0],
            ])
    }

    /// The focuser's position and limits are read, and moves are sent.
    @Test func drivesFocuser() async throws {
        let transport = ScriptedTransport(focuserAnswers)
        let control = HandControl(transport: transport)
        #expect(try await control.focuser() == FocuserInfo(position: 20000, limits: 2000...40000))
        try await control.moveFocuser(to: 0x2345)
        #expect(transport.commands.last == [0x50, 4, 0x12, 0x02, 0, 0x23, 0x45, 0])
        #expect(try await control.isFocuserMoving())
        try await control.stopFocuser()
        #expect(transport.commands.last == [0x50, 2, 0x12, 0x24, 0, 0, 0, 0])
    }

    /// A target beyond the limits is moved to the limit.
    @Test func staysWithinFocuserLimits() async throws {
        let transport = ScriptedTransport(focuserAnswers)
        try await HandControl(transport: transport).moveFocuser(to: 50000)
        #expect(transport.commands.last == [0x50, 4, 0x12, 0x02, 0, 0x9C, 0x40, 0])
    }

    /// A focuser with limits of 0 has not been calibrated and must not move.
    @Test func refusesUncalibratedFocuser() async throws {
        var answers = focuserAnswers
        answers[[0x50, 1, 0x12, 0x2C, 0, 0, 0, 8]] = [0, 0, 0, 0, 0, 0, 0, 0]
        let transport = ScriptedTransport(answers)
        let control = HandControl(transport: transport)
        #expect(try await control.focuser() == FocuserInfo(position: 20000, limits: nil))
        await #expect(throws: HandControlError.focuserNotCalibrated) { try await control.moveFocuser(to: 21000) }
        #expect(!transport.commands.contains { $0[3] == 0x02 })
    }

    /// A mount without a focuser has none, and that isn't an error.
    @Test func worksWithoutFocuser() async throws {
        #expect(try await HandControl(transport: ScriptedTransport(mountAnswers)).focuser() == nil)
    }
}

/// The far end of a pseudo-terminal, standing in for the hand control.
private final class FarEnd: Sendable {
    /// The terminal's controlling side.
    private let descriptor: Int32
    /// The path that the serial port opens.
    let path: String

    /// Opens a pseudo-terminal.
    /// - Throws: `HandControlError.cannotOpen` when the system has none left.
    init() throws {
        var near: Int32 = 0
        var far: Int32 = 0
        var name = [CChar](repeating: 0, count: 128)
        guard openpty(&far, &near, &name, nil, nil) == 0 else { throw HandControlError.cannotOpen("openpty") }
        path = name.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } ?? "" }
        descriptor = far
        // Raw, or the terminal would echo and translate bytes. The near end stays open until the test is over.
        var settings = termios()
        tcgetattr(near, &settings)
        cfmakeraw(&settings)
        tcsetattr(near, TCSANOW, &settings)
    }

    /// Answers commands of 2 bytes on a background thread.
    /// - Parameter reply: Gets each command and returns the bytes to send, in portions with pauses in seconds
    ///   before them.
    func answer(_ reply: @escaping @Sendable ([UInt8]) -> [(pause: Double, bytes: [UInt8])]) {
        Thread.detachNewThread { [descriptor] in
            while true {
                var command: [UInt8] = []
                while command.count < 2 {
                    var byte: UInt8 = 0
                    guard read(descriptor, &byte, 1) == 1 else { return }
                    command.append(byte)
                }
                for part in reply(command) {
                    Thread.sleep(forTimeInterval: part.pause)
                    _ = part.bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
                }
            }
        }
    }

    /// Hangs up, as when the cable is pulled.
    func hangUp() { Darwin.close(descriptor) }
}

/// The serial port.
@Suite(.serialized) struct SerialPortTests {
    /// A reply is read whole even when its data contains the end mark or arrives in pieces.
    @Test func readsDataContainingEndMark() async throws {
        let end = try FarEnd()
        end.answer { _ in [(0, [0x23, 0x23]), (0.05, [0x07, 0x23])] }
        let port = try SerialPort(path: end.path)
        #expect(try await port.exchange([1, 2], replyLength: 3, timeout: 2) == [0x23, 0x23, 0x07])
        await port.close()
    }

    /// A reply without the end mark is refused, and the next exchange works again.
    @Test func refusesReplyWithoutEndMark() async throws {
        let end = try FarEnd()
        end.answer { command in [(0, command == [1, 1] ? [5, 6, 7, 8] : [9, 0x23])] }
        let port = try SerialPort(path: end.path)
        await #expect(throws: HandControlError.badReply) {
            try await port.exchange([1, 1], replyLength: 1, timeout: 1)
        }
        #expect(try await port.exchange([2, 2], replyLength: 1, timeout: 1) == [9])
        await port.close()
    }

    /// A reply that comes after its timeout isn't taken for the reply to the next command.
    @Test func dropsLateReply() async throws {
        let end = try FarEnd()
        end.answer { command in [(command == [1, 1] ? 0.3 : 0, [command[0], 0x23])] }
        let port = try SerialPort(path: end.path)
        await #expect(throws: HandControlError.timeout) {
            try await port.exchange([1, 1], replyLength: 1, timeout: 0.2)
        }
        #expect(try await port.exchange([2, 2], replyLength: 1, timeout: 1) == [2])
        await port.close()
    }

    /// Commands sent at the same time wait for each other.
    @Test func sendsOneCommandAtATime() async throws {
        let end = try FarEnd()
        end.answer { command in [(0.01, [command[0], 0x23])] }
        let port = try SerialPort(path: end.path)
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for number in UInt8(1)...20 {
                group.addTask {
                    try await port.exchange([number, number], replyLength: 1, timeout: 2) == [number]
                }
            }
            for try await isRight in group { #expect(isRight) }
        }
        await port.close()
    }

    /// Pulling the cable ends a waiting exchange at once with an error.
    @Test func noticesUnplugging() async throws {
        let end = try FarEnd()
        let port = try SerialPort(path: end.path)
        // A thread of its own, because other tests can keep the shared ones busy for seconds.
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.1)
            end.hangUp()
        }
        let start = ContinuousClock.now
        await #expect(throws: HandControlError.disconnected) {
            try await port.exchange([1, 1], replyLength: 1, timeout: 60)
        }
        #expect(ContinuousClock.now - start < .seconds(20))
        await #expect(throws: HandControlError.disconnected) {
            try await port.exchange([1, 1], replyLength: 1, timeout: 5)
        }
        await port.close()
    }

    /// A closed port and a missing one give clear errors.
    @Test func refusesClosedAndMissingPorts() async throws {
        #expect(throws: HandControlError.self) { try SerialPort(path: "/dev/cu.does-not-exist") }
        let port = try SerialPort(path: FarEnd().path)
        await port.close()
        await #expect(throws: HandControlError.disconnected) {
            try await port.exchange([1, 1], replyLength: 1, timeout: 1)
        }
    }
}

// Packages/FocusFinderKit/Sources/HandControl/SerialPort.swift
//
// Purpose:
//   A serial port of the Mac, set up the way the hand control wants it.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Darwin
import Foundation

/// A serial port at 9600 baud with 8 data bits, no parity and 1 stop bit.
///
/// All reading and writing happens on one queue of its own, so that waiting blocks nothing else and commands never
/// mix. That queue also guards the state, which is why the class can be used from everywhere.
public final class SerialPort: SerialTransport, @unchecked Sendable {
    /// The byte that ends every reply.
    private static let endMark: UInt8 = 0x23
    /// How long the line has to be quiet after a failed exchange, in seconds.
    private static let quietTime = 0.2
    /// The longest time to wait for the line to become quiet, in seconds.
    private static let longestDrain = 3.5

    /// The queue that everything runs on. Its priority is high because a motor's stop must not wait for other work.
    private let queue = DispatchQueue(label: "org.davemercer.FocusFinder.SerialPort", qos: .userInteractive)
    /// The open port, or nil once it is closed. Only used on `queue`.
    private var descriptor: Int32?
    /// Whether bytes of a failed exchange may still arrive. Only used on `queue`.
    private var needsDraining = false

    /// Opens a port.
    /// - Parameter path: The port's device file, such as `/dev/cu.PL2303G-USBtoUART110`.
    /// - Throws: `HandControlError.cannotOpen` when it doesn't exist, is in use or can't be set up.
    public init(path: String) throws {
        // Without O_NONBLOCK, opening could wait for a modem's carrier signal.
        let descriptor = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard descriptor >= 0 else { throw Self.openError() }
        var settings = termios()
        // A descriptor from 1024 on doesn't fit into the set that select() takes.
        guard descriptor < 1024, ioctl(descriptor, TIOCEXCL) == 0, tcgetattr(descriptor, &settings) == 0 else {
            throw Self.openError(closing: descriptor)
        }
        cfmakeraw(&settings)
        settings.c_cflag &= ~tcflag_t(CSIZE | PARENB | CSTOPB | CRTSCTS)
        settings.c_cflag |= tcflag_t(CS8 | CREAD | CLOCAL)
        guard cfsetspeed(&settings, speed_t(B9600)) == 0, tcsetattr(descriptor, TCSANOW, &settings) == 0 else {
            throw Self.openError(closing: descriptor)
        }
        tcflush(descriptor, TCIOFLUSH)
        self.descriptor = descriptor
    }

    /// Closes the port if that hasn't happened.
    deinit { if let descriptor { Darwin.close(descriptor) } }

    /// Sends a command and waits for its reply.
    /// - Parameters:
    ///   - command: The bytes to send.
    ///   - replyLength: How many bytes the reply has, without the final `#`. Valid range: 0 or more.
    ///   - timeout: How long to wait for the reply, in seconds. Valid range: above 0.
    /// - Returns: The reply without the final `#`.
    /// - Throws: `HandControlError.timeout`, `.badReply` or `.disconnected`.
    public func exchange(_ command: [UInt8], replyLength: Int, timeout: Double) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(
                    with: Result { try self.exchangeNow(command, replyLength: replyLength, timeout: timeout) })
            }
        }
    }

    /// Closes the port after the exchange under way.
    public func close() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.closeNow()
                continuation.resume()
            }
        }
    }

    /// Sends a command and waits for its reply. Runs on `queue`.
    /// - Parameters:
    ///   - command: The bytes to send.
    ///   - replyLength: How many bytes the reply has, without the final `#`.
    ///   - timeout: How long to wait for the reply, in seconds.
    /// - Returns: The reply without the final `#`.
    /// - Throws: `HandControlError.timeout`, `.badReply` or `.disconnected`.
    private func exchangeNow(_ command: [UInt8], replyLength: Int, timeout: Double) throws -> [UInt8] {
        guard let descriptor else { throw HandControlError.disconnected }
        do {
            if needsDraining { try drain(descriptor) }
            // Until the reply is complete, anything on the line belongs to this exchange.
            needsDraining = true
            try send(command, to: descriptor)
            let deadline = ContinuousClock.now + .seconds(timeout)
            var reply: [UInt8] = []
            // The data may contain the end mark, so the length decides where the reply ends.
            while reply.count < replyLength + 1 {
                let bytes = try receive(replyLength + 1 - reply.count, from: descriptor, until: deadline)
                guard !bytes.isEmpty else { throw HandControlError.timeout }
                reply += bytes
            }
            guard reply.removeLast() == Self.endMark else { throw HandControlError.badReply }
            needsDraining = false
            return reply
        } catch HandControlError.disconnected {
            closeNow()
            throw HandControlError.disconnected
        }
    }

    /// Closes the port. Runs on `queue`.
    private func closeNow() {
        if let descriptor { Darwin.close(descriptor) }
        descriptor = nil
    }

    /// Discards what arrives until the line is quiet.
    /// - Parameter descriptor: The open port.
    /// - Throws: `HandControlError.disconnected` when the port is gone.
    private func drain(_ descriptor: Int32) throws {
        let end = ContinuousClock.now + .seconds(Self.longestDrain)
        while ContinuousClock.now < end {
            let quiet = ContinuousClock.now + .seconds(Self.quietTime)
            if try receive(256, from: descriptor, until: quiet).isEmpty { return }
        }
    }

    /// Sends bytes.
    /// - Parameters:
    ///   - bytes: The bytes.
    ///   - descriptor: The open port.
    /// - Throws: `HandControlError.disconnected` when the port is gone.
    private func send(_ bytes: [UInt8], to descriptor: Int32) throws {
        var rest = bytes[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                rest = rest.dropFirst(count)
            } else if errno == EAGAIN {
                usleep(1000)
            } else if errno != EINTR {
                throw HandControlError.disconnected
            }
        }
    }

    /// Waits for bytes.
    /// - Parameters:
    ///   - count: How many to take at most. Valid range: above 0.
    ///   - descriptor: The open port.
    ///   - deadline: When to stop waiting.
    /// - Returns: The bytes; empty when none came in time.
    /// - Throws: `HandControlError.disconnected` when the port is gone.
    private func receive(
        _ count: Int, from descriptor: Int32, until deadline: ContinuousClock.Instant
    ) throws -> [UInt8] {
        while true {
            let seconds = max((deadline - ContinuousClock.now) / .seconds(1), 0)
            var wait = timeval(tv_sec: Int(seconds), tv_usec: Int32(seconds.truncatingRemainder(dividingBy: 1) * 1e6))
            var ports = fd_set()
            // select() and not poll(), which on macOS doesn't support devices.
            withUnsafeMutableBytes(of: &ports) { $0[Int(descriptor) / 8] |= 1 << UInt8(descriptor % 8) }
            let ready = select(descriptor + 1, &ports, nil, nil, &wait)
            if ready == 0 { return [] }
            if ready < 0 {
                if errno == EINTR { continue }
                throw HandControlError.disconnected
            }
            var bytes = [UInt8](repeating: 0, count: count)
            let received = read(descriptor, &bytes, count)
            if received > 0 { return Array(bytes.prefix(received)) }
            // Ready to read but without bytes: the other end is gone.
            guard received < 0, errno == EAGAIN || errno == EINTR else { throw HandControlError.disconnected }
        }
    }

    /// The error for a failed system call while opening the port.
    /// - Parameter descriptor: The port to close, or nil when it wasn't opened.
    /// - Returns: The error with the system's reason.
    private static func openError(closing descriptor: Int32? = nil) -> HandControlError {
        let reason = String(cString: strerror(errno))
        if let descriptor { Darwin.close(descriptor) }
        return .cannotOpen(reason)
    }
}

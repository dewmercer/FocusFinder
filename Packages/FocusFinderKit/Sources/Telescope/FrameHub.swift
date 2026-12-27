// Packages/FocusFinderKit/Sources/Telescope/FrameHub.swift
//
// Purpose:
//   Hands the camera's pictures to everybody who waits for one.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore

/// Passes on pictures. One loop reads the camera and publishes here; whoever measures stars waits here.
actor FrameHub: FrameSource {
    /// Somebody waiting for a picture.
    private struct Waiter {
        /// When its exposure may begin at the earliest.
        let time: Double
        /// Gets the picture.
        let continuation: CheckedContinuation<Frame, any Error>
    }

    /// Those who are waiting, by number.
    private var waiters: [Int: Waiter] = [:]
    /// The number of the next one.
    private var nextNumber = 0
    /// Why no more pictures come, or nil while they do.
    private var failure: (any Error)?

    /// Waits for a picture.
    /// - Parameter time: When its exposure may begin at the earliest.
    /// - Returns: The first such picture.
    /// - Throws: Why no more pictures come, or `CancellationError`.
    func frame(startingAfter time: Double) async throws -> Frame {
        if let failure { throw failure }
        let number = nextNumber
        nextNumber += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters[number] = Waiter(time: time, continuation: continuation)
                }
            }
        } onCancel: {
            Task { await self.cancel(number) }
        }
    }

    /// Hands a picture to those who wait for it.
    /// - Parameter frame: The picture.
    func publish(_ frame: Frame) {
        for (number, waiter) in waiters where frame.startTime >= waiter.time {
            waiters[number] = nil
            waiter.continuation.resume(returning: frame)
        }
    }

    /// Ends all waiting because no more pictures come.
    /// - Parameter error: The reason.
    func finish(_ error: any Error) {
        failure = error
        for waiter in waiters.values { waiter.continuation.resume(throwing: error) }
        waiters = [:]
    }

    /// Ends the waiting of somebody whose task was cancelled.
    /// - Parameter number: The number.
    private func cancel(_ number: Int) {
        waiters.removeValue(forKey: number)?.continuation.resume(throwing: CancellationError())
    }
}

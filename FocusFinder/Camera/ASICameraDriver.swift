// FocusFinder/Camera/ASICameraDriver.swift
//
// Purpose:
//   The driver for ZWO cameras, using ZWO's ASI library. Adapted from the author's Collimation Buddy.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Synchronization
import Telescope

/// The first ZWO camera found: video of the whole sensor in 16 bits, with manual exposure and gain.
///
/// `VideoCamera` calls it from one thread only; the lock keeps its state consistent if that ever changes.
final class ASICameraDriver: CameraDriver {
    /// The share of the USB bandwidth to use, in percent, when the camera lets us choose.
    private static let bandwidth = 80
    /// Tells the library not to adjust a setting automatically.
    private static let manual = Int32(ASI_FALSE.rawValue)

    /// The open camera's number, or nil.
    private let openCamera = Mutex<Int32?>(nil)

    /// Opens the first camera found and starts its video.
    /// - Returns: What it says about itself.
    /// - Throws: `CameraError` when there is none or it can't be used.
    func open() throws -> CameraDriverInfo {
        try openCamera.withLock { camera in
            Self.close(&camera)
            guard ASIGetNumOfConnectedCameras() > 0 else { throw CameraError.notFound }
            var property = ASI_CAMERA_INFO()
            try Self.check(ASIGetCameraProperty(&property, 0))
            let id = property.CameraID
            try Self.check(ASIOpenCamera(id))
            do {
                try Self.check(ASIInitCamera(id))
                let info = try Self.start(id, property)
                camera = id
                return info
            } catch {
                ASICloseCamera(id)
                throw error
            }
        }
    }

    /// Sets the exposure time and the gain.
    /// - Parameters:
    ///   - seconds: The exposure time, within the camera's range.
    ///   - gain: The gain in steps of 0.1 dB, within the camera's range.
    /// - Throws: `CameraError` when the camera isn't open or refuses them.
    func setExposure(seconds: Double, gain: Int) throws {
        try openCamera.withLock { camera in
            guard let id = camera else { throw CameraError.disconnected }
            let microseconds = max(1, Int((seconds * 1_000_000).rounded()))
            try Self.check(ASISetControlValue(id, Int32(ASI_EXPOSURE.rawValue), microseconds, Self.manual))
            try Self.check(ASISetControlValue(id, Int32(ASI_GAIN.rawValue), gain, Self.manual))
        }
    }

    /// Waits for a picture.
    /// - Parameters:
    ///   - buffer: Gets the pixels, row by row; holds a whole picture.
    ///   - timeout: How long to wait, in seconds. Valid range: above 0.
    /// - Returns: Whether a picture came in time.
    /// - Throws: `CameraError` when the camera isn't open or is gone.
    func read(into buffer: UnsafeMutableBufferPointer<UInt16>, timeout: Double) throws -> Bool {
        try openCamera.withLock { camera in
            guard let id = camera, let start = buffer.baseAddress else { throw CameraError.disconnected }
            let count = buffer.count * MemoryLayout<UInt16>.stride
            let result = start.withMemoryRebound(to: UInt8.self, capacity: count) {
                ASIGetVideoData(id, $0, count, Int32(max(timeout * 1000, 1)))
            }
            if result == Int32(ASI_ERROR_TIMEOUT.rawValue) {
                guard ASIGetNumOfConnectedCameras() > 0 else { throw CameraError.disconnected }
                return false
            }
            if result == Int32(ASI_ERROR_CAMERA_REMOVED.rawValue) { throw CameraError.disconnected }
            try Self.check(result)
            return true
        }
    }

    /// Stops the video and closes the camera. Does nothing when it isn't open.
    func close() { openCamera.withLock { Self.close(&$0) } }

    /// Sets up an opened camera and starts its video.
    /// - Parameters:
    ///   - id: The camera's number.
    ///   - property: What the library says about it.
    /// - Returns: The camera's name, limits and picture size.
    /// - Throws: `CameraError` when the camera refuses something.
    private static func start(_ id: Int32, _ property: ASI_CAMERA_INFO) throws -> CameraDriverInfo {
        let controls = try controls(id)
        guard let gain = controls[Int32(ASI_GAIN.rawValue)], let exposure = controls[Int32(ASI_EXPOSURE.rawValue)]
        else { throw CameraError.failed("it has no gain or exposure control") }
        // Leave some USB bandwidth to others, and don't trade bit depth for speed.
        if let control = controls[Int32(ASI_BANDWIDTHOVERLOAD.rawValue)], control.IsWritable.rawValue != 0 {
            let value = min(max(bandwidth, control.MinValue), control.MaxValue)
            try check(ASISetControlValue(id, Int32(ASI_BANDWIDTHOVERLOAD.rawValue), value, manual))
        }
        if let control = controls[Int32(ASI_HIGH_SPEED_MODE.rawValue)], control.IsWritable.rawValue != 0 {
            try check(ASISetControlValue(id, Int32(ASI_HIGH_SPEED_MODE.rawValue), 0, manual))
        }
        // The library wants a width that is a multiple of 8 and an even height.
        let width = property.MaxWidth / 8 * 8
        let height = property.MaxHeight / 2 * 2
        try check(ASISetROIFormat(id, Int32(width), Int32(height), 1, Int32(ASI_IMG_RAW16.rawValue)))
        try check(ASIStartVideoCapture(id))
        let shortest = Double(max(exposure.MinValue, 1)) / 1_000_000
        let longest = max(shortest, Double(exposure.MaxValue) / 1_000_000)
        return CameraDriverInfo(
            camera: CameraInfo(
                name: text(property.Name), exposureRange: shortest...longest,
                gainRange: gain.MinValue...max(gain.MinValue, gain.MaxValue)),
            width: width, height: height)
    }

    /// Closes a camera if it is open.
    /// - Parameter camera: The camera's number; nil afterwards.
    private static func close(_ camera: inout Int32?) {
        guard let id = camera else { return }
        ASIStopVideoCapture(id)
        ASICloseCamera(id)
        camera = nil
    }

    /// Checks a result of the library.
    /// - Parameter code: The result.
    /// - Throws: `CameraError.failed` when it isn't success.
    private static func check(_ code: Int32) throws {
        guard code == Int32(ASI_SUCCESS.rawValue) else { throw CameraError.failed("ASI error \(code)") }
    }

    /// The camera's controls by their type.
    /// - Parameter id: The camera's number.
    /// - Returns: The controls.
    /// - Throws: `CameraError.failed` when they can't be read.
    private static func controls(_ id: Int32) throws -> [Int32: ASI_CONTROL_CAPS] {
        var count: Int32 = 0
        try check(ASIGetNumOfControls(id, &count))
        var controls: [Int32: ASI_CONTROL_CAPS] = [:]
        for index in 0..<count {
            var control = ASI_CONTROL_CAPS()
            try check(ASIGetControlCaps(id, index, &control))
            controls[Int32(control.ControlType.rawValue)] = control
        }
        return controls
    }

    /// The text in a C array of characters, which Swift sees as a tuple.
    /// - Parameter array: The array.
    /// - Returns: The text before the first zero byte.
    private static func text<Array>(_ array: Array) -> String {
        withUnsafeBytes(of: array) { bytes in
            String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8) ?? "ZWO camera"
        }
    }
}

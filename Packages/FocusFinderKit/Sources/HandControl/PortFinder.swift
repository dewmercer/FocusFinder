// Packages/FocusFinderKit/Sources/HandControl/PortFinder.swift
//
// Purpose:
//   Finds the USB serial ports, the hand control's among them.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation
import IOKit
import IOKit.serial

/// A serial port of a USB device.
public struct SerialPortInfo: Sendable, Hashable {
    /// The device file to open.
    public let path: String
    /// Whether it has the kind of chip that is built into NexStar+ hand controls.
    public let isLikelyHandControl: Bool

    /// The port's short name.
    public var name: String { path.replacingOccurrences(of: "/dev/cu.", with: "") }
}

/// Finds serial ports.
public enum PortFinder {
    /// The USB vendor number of Prolific, who make the hand control's USB chip.
    private static let prolific = 0x067B

    /// The serial ports of all USB devices that are plugged in.
    /// - Returns: The ports, those that are likely hand controls first.
    public static func ports() -> [SerialPortInfo] {
        var iterator: io_iterator_t = 0
        let matching = IOServiceMatching(kIOSerialBSDServiceValue)
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var ports: [SerialPortInfo] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let path = IORegistryEntryCreateCFProperty(service, kIOCalloutDeviceKey as CFString, nil, 0)
            // Ports that don't belong to a USB device, such as Bluetooth's, have no vendor number.
            let vendor = IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, "idVendor" as CFString, nil,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            guard let path = path?.takeRetainedValue() as? String, let vendor = vendor as? Int else { continue }
            ports.append(SerialPortInfo(path: path, isLikelyHandControl: vendor == prolific))
        }
        return ports.sorted { ($0.isLikelyHandControl ? 0 : 1, $0.path) < ($1.isLikelyHandControl ? 0 : 1, $1.path) }
    }
}

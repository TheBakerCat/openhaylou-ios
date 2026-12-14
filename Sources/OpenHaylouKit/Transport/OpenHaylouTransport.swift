// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Internal transport discovery identifiers matching `core` (`docs/CONNECTION.md`).
public enum HaylouTransportConstants: Sendable {
    public static let manufacturerCompanyId: UInt16 = 0x534C
    public static let phonManufacturerCompanyId: UInt16 = 0x464F
    public static let acceptedProductType: UInt8 = 0x01
    public static let s40ProductId: UInt8 = 0x22

    public static let haylouControlServiceUUID = "0000FD3D-0000-1000-8000-00805F9B34FB"
    public static let t021FallbackServiceUUID = "DF21FE2C-2515-4FDB-8886-F12C4D67927C"
    public static let jieliOtaSppServiceUUID = "00001101-0000-1000-8000-00805F9B34FB"

    public static let phonServiceUUID = "50484F4E-5334-3000-0001-000000000000"
    public static let phonCommandUUID = "50484F4E-5334-3000-0002-000000000000"
    public static let phonTelemetryUUID = "50484F4E-5334-3000-0003-000000000000"
    public static let phonOtaUUID = "50484F4E-5334-3000-0004-000000000000"

    public static let jieliBleServiceUUID = "AE00"
    public static let jieliBleWriteCharacteristicUUID = "AE01"
    public static let jieliBleNotifyCharacteristicUUID = "AE02"
    public static let vendorBleControlServiceUUID = "FD3D"

    public static let externalAccessoryProtocols: [String] = [
        "com.haylou.sound.control",
        "com.liesheng.haylou.spp",
        "com.jieli.rcsp.ota"
    ]
}

/// Human-friendly consumer errors surfaced by platform transports.
public enum OpenHaylouTransportError: LocalizedError, Sendable, Equatable {
    case bluetoothUnavailable(String)
    case bluetoothUnauthorized
    case deviceNotFound(String)
    case characteristicMissing
    case sessionOpenFailed(String)
    case notConnected
    case writeFailed(String)
    case unsupportedPlatform(String)

    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable:
            return "Turn on Bluetooth in Settings to connect."
        case .bluetoothUnauthorized:
            return "Allow Bluetooth access in Settings to discover your headphones."
        case .deviceNotFound:
            return "Make sure your headphones are turned on and nearby."
        case .characteristicMissing:
            return "Pair your headphones in Settings -> Bluetooth first, then try again."
        case .sessionOpenFailed:
            return "Couldn't connect to your headphones. Make sure they're awake and nearby."
        case .notConnected:
            return "Headphones aren't connected."
        case .writeFailed:
            return "Couldn't send setting to your headphones."
        case .unsupportedPlatform(let detail):
            return detail
        }
    }
}

/// Platform byte-stream adapter feeding raw frames into `CPhon` (`libphon`) without parsing wire packets in Swift.
public protocol OpenHaylouPlatformTransport: AnyObject, Sendable {
    var kind: ConnectionTransportKind { get }
    func setInboundHandler(_ handler: (@Sendable (Data) -> Void)?)
    func setStateHandler(_ handler: (@Sendable (ConnectionState, String?) -> Void)?)
    func connect(deviceId: String) async throws
    func disconnect() async
    func write(_ bytes: Data) throws
    func write(_ bytes: Data, channel: UInt8) throws
    func readCachedCommandResponse()
}

public extension OpenHaylouPlatformTransport {
    func write(_ bytes: Data, channel: UInt8) throws {
        try write(bytes)
    }

    func readCachedCommandResponse() {}
}

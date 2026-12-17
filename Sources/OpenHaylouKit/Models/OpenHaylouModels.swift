// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Active transport backend feeding the C++ `openhaylou` core session.
public enum ConnectionTransportKind: String, CaseIterable, Identifiable, Sendable, Codable {
    #if DEBUG
    case simulatedS40 = "simulated"
    #endif
    case coreBluetooth = "core_bluetooth"
    case externalAccessory = "external_accessory"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        #if DEBUG
        case .simulatedS40:
            return "Demo Mode"
        #endif
        case .coreBluetooth:
            return "Bluetooth"
        case .externalAccessory:
            return "Bluetooth"
        }
    }

    public var subtitle: String {
        switch self {
        #if DEBUG
        case .simulatedS40:
            return "Interactive device preview"
        #endif
        case .coreBluetooth:
            return "Wireless connection"
        case .externalAccessory:
            return "Wireless connection"
        }
    }
}

/// Session lifecycle state mirrored from core and platform transport.
public enum ConnectionState: String, Sendable, Equatable {
    case disconnected
    case scanning
    case connecting
    case connected
    case reconnecting
    case failed

    public var statusLabel: String {
        switch self {
        case .disconnected: return "Not Connected"
        case .scanning: return "Searching…"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .reconnecting: return "Reconnecting…"
        case .failed: return "Unable to Connect"
        }
    }
}

/// Physical form factor across the Haylou audio lineup.
public enum DeviceFormFactor: String, CaseIterable, Identifiable, Sendable, Codable, Equatable {
    case headset
    case tws
    case openBack

    public var id: String { rawValue }

    public var categoryTitle: String {
        switch self {
        case .headset: return "Over-Ear Headphones"
        case .tws: return "Wireless Earbuds"
        case .openBack: return "Open-Ear Headphones"
        }
    }

    public var symbolName: String {
        switch self {
        case .headset: return "headphones"
        case .tws: return "earbuds"
        case .openBack: return "ear"
        }
    }
}

/// Official Haylou model entry loaded from `core`'s `DeviceRegistry`.
public struct HaylouCatalogModel: Identifiable, Sendable, Equatable {
    public let modelId: UInt16
    public let pid: UInt16
    public let displayName: String
    public let formFactor: DeviceFormFactor
    public let inReleaseCatalog: Bool
    public let capabilities: DeviceCapabilities

    public var id: UInt16 { modelId }

    public init(
        modelId: UInt16,
        pid: UInt16,
        displayName: String,
        formFactor: DeviceFormFactor,
        inReleaseCatalog: Bool = true,
        capabilities: DeviceCapabilities
    ) {
        self.modelId = modelId
        self.pid = pid
        self.displayName = displayName
        self.formFactor = formFactor
        self.inReleaseCatalog = inReleaseCatalog
        self.capabilities = capabilities
    }
}

/// Firmware dialect discovered in air or active on the connected headset.
public enum FirmwareFlavor: String, Sendable, Codable, Equatable {
    case stockHaylou = "stock_haylou"
    case phon = "phon"
}

/// Decoded `"OF"` (`0x464F`) v1 or Service-UUID Phon beacon metadata.
public struct PhonBeaconMetadata: Sendable, Equatable {
    public let beaconVersion: UInt8
    public let modelId: UInt16
    public let protoVersion: UInt8
    public let flags: UInt8
    public let batteryPercent: Int?
    public let featureHintLo16: UInt16
    public let hasServiceUuid: Bool
    public let hasManufacturerBeacon: Bool

    public var isConnectableReady: Bool {
        hasManufacturerBeacon ? ((flags & 0x01) != 0) : hasServiceUuid
    }

    public var isOtaTentativePending: Bool {
        (flags & 0x02) != 0
    }

    public var isCharging: Bool {
        (flags & 0x04) != 0
    }

    public init(
        beaconVersion: UInt8 = 1,
        modelId: UInt16 = 0xFFFF,
        protoVersion: UInt8 = 1,
        flags: UInt8 = 0x01,
        batteryPercent: Int? = nil,
        featureHintLo16: UInt16 = 0,
        hasServiceUuid: Bool = true,
        hasManufacturerBeacon: Bool = false
    ) {
        self.beaconVersion = beaconVersion
        self.modelId = modelId
        self.protoVersion = protoVersion
        self.flags = flags
        self.batteryPercent = batteryPercent
        self.featureHintLo16 = featureHintLo16
        self.hasServiceUuid = hasServiceUuid
        self.hasManufacturerBeacon = hasManufacturerBeacon
    }
}

/// Phon audio transport mode (`0x03`).
public enum PhonAudioMode: UInt8, CaseIterable, Identifiable, Sendable, Equatable {
    case classicLdac = 0
    case classicAacSbc = 1
    case leUnicast = 2
    case auracast = 3

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .classicLdac: return "LDAC Hi-Res"
        case .classicAacSbc: return "AAC / SBC"
        case .leUnicast: return "LE Audio"
        case .auracast: return "Auracast"
        }
    }
}

/// Active Phon DSP audio codec (`phon_device_state_t.codec`, 0..7).
public enum PhonCodec: UInt8, CaseIterable, Identifiable, Sendable, Equatable {
    case idle = 0
    case sbc = 1
    case aac = 2
    case ldac = 3
    case lc3Cis = 4
    case lc3Bis = 5
    case hfpMsbc = 6
    case uacPcm = 7

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .idle: return "Idle"
        case .sbc: return "SBC"
        case .aac: return "AAC"
        case .ldac: return "LDAC"
        case .lc3Cis: return "LC3 CIS"
        case .lc3Bis: return "LC3 BIS"
        case .hfpMsbc: return "HFP mSBC"
        case .uacPcm: return "USB-C Audio (UAC)"
        }
    }

    public var isHighlightedTransport: Bool {
        switch self {
        case .uacPcm, .lc3Cis, .lc3Bis, .ldac: return true
        case .idle, .sbc, .aac, .hfpMsbc: return false
        }
    }

    public static func formatSampleRate(_ hz: Int) -> String? {
        guard hz > 0 else { return nil }
        if hz % 1000 == 0 {
            return "\(hz / 1000) kHz"
        }
        return String(format: "%.1f kHz", Double(hz) / 1000.0)
    }
}

/// Phon Auracast sink state (`phon_device_state_t.auracast_state`, 0..4).
public enum PhonAuracastState: Int, CaseIterable, Identifiable, Sendable, Equatable {
    case idle = 0
    case scanning = 1
    case paSynced = 2
    case codeRequired = 3
    case playing = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .idle: return "Idle"
        case .scanning: return "Scanning"
        case .paSynced: return "PA Synced"
        case .codeRequired: return "Code Required"
        case .playing: return "Playing"
        }
    }
}

/// Encodes a UTF-8 passphrase or 32-character hex string into a 16-byte Auracast Broadcast_Code.
public enum PhonAuracastCodeCodec: Sendable {
    public static func encode(_ rawInput: String) -> Data? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hexCandidate = trimmed
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        if hexCandidate.count == 32, let hexBytes = decodeHex16(hexCandidate) {
            return hexBytes
        }
        var out = Data(rawInput.utf8.prefix(16))
        if out.count < 16 {
            out.append(contentsOf: repeatElement(UInt8(0), count: 16 - out.count))
        }
        return out
    }

    private static func decodeHex16(_ hex: String) -> Data? {
        guard hex.count == 32 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        return Data(bytes)
    }
}

/// Phon audio cues configuration (`0x42` / `0x43`).
public struct PhonCueSettings: Sendable, Equatable {
    public var enabled: Bool
    public var volumePercent: Int
    public var enabledMask: UInt32

    public init(enabled: Bool = true, volumePercent: Int = 60, enabledMask: UInt32 = 0x0000_FFFF) {
        self.enabled = enabled
        self.volumePercent = volumePercent
        self.enabledMask = enabledMask
    }
}

/// Phon negotiated capabilities (`0x05` or synthesized fallback).
public struct PhonCapabilitiesInfo: Sendable, Equatable {
    public let modelId: UInt16
    public let hwRev: UInt8
    public let maxPeqBands: Int
    public let factoryPeqBands: Int
    public let ancDepthLevels: Int
    public let supportedCodecsMask: UInt8
    public let featureFlags: UInt64
    public let synthesizedFallback: Bool

    public init(
        modelId: UInt16 = 0xFFFF,
        hwRev: UInt8 = 1,
        maxPeqBands: Int = 64,
        factoryPeqBands: Int = 10,
        ancDepthLevels: Int = 3,
        supportedCodecsMask: UInt8 = 0x67,
        featureFlags: UInt64 = 0,
        synthesizedFallback: Bool = false
    ) {
        self.modelId = modelId
        self.hwRev = hwRev
        self.maxPeqBands = maxPeqBands
        self.factoryPeqBands = factoryPeqBands
        self.ancDepthLevels = ancDepthLevels
        self.supportedCodecsMask = supportedCodecsMask
        self.featureFlags = featureFlags
        self.synthesizedFallback = synthesizedFallback
    }
}

/// Phon build & dual-bank info (`0x07` `PHON_OP_GET_BUILD_INFO`).
public struct PhonBuildInfo: Sendable, Equatable {
    public var major: UInt8
    public var minor: UInt8
    public var patch: UInt8
    public var isRelease: Bool
    public var isDirty: Bool
    public var activeBank: Int
    public var bank1Valid: Bool
    public var bank2Valid: Bool
    public var bank1Seq: UInt16
    public var bank2Seq: UInt16
    public var versionString: String
    public var modelName: String

    public init(
        major: UInt8 = 0,
        minor: UInt8 = 0,
        patch: UInt8 = 0,
        isRelease: Bool = false,
        isDirty: Bool = false,
        activeBank: Int = 1,
        bank1Valid: Bool = false,
        bank2Valid: Bool = false,
        bank1Seq: UInt16 = 0,
        bank2Seq: UInt16 = 0,
        versionString: String = "",
        modelName: String = ""
    ) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.isRelease = isRelease
        self.isDirty = isDirty
        self.activeBank = activeBank
        self.bank1Valid = bank1Valid
        self.bank2Valid = bank2Valid
        self.bank1Seq = bank1Seq
        self.bank2Seq = bank2Seq
        self.versionString = versionString
        self.modelName = modelName
    }

    public var formattedVersion: String {
        if !versionString.isEmpty {
            return isRelease ? "v\(versionString)" : versionString
        }
        return "\(major).\(minor).\(patch)"
    }
}

/// Phon Auracast broadcast source entry (`0x04`).
public struct PhonAuracastSourceItem: Identifiable, Sendable, Equatable {
    public let broadcastId: UInt32
    public let rssiDbm: Int
    public let encrypted: Bool
    public let broadcastName: String

    public var id: UInt32 { broadcastId }

    public init(broadcastId: UInt32, rssiDbm: Int, encrypted: Bool, broadcastName: String) {
        self.broadcastId = broadcastId
        self.rssiDbm = rssiDbm
        self.encrypted = encrypted
        self.broadcastName = broadcastName
    }
}

/// Smart ANC v2 Quiet Room preset (`0x21` / `0x22`).
public enum PhonQuietRoomMode: UInt8, CaseIterable, Identifiable, Sendable, Equatable {
    case manualGeek = 0
    case deep = 1
    case balanced = 2
    case quietRoom = 3
    case auto = 4

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .manualGeek: return "Geek"
        case .deep: return "Deep"
        case .balanced: return "Balanced"
        case .quietRoom: return "Quiet Room"
        case .auto: return "Auto"
        }
    }
}

/// Smart ANC v2 wind mitigation mode.
public enum PhonWindMode: UInt8, CaseIterable, Identifiable, Sendable, Equatable {
    case off = 0
    case auto = 1
    case manualCut = 2

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Auto"
        case .manualCut: return "Cut"
        }
    }
}

/// Smart ANC v2 hood rustle mitigation mode.
public enum PhonHoodMode: UInt8, CaseIterable, Identifiable, Sendable, Equatable {
    case off = 0
    case auto = 1
    case on = 2

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Auto"
        case .on: return "On"
        }
    }
}

/// Transparency 2.0 profile (`0x21` / `0x22`).
public enum PhonTransProfile: UInt8, CaseIterable, Identifiable, Sendable, Equatable {
    case natural = 0
    case voiceBoost = 1
    case customGain = 2

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .natural: return "Natural"
        case .voiceBoost: return "Voice Boost"
        case .customGain: return "Custom"
        }
    }
}

/// Fit / Seal Calibration command action (`0x24`).
public enum PhonFitCalibAction: UInt8, Sendable, Equatable {
    case getStatus = 0
    case captureRef = 1
    case runCheck = 2
    case setCompCfg = 3
    case resetRef = 4
}

/// Fit / Seal Calibration state (`0x24` rsp byte 0).
public enum PhonFitState: UInt8, Sendable, Equatable {
    case idle = 0
    case capturingRef = 1
    case checking = 2
    case ready = 3
    case noisyEnv = 4
    case ancRequired = 5
    case refMissing = 6
    case error = 7

    public var title: String {
        switch self {
        case .idle: return "Idle"
        case .capturingRef: return "Capturing…"
        case .checking: return "Checking…"
        case .ready: return "Ready"
        case .noisyEnv: return "Noisy Environment"
        case .ancRequired: return "ANC Required"
        case .refMissing: return "Reference Missing"
        case .error: return "Error"
        }
    }
}

/// Smart ANC v2 24-byte wire configuration (`0x21` / `0x22`).
public struct PhonSmartAncConfig: Sendable, Equatable {
    public var quietRoomMode: PhonQuietRoomMode
    public var manualFfQ14: UInt16
    public var manualFbQ14: UInt16
    public var quietMinFbPct: Int
    public var windMode: PhonWindMode
    public var windSens: Int
    public var hoodMode: PhonHoodMode
    public var hoodSens: Int
    public var antiShockEnabled: Bool
    public var antiShockSens: Int
    public var humEnabled: Bool
    public var humIntervalMs: Int
    public var humMaxBoostDbX10: Int
    public var humQX10: Int
    public var transProfile: PhonTransProfile
    public var transGainQ14: UInt16
    public var speakToChatEnabled: Bool
    public var speakSens: Int
    public var speakHoldS: Int
    public var speakDuckPct: Int

    public init(
        quietRoomMode: PhonQuietRoomMode = .auto,
        manualFfQ14: UInt16 = 16384,
        manualFbQ14: UInt16 = 16384,
        quietMinFbPct: Int = 55,
        windMode: PhonWindMode = .auto,
        windSens: Int = 60,
        hoodMode: PhonHoodMode = .auto,
        hoodSens: Int = 60,
        antiShockEnabled: Bool = false,
        antiShockSens: Int = 65,
        humEnabled: Bool = false,
        humIntervalMs: Int = 160,
        humMaxBoostDbX10: Int = 40,
        humQX10: Int = 60,
        transProfile: PhonTransProfile = .natural,
        transGainQ14: UInt16 = 16384,
        speakToChatEnabled: Bool = false,
        speakSens: Int = 60,
        speakHoldS: Int = 6,
        speakDuckPct: Int = 70
    ) {
        self.quietRoomMode = quietRoomMode
        self.manualFfQ14 = manualFfQ14
        self.manualFbQ14 = manualFbQ14
        self.quietMinFbPct = quietMinFbPct
        self.windMode = windMode
        self.windSens = windSens
        self.hoodMode = hoodMode
        self.hoodSens = hoodSens
        self.antiShockEnabled = antiShockEnabled
        self.antiShockSens = antiShockSens
        self.humEnabled = humEnabled
        self.humIntervalMs = humIntervalMs
        self.humMaxBoostDbX10 = humMaxBoostDbX10
        self.humQX10 = humQX10
        self.transProfile = transProfile
        self.transGainQ14 = transGainQ14
        self.speakToChatEnabled = speakToChatEnabled
        self.speakSens = speakSens
        self.speakHoldS = speakHoldS
        self.speakDuckPct = speakDuckPct
    }
}

/// Smart ANC v2 live telemetry (`0x23` and `0x7F` event `0x08`).
public struct PhonSmartAncTelemetry: Sendable, Equatable {
    public var effFfQ14: UInt16
    public var effFbQ14: UInt16
    public var ambientLfDb: Int
    public var ambientHfDb: Int
    public var windLevelPct: Int
    public var hoodLevelPct: Int
    public var humFreqHz: Int
    public var humProminenceDbX10: Int
    public var stateFlags: UInt8
    public var sealScoreLPct: Int
    public var sealScoreRPct: Int
    public var leakLDbX10: Int
    public var leakRDbX10: Int
    public var fitCompLDbX10: Int
    public var fitCompRDbX10: Int
    public var dmaFrames: UInt32

    public var isQuietActive: Bool { (stateFlags & (1 << 0)) != 0 }
    public var isWindMitigating: Bool { (stateFlags & (1 << 1)) != 0 }
    public var isHoodMitigating: Bool { (stateFlags & (1 << 2)) != 0 }
    public var isHumActive: Bool { (stateFlags & (1 << 3)) != 0 }
    public var isSpeakActive: Bool { (stateFlags & (1 << 4)) != 0 }
    public var isFitCompActive: Bool { (stateFlags & (1 << 5)) != 0 }
    public var isFitRefValid: Bool { (stateFlags & (1 << 6)) != 0 }
    public var isShockActive: Bool { (stateFlags & (1 << 7)) != 0 }

    public init(
        effFfQ14: UInt16 = 0,
        effFbQ14: UInt16 = 0,
        ambientLfDb: Int = -60,
        ambientHfDb: Int = -60,
        windLevelPct: Int = 0,
        hoodLevelPct: Int = 0,
        humFreqHz: Int = 0,
        humProminenceDbX10: Int = 0,
        stateFlags: UInt8 = 0,
        sealScoreLPct: Int = 0,
        sealScoreRPct: Int = 0,
        leakLDbX10: Int = 0,
        leakRDbX10: Int = 0,
        fitCompLDbX10: Int = 0,
        fitCompRDbX10: Int = 0,
        dmaFrames: UInt32 = 0
    ) {
        self.effFfQ14 = effFfQ14
        self.effFbQ14 = effFbQ14
        self.ambientLfDb = ambientLfDb
        self.ambientHfDb = ambientHfDb
        self.windLevelPct = windLevelPct
        self.hoodLevelPct = hoodLevelPct
        self.humFreqHz = humFreqHz
        self.humProminenceDbX10 = humProminenceDbX10
        self.stateFlags = stateFlags
        self.sealScoreLPct = sealScoreLPct
        self.sealScoreRPct = sealScoreRPct
        self.leakLDbX10 = leakLDbX10
        self.leakRDbX10 = leakRDbX10
        self.fitCompLDbX10 = fitCompLDbX10
        self.fitCompRDbX10 = fitCompRDbX10
        self.dmaFrames = dmaFrames
    }
}

/// Fit / Seal Calibration 12-byte response (`0x24`).
public struct PhonFitCalibResult: Sendable, Equatable {
    public var fitState: PhonFitState
    public var flags: UInt8
    public var maxBoostDbX10: Int
    public var sealScoreLPct: Int
    public var sealScoreRPct: Int
    public var leakLDbX10: Int
    public var leakRDbX10: Int
    public var appliedCompLDbX10: Int
    public var appliedCompRDbX10: Int

    public var isRefValid: Bool { (flags & (1 << 0)) != 0 }
    public var isCompEnabled: Bool { (flags & (1 << 1)) != 0 }

    public init(
        fitState: PhonFitState = .idle,
        flags: UInt8 = 0,
        maxBoostDbX10: Int = 40,
        sealScoreLPct: Int = 0,
        sealScoreRPct: Int = 0,
        leakLDbX10: Int = 0,
        leakRDbX10: Int = 0,
        appliedCompLDbX10: Int = 0,
        appliedCompRDbX10: Int = 0
    ) {
        self.fitState = fitState
        self.flags = flags
        self.maxBoostDbX10 = maxBoostDbX10
        self.sealScoreLPct = sealScoreLPct
        self.sealScoreRPct = sealScoreRPct
        self.leakLDbX10 = leakLDbX10
        self.leakRDbX10 = leakRDbX10
        self.appliedCompLDbX10 = appliedCompLDbX10
        self.appliedCompRDbX10 = appliedCompRDbX10
    }
}

/// Discovered or selectable Haylou audio device (strictly redacted internal identifier).
public struct DiscoveredHaylouDevice: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let pid: UInt16
    public let modelId: UInt16?
    public let modelName: String
    public let formFactor: DeviceFormFactor
    public let transportKind: ConnectionTransportKind
    public let firmwareFlavor: FirmwareFlavor
    public let phonBeacon: PhonBeaconMetadata?
    public let rssi: Int?
    public let redactedAddress: String

    public init(
        id: String,
        name: String,
        pid: UInt16,
        modelId: UInt16? = nil,
        modelName: String,
        formFactor: DeviceFormFactor,
        transportKind: ConnectionTransportKind,
        firmwareFlavor: FirmwareFlavor = .stockHaylou,
        phonBeacon: PhonBeaconMetadata? = nil,
        rssi: Int? = nil,
        redactedAddress: String = PiiRedactor.redactedMac
    ) {
        self.id = id
        self.name = PiiRedactor.redact(name)
        self.pid = pid
        self.modelId = modelId
        self.modelName = modelName
        self.formFactor = formFactor
        self.transportKind = transportKind
        self.firmwareFlavor = firmwareFlavor
        self.phonBeacon = phonBeacon
        self.rssi = rssi
        self.redactedAddress = PiiRedactor.redact(redactedAddress)
    }

    #if DEBUG
    public static let simulatedS40 = DiscoveredHaylouDevice(
        id: "sim-haylou-s40",
        name: "Haylou S40",
        pid: 0x0022,
        modelId: 18,
        modelName: "Haylou S40",
        formFactor: .headset,
        transportKind: .simulatedS40,
        firmwareFlavor: .stockHaylou,
        rssi: -42,
        redactedAddress: PiiRedactor.redactedMac
    )
    #endif
}

/// Persisted Zero-PII record of the most recently connected physical device for auto-reconnect.
public struct LastDeviceRecord: Codable, Sendable, Equatable {
    public let stableId: String
    public let displayName: String
    public let firmwareFlavor: FirmwareFlavor
    public let transportKind: ConnectionTransportKind

    public init(
        stableId: String,
        displayName: String,
        firmwareFlavor: FirmwareFlavor,
        transportKind: ConnectionTransportKind
    ) {
        self.stableId = PiiRedactor.redact(stableId)
        let cleaned = PiiRedactor.redact(displayName).trimmingCharacters(in: .whitespacesAndNewlines)
        self.displayName = cleaned.isEmpty ? "Haylou Headphones" : cleaned
        self.firmwareFlavor = firmwareFlavor
        self.transportKind = transportKind
    }
}

/// Capability flags populated from `core` `DeviceCapabilities` or negotiated `PhonCapabilities`.
public struct DeviceCapabilities: Sendable, Equatable {
    public var supportsAnc: Bool
    public var supportsTransparency: Bool
    public var supportsAdaptiveAnc: Bool
    public var supportsAncDepth: Bool
    public var supportsWindNoiseReduction: Bool
    public var supportsBuiltInEq: Bool
    public var supportsCustomEq10Band: Bool
    public var supportsSoundMarketEq: Bool
    public var supportsSpatialAudio: Bool
    public var supportsGameMode: Bool
    public var supportsMultipoint: Bool
    public var supportsLdac: Bool
    public var supportsTouchGestures: Bool
    public var supportsTouchSleepMode: Bool
    public var supportsFindMyDevice: Bool
    public var supportsRename: Bool
    public var supportsFactoryReset: Bool
    public var supportsWearDetection: Bool
    public var supportsAutoOffTimer: Bool
    public var supportsDualEarbudBattery: Bool
    public var supportsJieliOta: Bool
    public var isPhon: Bool
    public var maxPeqBands: Int
    public var supportsFactoryCurveToggle: Bool
    public var supportsAudioModeSwitch: Bool
    public var supportsLeAudioUnicast: Bool
    public var supportsAuracastSink: Bool
    public var supportsCustomCues: Bool
    public var supportsSignedDualbankOta: Bool
    public var supportsQuietRoomAnc: Bool
    public var supportsHoodMode: Bool
    public var supportsFitSealCalib: Bool
    public var supportsAntiShockDrc: Bool
    public var supportsHumNotchTracker: Bool
    public var supportsSpeakToChat: Bool
    public var supportsTransparencyProfiles: Bool
    public var supportsBuildInfo: Bool
    public var supportsBankSwitch: Bool
    public var supportsDeviceLogs: Bool
    public var supportedEqPresets: [BuiltInEqPreset]

    public init(
        supportsAnc: Bool = true,
        supportsTransparency: Bool = true,
        supportsAdaptiveAnc: Bool = true,
        supportsAncDepth: Bool = true,
        supportsWindNoiseReduction: Bool = true,
        supportsBuiltInEq: Bool = true,
        supportsCustomEq10Band: Bool = true,
        supportsSoundMarketEq: Bool = true,
        supportsSpatialAudio: Bool = true,
        supportsGameMode: Bool = true,
        supportsMultipoint: Bool = true,
        supportsLdac: Bool = true,
        supportsTouchGestures: Bool = true,
        supportsTouchSleepMode: Bool = false,
        supportsFindMyDevice: Bool = true,
        supportsRename: Bool = true,
        supportsFactoryReset: Bool = true,
        supportsWearDetection: Bool = false,
        supportsAutoOffTimer: Bool = true,
        supportsDualEarbudBattery: Bool = false,
        supportsJieliOta: Bool = true,
        isPhon: Bool = false,
        maxPeqBands: Int = 10,
        supportsFactoryCurveToggle: Bool = false,
        supportsAudioModeSwitch: Bool = false,
        supportsLeAudioUnicast: Bool = false,
        supportsAuracastSink: Bool = false,
        supportsCustomCues: Bool = false,
        supportsSignedDualbankOta: Bool = false,
        supportsQuietRoomAnc: Bool = false,
        supportsHoodMode: Bool = false,
        supportsFitSealCalib: Bool = false,
        supportsAntiShockDrc: Bool = false,
        supportsHumNotchTracker: Bool = false,
        supportsSpeakToChat: Bool = false,
        supportsTransparencyProfiles: Bool = false,
        supportsBuildInfo: Bool = false,
        supportsBankSwitch: Bool = false,
        supportsDeviceLogs: Bool = false,
        supportedEqPresets: [BuiltInEqPreset] = BuiltInEqPreset.defaultS40Presets
    ) {
        self.supportsAnc = supportsAnc
        self.supportsTransparency = supportsTransparency
        self.supportsAdaptiveAnc = supportsAdaptiveAnc
        self.supportsAncDepth = supportsAncDepth
        self.supportsWindNoiseReduction = supportsWindNoiseReduction
        self.supportsBuiltInEq = supportsBuiltInEq
        self.supportsCustomEq10Band = supportsCustomEq10Band
        self.supportsSoundMarketEq = supportsSoundMarketEq
        self.supportsSpatialAudio = supportsSpatialAudio
        self.supportsGameMode = supportsGameMode
        self.supportsMultipoint = supportsMultipoint
        self.supportsLdac = supportsLdac
        self.supportsTouchGestures = supportsTouchGestures
        self.supportsTouchSleepMode = supportsTouchSleepMode
        self.supportsFindMyDevice = supportsFindMyDevice
        self.supportsRename = supportsRename
        self.supportsFactoryReset = supportsFactoryReset
        self.supportsWearDetection = supportsWearDetection
        self.supportsAutoOffTimer = supportsAutoOffTimer
        self.supportsDualEarbudBattery = supportsDualEarbudBattery
        self.supportsJieliOta = supportsJieliOta
        self.isPhon = isPhon
        self.maxPeqBands = maxPeqBands
        self.supportsFactoryCurveToggle = supportsFactoryCurveToggle
        self.supportsAudioModeSwitch = supportsAudioModeSwitch
        self.supportsLeAudioUnicast = supportsLeAudioUnicast
        self.supportsAuracastSink = supportsAuracastSink
        self.supportsCustomCues = supportsCustomCues
        self.supportsSignedDualbankOta = supportsSignedDualbankOta
        self.supportsQuietRoomAnc = supportsQuietRoomAnc
        self.supportsHoodMode = supportsHoodMode
        self.supportsFitSealCalib = supportsFitSealCalib
        self.supportsAntiShockDrc = supportsAntiShockDrc
        self.supportsHumNotchTracker = supportsHumNotchTracker
        self.supportsSpeakToChat = supportsSpeakToChat
        self.supportsTransparencyProfiles = supportsTransparencyProfiles
        self.supportsBuildInfo = supportsBuildInfo
        self.supportsBankSwitch = supportsBankSwitch
        self.supportsDeviceLogs = supportsDeviceLogs
        self.supportedEqPresets = supportedEqPresets
    }

    public var supportsAnySmartAncLab: Bool {
        isPhon && (
            supportsQuietRoomAnc || supportsHoodMode || supportsFitSealCalib
                || supportsAntiShockDrc || supportsHumNotchTracker
                || supportsSpeakToChat || supportsTransparencyProfiles
        )
    }

    public var supportsAnyFirmwareUpdate: Bool {
        supportsJieliOta || supportsSignedDualbankOta
    }

    public var hasEqualizerFeatures: Bool {
        supportsBuiltInEq || supportsCustomEq10Band || supportsSoundMarketEq
    }

    public var hasAudioConnectivityFeatures: Bool {
        supportsSpatialAudio || supportsGameMode || supportsMultipoint || supportsLdac
            || supportsAudioModeSwitch || supportsAuracastSink || supportsCustomCues
    }

    public static let s40Default = DeviceCapabilities()
}

/// Device hardware and firmware identity reported by `core`.
public struct DeviceIdentity: Sendable, Equatable {
    public var bluetoothName: String
    public var modelDisplayName: String
    public var modelCode: String
    public var pid: UInt16
    public var formFactor: DeviceFormFactor
    public var hardwareVersion: String
    public var firmwareVersion: String
    public var chipFamily: String
    public var protocolVersion: UInt8
    public var redactedAddress: String

    public init(
        bluetoothName: String = "Phon Device",
        modelDisplayName: String = "Phon Device",
        modelCode: String = "Phon",
        pid: UInt16 = 0,
        formFactor: DeviceFormFactor = .headset,
        hardwareVersion: String = "1.0",
        firmwareVersion: String = "Unknown",
        chipFamily: String = "Haylou",
        protocolVersion: UInt8 = 0,
        redactedAddress: String = PiiRedactor.redactedMac
    ) {
        self.bluetoothName = PiiRedactor.redact(bluetoothName)
        self.modelDisplayName = PiiRedactor.redact(modelDisplayName)
        self.modelCode = modelCode
        self.pid = pid
        self.formFactor = formFactor
        self.hardwareVersion = hardwareVersion
        self.firmwareVersion = firmwareVersion
        self.chipFamily = chipFamily
        self.protocolVersion = protocolVersion
        self.redactedAddress = PiiRedactor.redact(redactedAddress)
    }
}

/// Battery telemetry supporting both single over-ear headphones and Left / Right / Charging Case earbuds.
public struct BatteryTelemetry: Sendable, Equatable {
    public var headsetPercent: Int?
    public var leftPercent: Int?
    public var rightPercent: Int?
    public var casePercent: Int?
    public var isLeftCharging: Bool
    public var isRightCharging: Bool
    public var isCaseCharging: Bool

    public init(
        headsetPercent: Int? = 85,
        leftPercent: Int? = nil,
        rightPercent: Int? = nil,
        casePercent: Int? = nil,
        isLeftCharging: Bool = false,
        isRightCharging: Bool = false,
        isCaseCharging: Bool = false
    ) {
        self.headsetPercent = headsetPercent
        self.leftPercent = leftPercent
        self.rightPercent = rightPercent
        self.casePercent = casePercent
        self.isLeftCharging = isLeftCharging
        self.isRightCharging = isRightCharging
        self.isCaseCharging = isCaseCharging
    }

    public var minimumPrimaryPercent: Int {
        if let left = leftPercent, let right = rightPercent {
            return min(left, right)
        }
        if let headset = headsetPercent {
            return headset
        }
        return leftPercent ?? rightPercent ?? 0
    }

    public var meetsOtaSafetyThreshold: Bool {
        minimumPrimaryPercent >= 50
    }
}

/// Listening / Noise Control mode matching Apple AirPods terminology.
public enum ListeningMode: Int, CaseIterable, Identifiable, Sendable, Codable {
    case off = 0
    case transparency = 2
    case adaptive = 4
    case noiseCancellation = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .transparency: return "Transparency"
        case .adaptive: return "Adaptive"
        case .noiseCancellation: return "Noise Cancellation"
        }
    }

    public var shortTitle: String {
        switch self {
        case .off: return "Off"
        case .transparency: return "Transparency"
        case .adaptive: return "Adaptive"
        case .noiseCancellation: return "Noise Control"
        }
    }

    public var symbolName: String {
        switch self {
        case .off: return "person.crop.circle"
        case .transparency: return "person.wave.2.fill"
        case .adaptive: return "waveform.badge.magnifyingglass"
        case .noiseCancellation: return "person.crop.circle.badge.minus"
        }
    }
}

/// Three-stage Noise Cancellation strength.
public enum NoiseReductionLevel: Int, CaseIterable, Identifiable, Sendable, Codable {
    case gentle = 1
    case balanced = 2
    case deep = 3

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .gentle: return "Light"
        case .balanced: return "Balanced"
        case .deep: return "Strong"
        }
    }
}

/// Built-in equalizer presets.
public enum BuiltInEqPreset: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case balancedDefault = 0x00
    case vocal = 0x01
    case rock = 0x02
    case classical = 0x03
    case pop = 0x04
    case bass = 0x05
    case subwoofer = 0x06
    case soft = 0x07

    public static let defaultS40Presets: [BuiltInEqPreset] = [
        .balancedDefault, .subwoofer, .rock, .soft, .classical
    ]

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .balancedDefault: return "Balanced"
        case .vocal: return "Clear Vocals"
        case .rock: return "Rock"
        case .classical: return "Classical"
        case .pop: return "Pop"
        case .bass: return "Bass"
        case .subwoofer: return "Bass Boost"
        case .soft: return "Soft"
        }
    }

    public var symbolName: String {
        switch self {
        case .balancedDefault: return "waveform"
        case .vocal: return "mic.fill"
        case .rock: return "guitars.fill"
        case .classical: return "music.quarternote.3"
        case .pop: return "music.note"
        case .bass, .subwoofer: return "speaker.wave.3.fill"
        case .soft: return "leaf.fill"
        }
    }

    public var referenceGainsDb: [Double] {
        switch self {
        case .balancedDefault:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .vocal:
            return [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1]
        case .rock:
            return [4, 3, 1, -1, -2, 0, 2, 3, 4, 3]
        case .classical:
            return [2, 2, 1, 0, 0, 0, 1, 2, 3, 3]
        case .pop:
            return [-1, 1, 3, 4, 2, 0, -1, 1, 2, 2]
        case .bass, .subwoofer:
            return [5, 6, 5, 2, 0, 0, 0, 0, 0, 0]
        case .soft:
            return [1, 1, 0, 0, -1, -2, -2, -1, 0, 1]
        }
    }
}

/// Curated Sound Styles supported by Haylou firmware.
public enum SoundMarketPreset: Int, CaseIterable, Identifiable, Sendable, Codable {
    case vocalClarity = 0
    case warmAcoustic = 1
    case studioMonitor = 2
    case brightTreble = 3

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .vocalClarity: return "Vocal"
        case .warmAcoustic: return "Warm"
        case .studioMonitor: return "Studio"
        case .brightTreble: return "Bright"
        }
    }

    public var subtitle: String {
        switch self {
        case .vocalClarity: return "Clear voices & podcasts"
        case .warmAcoustic: return "Smooth highs & rich tone"
        case .studioMonitor: return "Even, natural balance"
        case .brightTreble: return "Crisp detail & air"
        }
    }
}

/// Active EQ selection category in the UI.
public enum ActiveEqSelection: Sendable, Equatable {
    case builtIn(BuiltInEqPreset)
    case soundMarket(SoundMarketPreset)
    case custom(UUID?)
}

/// Single band of the 10-band equalizer (`31 Hz .. 16 kHz`).
public struct EqualizerBand: Identifiable, Sendable, Codable, Equatable {
    public static let canonicalFrequenciesHz: [Int] = [
        31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000
    ]

    public let index: Int
    public let frequencyHz: Int
    public var gainDb: Double
    public var qFactor: Double

    public var id: Int { index }

    public init(index: Int, frequencyHz: Int, gainDb: Double = 0.0, qFactor: Double = 0.7) {
        self.index = index
        self.frequencyHz = frequencyHz
        self.gainDb = min(max(gainDb, -12.0), 12.0)
        self.qFactor = qFactor
    }

    public var compactFrequencyLabel: String {
        if frequencyHz >= 1000 {
            return "\(frequencyHz / 1000)k"
        }
        return "\(frequencyHz)"
    }

    public var accessibilityFrequencyLabel: String {
        if frequencyHz >= 1000 {
            return "\(frequencyHz / 1000) kilohertz"
        }
        return "\(frequencyHz) hertz"
    }

    public static var flat10Band: [EqualizerBand] {
        canonicalFrequenciesHz.enumerated().map { idx, hz in
            EqualizerBand(index: idx, frequencyHz: hz, gainDb: 0.0, qFactor: 0.7)
        }
    }
}

/// User-saved 10-band Custom EQ profile persisted locally on device.
public struct CustomEqualizerProfile: Identifiable, Sendable, Codable, Equatable {
    public var id: UUID
    public var name: String
    public var gainsDb: [Int8]
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        gainsDb: [Int8],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        var normalized = Array(gainsDb.prefix(10))
        while normalized.count < 10 {
            normalized.append(0)
        }
        self.gainsDb = normalized.map { min(max($0, -12), 12) }
        self.updatedAt = updatedAt
    }
}

/// Spatial Audio mode.
public enum SpatialAudioMode: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case off = 0x02
    case fixed = 0x01
    case headTracked = 0x00

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .fixed: return "Fixed"
        case .headTracked: return "Head Tracked"
        }
    }

    public var symbolName: String {
        switch self {
        case .off: return "speaker.wave.2"
        case .fixed: return "person.spatialaudio.fill"
        case .headTracked: return "person.spatialaudio.stereo.fill"
        }
    }
}

/// Spatial Audio scene.
public enum SpatialAudioScene: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case music = 0x00
    case cinema = 0x01
    case gaming = 0x02

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .music: return "Music"
        case .cinema: return "Cinema"
        case .gaming: return "Games"
        }
    }
}

/// Connected Multipoint peer (`redactedAddress` retained strictly for internal privacy checks, never shown as raw hex in UI).
public struct MultipointPeer: Identifiable, Sendable, Equatable {
    public let id: String
    public let slotIndex: Int
    public let displayName: String
    public let redactedAddress: String
    public let isCurrentHost: Bool

    public init(
        slotIndex: Int,
        displayName: String,
        redactedAddress: String = PiiRedactor.redactedMac,
        isCurrentHost: Bool = false
    ) {
        self.id = "peer-\(slotIndex)"
        self.slotIndex = slotIndex
        self.displayName = PiiRedactor.redact(displayName)
        self.redactedAddress = PiiRedactor.redact(redactedAddress)
        self.isCurrentHost = isCurrentHost
    }
}

/// Earbud / headphone physical control side.
public enum EarSide: Int, CaseIterable, Identifiable, Sendable, Codable {
    case left = 0
    case right = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}

/// Physical touch / button gesture trigger matching `phon_gesture_trigger_t`.
public enum GestureTrigger: Int, CaseIterable, Identifiable, Sendable, Codable {
    case singleTap = 0x00
    case doubleTap = 0x01
    case tripleTap = 0x02
    case longPress = 0x03

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .singleTap: return "Single-Tap"
        case .doubleTap: return "Double-Tap"
        case .tripleTap: return "Triple-Tap"
        case .longPress: return "Press & Hold"
        }
    }
}

/// Assigned touch gesture action forwarded via `core` matching `phon_gesture_action_t`.
public enum GestureAction: Int, CaseIterable, Identifiable, Sendable, Codable {
    case voiceAssistant = 0x00
    case playPause = 0x01
    case previousTrack = 0x02
    case nextTrack = 0x03
    case volumeUp = 0x04
    case volumeDown = 0x05
    case cycleListeningMode = 0x06
    case gameModeToggle = 0x07
    case none = 0xFF

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .voiceAssistant: return "Siri"
        case .playPause: return "Play / Pause"
        case .previousTrack: return "Previous Track"
        case .nextTrack: return "Next Track"
        case .volumeUp: return "Volume Up"
        case .volumeDown: return "Volume Down"
        case .cycleListeningMode: return "Noise Control"
        case .gameModeToggle: return "Game Mode"
        case .none: return "Off"
        }
    }
}

/// Complete touch gesture binding row.
public struct GestureBinding: Identifiable, Sendable, Codable, Equatable {
    public let side: EarSide
    public let trigger: GestureTrigger
    public var action: GestureAction

    public var id: String { "\(side.rawValue)-\(trigger.rawValue)" }

    public init(side: EarSide, trigger: GestureTrigger, action: GestureAction) {
        self.side = side
        self.trigger = trigger
        self.action = action
    }

    /// Empty baseline for touch-capable models before hardware sync fills reported bindings.
    public static var emptyTouchTemplate: [GestureBinding] {
        EarSide.allCases.flatMap { side in
            GestureTrigger.allCases.map { trigger in
                GestureBinding(side: side, trigger: trigger, action: .none)
            }
        }
    }
}

/// Auto-off idle timer setting.
public enum AutoOffTimerOption: Int, CaseIterable, Identifiable, Sendable, Codable {
    case never = 0
    case minutes15 = 15
    case minutes30 = 30
    case minutes60 = 60

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .never: return "Never"
        case .minutes15: return "15 Minutes"
        case .minutes30: return "30 Minutes"
        case .minutes60: return "60 Minutes"
        }
    }
}

/// Individual entry inside a verified firmware package (internal model for tests).
public struct UfwEntrySummary: Identifiable, Sendable, Equatable {
    public let index: Int
    public let name: String
    public let dataOffset: UInt32
    public let dataLength: UInt32
    public let crc16: UInt16
    public let crcValid: Bool

    public var id: Int { index }

    public init(
        index: Int,
        name: String,
        dataOffset: UInt32,
        dataLength: UInt32,
        crc16: UInt16,
        crcValid: Bool
    ) {
        self.index = index
        self.name = name
        self.dataOffset = dataOffset
        self.dataLength = dataLength
        self.crc16 = crc16
        self.crcValid = crcValid
    }
}

/// Bank descriptor verification metadata from `core` (used by unit tests; never rendered as raw hex in consumer UI).
public struct UfwBankDescriptorSummary: Identifiable, Sendable, Equatable {
    public let name: String
    public let headerCrc: UInt16
    public let plaintextCrc: UInt16
    public let ciphertextCrc: UInt16
    public let bankLength: UInt32
    public let sequence: UInt16
    public let isValid: Bool

    public var id: String { name }

    public init(
        name: String,
        headerCrc: UInt16,
        plaintextCrc: UInt16,
        ciphertextCrc: UInt16,
        bankLength: UInt32,
        sequence: UInt16,
        isValid: Bool
    ) {
        self.name = name
        self.headerCrc = headerCrc
        self.plaintextCrc = plaintextCrc
        self.ciphertextCrc = ciphertextCrc
        self.bankLength = bankLength
        self.sequence = sequence
        self.isValid = isValid
    }
}

/// Complete firmware verification result produced by `core`.
public struct UfwVerificationReport: Sendable, Equatable {
    public let fileName: String
    public let fileSizeBytes: Int
    public let isValid: Bool
    public let chipName: String
    public let derivedChipKey: UInt16
    public let formatVersion: UInt16
    public let entryCount: Int
    public let headerCrcValid: Bool
    public let directoryCrcValid: Bool
    public let bankDescriptorsValid: Bool
    public let summaryMessage: String
    public let entries: [UfwEntrySummary]
    public let bankDescriptors: [UfwBankDescriptorSummary]

    public init(
        fileName: String,
        fileSizeBytes: Int,
        isValid: Bool,
        chipName: String,
        derivedChipKey: UInt16,
        formatVersion: UInt16,
        entryCount: Int,
        headerCrcValid: Bool,
        directoryCrcValid: Bool,
        bankDescriptorsValid: Bool,
        summaryMessage: String,
        entries: [UfwEntrySummary] = [],
        bankDescriptors: [UfwBankDescriptorSummary] = []
    ) {
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.isValid = isValid
        self.chipName = chipName
        self.derivedChipKey = derivedChipKey
        self.formatVersion = formatVersion
        self.entryCount = entryCount
        self.headerCrcValid = headerCrcValid
        self.directoryCrcValid = directoryCrcValid
        self.bankDescriptorsValid = bankDescriptorsValid
        self.summaryMessage = summaryMessage
        self.entries = entries
        self.bankDescriptors = bankDescriptors
    }
}

/// Firmware update progress state presented in clean human language.
public enum OtaCoordinatorPhase: Sendable, Equatable {
    case idle
    case primingSppSlot
    case authenticating
    case readingTargetInfo
    case inquiringPackage
    case enteringUpdateMode
    case transferringBlocks(progress: Double, offset: UInt32, total: UInt32)
    case verifyingBankCrc
    case rebootingDevice
    case completed
    case failed(reason: String)

    public var isRunning: Bool {
        switch self {
        case .idle, .completed, .failed:
            return false
        default:
            return true
        }
    }

    /// True only during pre-transfer handshake phases before flash writing begins.
    public var canCancelSafely: Bool {
        switch self {
        case .primingSppSlot, .authenticating, .readingTargetInfo, .inquiringPackage:
            return true
        default:
            return false
        }
    }

    public var title: String {
        switch self {
        case .idle:
            return "Ready to Update"
        case .primingSppSlot:
            return "Preparing Headphones…"
        case .authenticating:
            return "Verifying Connection…"
        case .readingTargetInfo, .inquiringPackage:
            return "Checking Compatibility…"
        case .enteringUpdateMode:
            return "Starting Update…"
        case .transferringBlocks(let progress, _, _):
            let pct = Int((progress * 100.0).rounded())
            return "Installing Update… \(pct)%"
        case .verifyingBankCrc:
            return "Verifying Installation…"
        case .rebootingDevice:
            return "Restarting Headphones…"
        case .completed:
            return "Update Complete"
        case .failed(let reason):
            return reason.isEmpty ? "Update Interrupted" : reason
        }
    }

    public var progressFraction: Double? {
        switch self {
        case .idle: return nil
        case .primingSppSlot: return 0.05
        case .authenticating: return 0.12
        case .readingTargetInfo: return 0.18
        case .inquiringPackage: return 0.24
        case .enteringUpdateMode: return 0.30
        case .transferringBlocks(let p, _, _): return 0.30 + (min(max(p, 0.0), 1.0) * 0.62)
        case .verifyingBankCrc: return 0.95
        case .rebootingDevice: return 0.98
        case .completed: return 1.0
        case .failed: return nil
        }
    }
}

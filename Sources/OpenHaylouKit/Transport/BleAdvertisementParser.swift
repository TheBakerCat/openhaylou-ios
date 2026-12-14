// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import CPhon

/// Parsed Haylou BLE manufacturer-specific advertisement record (`docs/CONNECTION.md` lines 67-102).
/// Delegates wire payload decoding and PID/name matching directly to `CPhon` (`libphon`).
/// Never exposes raw earbud addresses at offsets `9..14` or `16..21` (strictly Zero-PII).
public struct ParsedHaylouAdvertisement: Sendable, Equatable {
    public let companyId: UInt16
    public let matchedModelId: UInt16
    public let productId: UInt8
    public let firmwareFlavor: FirmwareFlavor
    public let phonBeacon: PhonBeaconMetadata?
    public let redactedAddress: String

    public init(
        companyId: UInt16,
        matchedModelId: UInt16,
        productId: UInt8,
        firmwareFlavor: FirmwareFlavor = .stockHaylou,
        phonBeacon: PhonBeaconMetadata? = nil,
        redactedAddress: String = PiiRedactor.redactedMac
    ) {
        self.companyId = companyId
        self.matchedModelId = matchedModelId
        self.productId = productId
        self.firmwareFlavor = firmwareFlavor
        self.phonBeacon = phonBeacon
        self.redactedAddress = PiiRedactor.redact(redactedAddress)
    }
}

public enum BleAdvertisementParser: Sendable {
    /// Parses Phon (`0x464F` / service UUID `50484F4E-5334-3000-0001-000000000000`) first,
    /// falling back to legacy Stock Haylou (`0x534C`) manufacturer data and advertised name lookup.
    public static func parse(
        manufacturerData: Data?,
        serviceUUIDStrings: [String] = [],
        localName: String? = nil
    ) -> ParsedHaylouAdvertisement? {
        let hasPhonUuid = serviceUUIDStrings.contains { uuid in
            uuid.withCString { phon_is_service_uuid($0) }
        }

        if let manufacturerData, manufacturerData.count >= 2 {
            let bytes = [UInt8](manufacturerData)
            let companyId = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
            if companyId == UInt16(PHON_BEACON_MFG_ID) {
                let payload = Array(bytes.dropFirst(2))
                if let phon = parsePhon(
                    manufacturerPayload0x464F: payload,
                    hasPhonServiceUuid: hasPhonUuid,
                    localName: localName
                ) {
                    return phon
                }
            }
        }

        if hasPhonUuid {
            if let phon = parsePhon(
                manufacturerPayload0x464F: [],
                hasPhonServiceUuid: true,
                localName: localName
            ) {
                return phon
            }
        }

        if let manufacturerData {
            return parse(manufacturerData: manufacturerData, localName: localName)
        }
        return parseNameOnly(localName)
    }

    public static func parsePhon(
        manufacturerPayload0x464F: [UInt8],
        hasPhonServiceUuid: Bool,
        localName: String? = nil
    ) -> ParsedHaylouAdvertisement? {
        var cInfo = phon_beacon_info_t()
        let rc: Int32 = manufacturerPayload0x464F.withUnsafeBufferPointer { buf in
            let base = buf.baseAddress
            if let localName {
                return localName.withCString { cName in
                    phon_parse_advertisement(base, buf.count, hasPhonServiceUuid, cName, &cInfo)
                }
            } else {
                return phon_parse_advertisement(base, buf.count, hasPhonServiceUuid, nil, &cInfo)
            }
        }
        guard rc == Int32(PHON_OK.rawValue) else { return nil }

        let unknownModelId = UInt16(PHON_MODEL_UNKNOWN.rawValue)
        let s40ModelId = UInt16(PHON_MODEL_S40.rawValue)
        let effectiveModelId: UInt16
        if cInfo.has_manufacturer_beacon {
            if cInfo.model_id == 0x0040 || cInfo.model_id == s40ModelId {
                effectiveModelId = s40ModelId
            } else if cInfo.model_id == 0 {
                effectiveModelId = isExplicitS40LocalName(localName) ? s40ModelId : unknownModelId
            } else {
                effectiveModelId = cInfo.model_id
            }
        } else {
            effectiveModelId = isExplicitS40LocalName(localName) ? s40ModelId : unknownModelId
        }

        var profile = phon_device_profile_t()
        let resolvedPid: UInt8
        if effectiveModelId != unknownModelId,
           phon_registry_find_by_model(effectiveModelId, &profile) == Int32(PHON_OK.rawValue) {
            resolvedPid = UInt8(truncatingIfNeeded: profile.pid)
        } else {
            resolvedPid = 0
        }

        let beacon = PhonBeaconMetadata(
            beaconVersion: cInfo.beacon_version,
            modelId: effectiveModelId,
            protoVersion: cInfo.proto_version,
            flags: cInfo.beacon_flags,
            batteryPercent: cInfo.battery_percent >= 0 ? Int(cInfo.battery_percent) : nil,
            featureHintLo16: cInfo.feature_hint_lo16,
            hasServiceUuid: cInfo.has_service_uuid,
            hasManufacturerBeacon: cInfo.has_manufacturer_beacon
        )
        return ParsedHaylouAdvertisement(
            companyId: UInt16(PHON_BEACON_MFG_ID),
            matchedModelId: effectiveModelId,
            productId: resolvedPid,
            firmwareFlavor: .phon,
            phonBeacon: beacon,
            redactedAddress: PiiRedactor.redactedMac
        )
    }

    /// Parses CoreBluetooth `CBAdvertisementDataManufacturerDataKey` (which prefixes the 2-byte LE company ID `0x534C`)
    /// by delegating payload parsing and model resolution directly to `phon_parse_ble_advertisement` in `core`.
    public static func parse(manufacturerData: Data, localName: String? = nil) -> ParsedHaylouAdvertisement? {
        guard manufacturerData.count >= 2 else {
            return parseNameOnly(localName)
        }
        let bytes = [UInt8](manufacturerData)
        let companyId = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
        if companyId == UInt16(PHON_BEACON_MFG_ID) {
            return parsePhon(
                manufacturerPayload0x464F: Array(bytes.dropFirst(2)),
                hasPhonServiceUuid: false,
                localName: localName
            )
        }
        guard companyId == UInt16(PHON_BLE_MFG_ID_HAYLOU) else {
            return parseNameOnly(localName)
        }

        let payload = Array(bytes.dropFirst(2))
        var matchedModel: UInt16 = UInt16(PHON_MODEL_UNKNOWN.rawValue)
        var parsedPid: UInt8 = 0

        let rc: Int32 = payload.withUnsafeBufferPointer { buf in
            if let localName {
                return localName.withCString { cName in
                    phon_parse_ble_advertisement(buf.baseAddress, buf.count, cName, &matchedModel, &parsedPid)
                }
            } else {
                return phon_parse_ble_advertisement(buf.baseAddress, buf.count, nil, &matchedModel, &parsedPid)
            }
        }

        guard rc == Int32(PHON_OK.rawValue), matchedModel != UInt16(PHON_MODEL_UNKNOWN.rawValue) else {
            return nil
        }

        return ParsedHaylouAdvertisement(
            companyId: companyId,
            matchedModelId: matchedModel,
            productId: parsedPid,
            redactedAddress: PiiRedactor.redactedMac
        )
    }

    private static func isExplicitS40LocalName(_ localName: String?) -> Bool {
        guard let trimmed = localName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !isLeAudioMediaEndpointName(trimmed) else {
            return false
        }
        let normalized = trimmed
            .lowercased()
            .split { $0.isWhitespace || $0 == "-" || $0 == "_" }
            .joined(separator: "-")
        return normalized == "s40"
            || normalized == "phon-s40"
            || normalized == "haylou-s40"
            || normalized == "s40-anc"
    }

    public static func isLeAudioMediaEndpointName(_ localName: String?) -> Bool {
        guard let trimmed = localName?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return false
        }
        let upper = trimmed.uppercased()
        return upper.contains("PHON-S40 LE") || upper.hasSuffix(" LE") || upper.hasSuffix("-LE") || upper.hasSuffix("_LE")
    }

    /// Fallback advertised-name lookup delegated directly to `phon_registry_identify` in `core`.
    public static func matchKnownAdvertisedName(_ localName: String?) -> UInt8? {
        guard let name = localName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              !isLeAudioMediaEndpointName(name) else {
            return nil
        }
        var profile = phon_device_profile_t()
        let rc = name.withCString { cStr in
            phon_registry_identify(-1, cStr, &profile)
        }
        guard rc == Int32(PHON_OK.rawValue) else { return nil }
        return UInt8(truncatingIfNeeded: profile.pid)
    }

    private static func parseNameOnly(_ localName: String?) -> ParsedHaylouAdvertisement? {
        guard let name = localName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              !isLeAudioMediaEndpointName(name) else {
            return nil
        }
        var profile = phon_device_profile_t()
        let rc = name.withCString { cStr in
            phon_registry_identify(-1, cStr, &profile)
        }
        guard rc == Int32(PHON_OK.rawValue) else { return nil }
        return ParsedHaylouAdvertisement(
            companyId: UInt16(PHON_BLE_MFG_ID_HAYLOU),
            matchedModelId: profile.model_id,
            productId: UInt8(truncatingIfNeeded: profile.pid),
            redactedAddress: PiiRedactor.redactedMac
        )
    }
}

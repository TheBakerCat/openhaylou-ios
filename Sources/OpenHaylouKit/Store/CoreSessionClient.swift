// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import os
import CPhon

/// Error surfaced when `CPhon` (`cphon/c_api.h`) returns a non-zero `phon_error_code_t`.
public struct OpenHaylouCoreError: LocalizedError, Sendable, Equatable {
    public let code: Int32
    public let message: String

    public init(code: Int32, message: String) {
        self.code = code
        let cleaned = PiiRedactor.redact(message).trimmingCharacters(in: .whitespacesAndNewlines)
        self.message = cleaned.isEmpty ? "Couldn't complete headphone action." : cleaned
    }

    public init(code: Int32, client: OpaquePointer? = nil) {
        self.code = code
        if let client, let cDetail = phon_openhaylou_client_last_error(client) {
            let detail = String(cString: cDetail)
            if !detail.isEmpty {
                self.message = PiiRedactor.redact(detail)
                return
            }
        }
        if let cName = phon_error_string(code) {
            self.message = PiiRedactor.redact(String(cString: cName))
        } else {
            self.message = "Couldn't complete headphone action."
        }
    }

    public var errorDescription: String? { message }
}

/// Production `OpenHaylouCoreClient` backed 100% by C99 FFI (`CPhon` -> `cphon/c_api.h`).
/// Zero wire protocol encoding or decoding is duplicated in Swift.
public final class CPhonCoreClient: OpenHaylouCoreClient, @unchecked Sendable {
    public struct PhonExtendedSyncUpdate: Sendable {
        public var psychoacoustics: PsychoacousticsSettings?
        public var convolver: ConvolverSettings?
        public var peripherals: PeripheralsSettings?
        public var multipoint: MultipointSettings?
        public var pairingProto: PairingProtoSettings?
        public var findMy: FindMySettings?
        public var peqFlags: UInt8?
        public var lastMutationRolledBack: Bool = false
        public var lastErrorMessage: String?
    }

    private final class StateCallbackBox: @unchecked Sendable {
        let lock = NSLock()
        var handler: (@Sendable (CoreSessionSnapshot) -> Void)?
        var multipointHandler: (@Sendable (MultipointSettings) -> Void)?
        var extendedObserver: (@Sendable (PhonExtendedSyncUpdate) -> Void)?
        weak var weakClient: CPhonCoreClient?
        var phonClient: OpaquePointer?
        var lastMultipoint: MultipointSettings?
        var lastStateRevision: UInt64 = 0
        var cachedCapabilities: DeviceCapabilities = .s40Default
        var cachedModelDisplayName: String = "Haylou S40"
        var cachedModelCode: String = "S40"
        var cachedFormFactor: DeviceFormFactor = .headset
    }

    private final class PlatformTransportBox: @unchecked Sendable {
        let transport: OpenHaylouPlatformTransport
        private let lock = NSLock()
        private var channelConnected: [Bool] = [true, false, false, false, false]
        private var otaCancelled: Bool = false
        private var cTransportPtr: OpaquePointer?

        init(transport: OpenHaylouPlatformTransport) {
            self.transport = transport
        }

        func attachCTransport(_ ptr: OpaquePointer) {
            lock.withLock {
                cTransportPtr = ptr
            }
        }

        func detachCTransport() {
            lock.withLock {
                cTransportPtr = nil
                otaCancelled = true
                channelConnected = [false, false, false, false, false]
            }
        }

        func resetOtaCancelled() {
            lock.withLock {
                otaCancelled = false
            }
        }

        func markOtaCancelled() {
            lock.withLock {
                otaCancelled = true
                if channelConnected.indices.contains(1) { channelConnected[1] = false }
                if channelConnected.indices.contains(2) { channelConnected[2] = false }
            }
        }

        func isOtaCancelled() -> Bool {
            lock.withLock { otaCancelled }
        }

        func setChannelConnected(_ channel: UInt8, _ value: Bool) {
            lock.withLock {
                let idx = Int(channel)
                if channelConnected.indices.contains(idx) {
                    channelConnected[idx] = value
                }
            }
        }

        func isChannelConnected(_ channel: UInt8) -> Bool {
            lock.withLock {
                let idx = Int(channel)
                guard channelConnected.indices.contains(idx) else { return false }
                return channelConnected[idx]
            }
        }

        func currentTransportPointer() -> OpaquePointer? {
            lock.withLock { cTransportPtr }
        }

        func currentDeliveryTarget(for inboundData: Data) -> (ptr: OpaquePointer, channel: UInt8)? {
            lock.withLock {
                guard let ptr = cTransportPtr else { return nil }
                let phonActive = channelConnected.indices.contains(3) && channelConnected[3]
                let isPhonFrame = inboundData.count >= 9
                    && inboundData[0] == 0x50
                    && inboundData[1] == 0x48
                    && inboundData[2] == 0x01
                if phonActive || isPhonFrame {
                    return (ptr, UInt8(PHON_CHANNEL_PHON_GATT.rawValue))
                }
                let rcspActive = channelConnected[1] || channelConnected[2]
                let isCompleteControlFrame = inboundData.count >= 12
                    && inboundData[0] == 0xAA
                    && inboundData[1] == 0xBB
                    && inboundData[2] == 0xCC
                    && inboundData[inboundData.count - 3] == 0xDD
                    && inboundData[inboundData.count - 2] == 0xEE
                    && inboundData[inboundData.count - 1] == 0xFF
                let hasRcspHeader = inboundData.count >= 4
                    && inboundData[0] == 0xFE
                    && inboundData[1] == 0xDC
                    && inboundData[2] == 0xBA

                if (rcspActive && !isCompleteControlFrame) || hasRcspHeader {
                    return (ptr, UInt8(PHON_CHANNEL_RCSP_SPP.rawValue))
                }
                return (ptr, UInt8(PHON_CHANNEL_OPENHAYLOU_RFCOMM.rawValue))
            }
        }
    }

    private final class OtaProgressBox: @unchecked Sendable {
        let onProgress: @Sendable (OtaCoordinatorPhase) -> Void
        private let lock = NSLock()
        private var lastLoggedPhaseRaw: UInt32 = 0xFFFF
        private var lastLoggedQuarter: Int = -1
        private var lastFailureDetail: String?

        init(onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void) {
            self.onProgress = onProgress
        }

        func recordFailureIfNeeded(_ p: phon_rcsp_ota_progress_t) {
            guard UInt32(p.phase) == PHON_RCSP_OTA_FAILED.rawValue else { return }
            let msg = PiiRedactor.redact(CPhonCoreClient.stringFromCTuple(p.message))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !msg.isEmpty else { return }
            lock.withLock {
                lastFailureDetail = msg
            }
        }

        func latestFailureDetail() -> String? {
            lock.withLock { lastFailureDetail }
        }

        func logTransitionIfNeeded(_ p: phon_rcsp_ota_progress_t) {
            let phaseRaw = UInt32(p.phase)
            let quarter = Int(min(max(p.percent, 0), 100) / 25.0)
            let shouldLog: Bool = lock.withLock {
                if phaseRaw == PHON_RCSP_OTA_TRANSFERRING_BLOCKS.rawValue {
                    if lastLoggedPhaseRaw != phaseRaw || quarter > lastLoggedQuarter {
                        lastLoggedPhaseRaw = phaseRaw
                        lastLoggedQuarter = quarter
                        return true
                    }
                    return false
                }
                if lastLoggedPhaseRaw != phaseRaw {
                    lastLoggedPhaseRaw = phaseRaw
                    return true
                }
                return false
            }
            guard shouldLog else { return }
            let safeDetail = PiiRedactor.redact(CPhonCoreClient.stringFromCTuple(p.message))
            if phaseRaw == PHON_RCSP_OTA_FAILED.rawValue || phaseRaw == PHON_RCSP_OTA_CANCELLED.rawValue {
                CPhonCoreClient.otaLogger.warning(
                    "OTA phase=\(phaseRaw, privacy: .public) detail=\(safeDetail, privacy: .public)"
                )
            } else if phaseRaw == PHON_RCSP_OTA_TRANSFERRING_BLOCKS.rawValue {
                let pct = Int(p.percent.rounded())
                CPhonCoreClient.otaLogger.info(
                    "OTA transfer progress=\(pct, privacy: .public)% (\(p.bytes_transferred, privacy: .public)/\(p.total_bytes, privacy: .public) B)"
                )
            } else {
                CPhonCoreClient.otaLogger.info(
                    "OTA phase=\(phaseRaw, privacy: .public) detail=\(safeDetail, privacy: .public)"
                )
            }
        }
    }

    private static let otaLogger = Logger(subsystem: "org.openhaylou.ios", category: "OpenHaylouOta")

    public static var coreLibraryVersion: String {
        guard let cVer = phon_version_string() else { return "0.1.0" }
        return String(cString: cVer)
    }

    private let workerQueue = DispatchQueue(label: "org.openhaylou.ios.core-session", qos: .userInitiated)
    private let otaQueue = DispatchQueue(label: "org.openhaylou.ios.core-ota", qos: .userInitiated)
    private let rxQueue = DispatchQueue(label: "org.openhaylou.ios.core-rx", qos: .userInitiated)
    private let handleLock = NSLock()
    private let adapterLifecycleLock = NSLock()
    private let stateBox = StateCallbackBox()

    private var clientPtr: OpaquePointer?
    private var phonClientPtr: OpaquePointer?
    private var simTransportPtr: OpaquePointer?
    private var customTransportPtr: OpaquePointer?
    private var retainedPlatformBox: Unmanaged<PlatformTransportBox>?
    private var phonModelId: UInt16 = UInt16(PHON_MODEL_UNKNOWN.rawValue)
    private var phonDeviceName: String = "Phon Device"
    private var phonCachedCaps: [String: PhonCapabilitiesInfo] = [:]
    private var phonActiveCaps: PhonCapabilitiesInfo?
    private var phonLastCues: PhonCueSettings = PhonCueSettings()
    private var phonLastBands: [Int8] = Array(repeating: 0, count: 10)
    private var phonFactoryCompEnabled: Bool = true
    private var phonLastSmartAncConfig: PhonSmartAncConfig = PhonSmartAncConfig()
    private var phonLastSmartAncTelemetry: PhonSmartAncTelemetry = PhonSmartAncTelemetry()
    private var phonLastFitCalib: PhonFitCalibResult = PhonFitCalibResult()
    private var phonFitCompEnabled: Bool = true
    private var phonFitMaxBoostDbX10: Int = 40
    private var phonLastWearDetection: Bool = true
    private var phonBuildInfo: PhonBuildInfo?

    private var lastSpatialModeRaw: UInt8 = UInt8(PHON_SPATIAL_OFF.rawValue)
    private var lastSpatialSceneRaw: UInt8 = UInt8(PHON_SCENE_MUSIC.rawValue)

    public init() {
        workerQueue.setSpecific(key: Self.queueKey, value: 1)
    }

    deinit {
        teardownHandlesSync()
    }

    // MARK: - Universal Haylou Model Registry

    public func catalogModels() -> [HaylouCatalogModel] {
        let count = phon_registry_count()
        var results: [HaylouCatalogModel] = []
        results.reserveCapacity(count)
        for idx in 0..<count {
            var profile = phon_device_profile_t()
            if phon_registry_get_at(idx, &profile) == Int32(PHON_OK.rawValue) {
                let name = Self.stringFromCTuple(profile.display_name)
                results.append(
                    HaylouCatalogModel(
                        modelId: profile.model_id,
                        pid: profile.pid,
                        displayName: name.isEmpty ? "Haylou Audio" : name,
                        formFactor: Self.mapProfileFormFactor(profile),
                        inReleaseCatalog: profile.in_release_catalog,
                        capabilities: Self.mapCapabilities(profile.capabilities)
                    )
                )
            }
        }
        return results
    }

    public func resolveModel(pid: UInt16) -> (name: String, formFactor: DeviceFormFactor, capabilities: DeviceCapabilities) {
        guard pid != 0 else {
            return ("Phon Device", .headset, .s40Default)
        }
        var profile = phon_device_profile_t()
        var rc = phon_registry_find_by_pid(pid, &profile)
        if rc != Int32(PHON_OK.rawValue) {
            rc = phon_registry_find_by_model(UInt16(PHON_MODEL_S40.rawValue), &profile)
        }
        guard rc == Int32(PHON_OK.rawValue) else {
            return ("Haylou Headphones", .headset, .s40Default)
        }
        let display = Self.stringFromCTuple(profile.display_name)
        let form = Self.mapProfileFormFactor(profile)
        let caps = Self.mapCapabilities(profile.capabilities)
        return (display.isEmpty ? "Haylou S40" : display, form, caps)
    }

    public func allRegisteredModels() -> [(modelId: UInt16, pid: UInt16, name: String, formFactor: DeviceFormFactor)] {
        catalogModels().map { ($0.modelId, $0.pid, $0.displayName, $0.formFactor) }
    }

    public func setStateObserver(_ observer: (@Sendable (CoreSessionSnapshot) -> Void)?) {
        stateBox.lock.withLock {
            stateBox.handler = observer
        }
    }

    // MARK: - Connection Lifecycle

    #if DEBUG
    public func connectSimulatedS40() async throws -> CoreSessionSnapshot {
        try await connectSimulatedModel(modelId: UInt16(PHON_MODEL_S40.rawValue))
    }

    public func connectSimulatedModel(modelId: UInt16) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            self.teardownHandlesLocked()

            guard let sim = phon_transport_create_simulated_by_model_id(modelId) else {
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }
            guard let client = phon_openhaylou_client_create(sim) else {
                phon_transport_destroy(sim)
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }
            self.handleLock.withLock {
                self.simTransportPtr = sim
                self.clientPtr = client
            }
            self.installStateCallbackLocked(client: client)

            let rc = phon_openhaylou_client_connect(
                client,
                PHON_REDACTED_MAC,
                modelId,
                true
            )
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc, client: client)
            }
            return try self.readSnapshotLocked(client: client)
        }
    }
    #endif

    public func attachPlatformTransport(
        _ transport: OpenHaylouPlatformTransport,
        pid: UInt16,
        deviceName: String
    ) async throws -> CoreSessionSnapshot {
        try await runOnWorker { [self] in
            self.teardownHandlesLocked()

            let box = PlatformTransportBox(transport: transport)
            let retained = Unmanaged.passRetained(box)

            var callbacks = phon_transport_callbacks_t()
            callbacks.user_data = retained.toOpaque()
            callbacks.connect = { userData, channel, _, _ in
                guard let userData else { return Int32(PHON_ERR_INVALID_ARG.rawValue) }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                let isRcsp = channel == UInt8(PHON_CHANNEL_RCSP_SPP.rawValue)
                    || channel == UInt8(PHON_CHANNEL_RCSP_BLE.rawValue)
                if isRcsp && platformBox.isOtaCancelled() {
                    return Int32(PHON_ERR_CANCELLED.rawValue)
                }
                platformBox.setChannelConnected(channel, true)
                return Int32(PHON_OK.rawValue)
            }
            callbacks.disconnect = { userData, channel in
                guard let userData else { return }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                platformBox.setChannelConnected(channel, false)
            }
            callbacks.is_connected = { userData, channel in
                guard let userData else { return false }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                return platformBox.isChannelConnected(channel)
            }
            callbacks.prime_spp = { userData, _ in
                guard let userData else { return Int32(PHON_ERR_INVALID_ARG.rawValue) }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                if platformBox.isOtaCancelled() {
                    return Int32(PHON_ERR_CANCELLED.rawValue)
                }
                return Int32(PHON_OK.rawValue)
            }
            callbacks.write = { userData, channel, dataPtr, len in
                guard let userData, let dataPtr else { return Int32(PHON_ERR_INVALID_ARG.rawValue) }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                let isRcsp = channel == UInt8(PHON_CHANNEL_RCSP_SPP.rawValue)
                    || channel == UInt8(PHON_CHANNEL_RCSP_BLE.rawValue)
                if isRcsp && platformBox.isOtaCancelled() {
                    return Int32(PHON_ERR_CANCELLED.rawValue)
                }
                let payload = Data(bytes: dataPtr, count: len)
                do {
                    try platformBox.transport.write(payload, channel: channel)
                    return Int32(PHON_OK.rawValue)
                } catch {
                    return Int32(PHON_ERR_TRANSPORT.rawValue)
                }
            }

            let adapterName = transport.kind.rawValue
            guard let cTransport = adapterName.withCString({ phon_transport_create_callbacks($0, callbacks) }) else {
                retained.release()
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }

            guard let client = phon_openhaylou_client_create(cTransport) else {
                phon_transport_destroy(cTransport)
                retained.release()
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }

            box.attachCTransport(cTransport)
            self.handleLock.withLock {
                self.retainedPlatformBox = retained
                self.customTransportPtr = cTransport
                self.clientPtr = client
            }
            self.installStateCallbackLocked(client: client)

            let rxQueue = self.rxQueue
            transport.setInboundHandler { [weak box] inboundData in
                guard let box else { return }
                rxQueue.async {
                    guard let target = box.currentDeliveryTarget(for: inboundData) else { return }
                    inboundData.withUnsafeBytes { rawBuf in
                        guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
                        phon_transport_deliver_rx(target.ptr, target.channel, base, inboundData.count)
                    }
                }
            }

            var matchedProfile = phon_device_profile_t()
            let idRc = deviceName.withCString { cName in
                phon_registry_identify(Int32(pid), cName, &matchedProfile)
            }
            let modelHint: UInt16 = (idRc == Int32(PHON_OK.rawValue))
                ? matchedProfile.model_id
                : UInt16(PHON_MODEL_S40.rawValue)

            let rc = phon_openhaylou_client_connect(client, PHON_REDACTED_MAC, modelHint, false)
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc, client: client)
            }
            return try self.readSnapshotLocked(client: client)
        }
    }

    #if DEBUG
    public func connectSimulatedPhon() async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            self.teardownHandlesLocked()
            guard let sim = phon_transport_create_simulated_s40() else {
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }
            guard let ofClient = phon_gatt_client_create(sim) else {
                phon_transport_destroy(sim)
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }
            self.handleLock.withLock {
                self.simTransportPtr = sim
                self.phonClientPtr = ofClient
                self.phonModelId = UInt16(PHON_MODEL_S40.rawValue)
                self.phonDeviceName = "Phon-S40"
                self.phonLastBands = Array(repeating: 0, count: 10)
            }
            self.registerPhonSnapshotCallbackLocked(client: ofClient)
            let rc = "Phon-S40-Sim".withCString { phon_gatt_connect(ofClient, $0) }
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc)
            }
            return try self.negotiateAndReadPhonSnapshotLocked(
                client: ofClient,
                cacheKey: "sim-phon-s40",
                fallbackModelId: UInt16(PHON_MODEL_S40.rawValue)
            )
        }
    }
    #endif

    public func attachPhonTransport(
        _ transport: OpenHaylouPlatformTransport,
        modelId: UInt16,
        deviceName: String
    ) async throws -> CoreSessionSnapshot {
        try await runOnWorker { [self] in
            self.teardownHandlesLocked()

            let box = PlatformTransportBox(transport: transport)
            let retained = Unmanaged.passRetained(box)

            var callbacks = phon_transport_callbacks_t()
            callbacks.user_data = retained.toOpaque()
            callbacks.connect = { userData, channel, _, _ in
                guard let userData else { return Int32(PHON_ERR_INVALID_ARG.rawValue) }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                platformBox.setChannelConnected(channel, true)
                return Int32(PHON_OK.rawValue)
            }
            callbacks.disconnect = { userData, channel in
                guard let userData else { return }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                platformBox.setChannelConnected(channel, false)
            }
            callbacks.is_connected = { userData, channel in
                guard let userData else { return false }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                return platformBox.isChannelConnected(channel)
            }
            callbacks.write = { userData, channel, dataPtr, len in
                guard let userData, let dataPtr else { return Int32(PHON_ERR_INVALID_ARG.rawValue) }
                let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(userData).takeUnretainedValue()
                let payload = Data(bytes: dataPtr, count: len)
                do {
                    try platformBox.transport.write(payload, channel: channel)
                    return Int32(PHON_OK.rawValue)
                } catch {
                    return Int32(PHON_ERR_TRANSPORT.rawValue)
                }
            }

            let adapterName = "Phon-" + transport.kind.rawValue
            guard let cTransport = adapterName.withCString({ phon_transport_create_callbacks($0, callbacks) }) else {
                retained.release()
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }
            guard let ofClient = phon_gatt_client_create(cTransport) else {
                phon_transport_destroy(cTransport)
                retained.release()
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_TRANSPORT.rawValue))
            }

            box.attachCTransport(cTransport)
            self.handleLock.withLock {
                self.retainedPlatformBox = retained
                self.customTransportPtr = cTransport
                self.phonClientPtr = ofClient
                let trimmedName = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
                self.phonModelId = modelId
                self.phonDeviceName = trimmedName.isEmpty ? "Phon Device" : trimmedName
                self.phonLastBands = Array(repeating: 0, count: 10)
            }

            let rxQueue = self.rxQueue
            transport.setInboundHandler { [weak box] inboundData in
                guard let box else { return }
                rxQueue.async {
                    guard let target = box.currentDeliveryTarget(for: inboundData) else { return }
                    inboundData.withUnsafeBytes { rawBuf in
                        guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
                        phon_transport_deliver_rx(target.ptr, target.channel, base, inboundData.count)
                    }
                }
            }

            phon_gatt_set_cached_read_callback(
                ofClient,
                { ctxPtr in
                    guard let ctxPtr else { return }
                    let platformBox = Unmanaged<PlatformTransportBox>.fromOpaque(ctxPtr).takeUnretainedValue()
                    platformBox.transport.readCachedCommandResponse()
                },
                retained.toOpaque(),
                450
            )
            self.registerPhonSnapshotCallbackLocked(client: ofClient)

            let cacheKey = "\(transport.kind.rawValue)-\(modelId)-\(deviceName)"
            let rc = cacheKey.withCString { phon_gatt_connect(ofClient, $0) }
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc)
            }
            return try self.negotiateAndReadPhonSnapshotLocked(
                client: ofClient,
                cacheKey: cacheKey,
                fallbackModelId: modelId
            )
        }
    }

    public func disconnect() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            workerQueue.async {
                self.teardownHandlesLocked()
                continuation.resume()
            }
        }
    }

    public func refreshAllState() async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            if let ofClient = self.handleLock.withLock({ self.phonClientPtr }) {
                return try self.readPhonSnapshotLocked(client: ofClient)
            }
            let client = try self.requireClientLocked()
            var outState = phon_openhaylou_state_t()
            let rc = phon_openhaylou_client_sync_full_state(client, &outState)
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc, client: client)
            }
            return try self.readSnapshotLocked(client: client)
        }
    }

    #if DEBUG
    // MARK: - Simulated Hardware Triggers (for Unit Tests)

    public func triggerSimulatedAncHardwareButton() async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let client = try self.requireClientLocked()
            if let sim = self.simTransportPtr {
                phon_simulated_s40_press_anc_button(sim)
            }
            return try self.readSnapshotLocked(client: client)
        }
    }

    public func setSimulatedBatteries(
        singlePct: UInt8,
        leftPct: UInt8 = 0,
        rightPct: UInt8 = 0,
        casePct: UInt8 = 0
    ) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let client = try self.requireClientLocked()
            if let sim = self.simTransportPtr {
                phon_simulated_s40_set_batteries(sim, singlePct, leftPct, rightPct, casePct)
                _ = phon_openhaylou_client_refresh_battery(client)
            }
            return try self.readSnapshotLocked(client: client)
        }
    }
    #endif

    // MARK: - Listening Mode & Ambient

    public func setListeningMode(_ mode: ListeningMode) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            if let ofClient = self.handleLock.withLock({ self.phonClientPtr }) {
                var st = phon_device_state_t()
                var devStatus: UInt8 = 0
                let getRc = phon_gatt_get_state(ofClient, &st, 3000, &devStatus)
                let depth: UInt8 = (getRc == Int32(PHON_OK.rawValue) && st.anc_depth >= 1 && st.anc_depth <= 3) ? st.anc_depth : 3
                let wind = (getRc == Int32(PHON_OK.rawValue)) ? st.wind_noise_cancel : false
                let wireMode: UInt8 = switch mode {
                case .off: 0
                case .noiseCancellation: 1
                case .transparency: 2
                case .adaptive: 3
                }
                let rc = phon_gatt_set_anc(ofClient, wireMode, depth, wind, 3000, &devStatus)
                guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
                return try self.readPhonSnapshotLocked(client: ofClient)
            }
            let client = try self.requireClientLocked()
            let rc = phon_openhaylou_client_set_anc_mode(client, UInt8(mode.rawValue))
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc, client: client) }
            return try self.readSnapshotLocked(client: client)
        }
    }

    public func setAncLevel(_ level: NoiseReductionLevel) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            if let ofClient = self.handleLock.withLock({ self.phonClientPtr }) {
                var st = phon_device_state_t()
                var devStatus: UInt8 = 0
                let getRc = phon_gatt_get_state(ofClient, &st, 3000, &devStatus)
                let curMode: UInt8 = (getRc == Int32(PHON_OK.rawValue) && st.anc_mode <= 3) ? st.anc_mode : 1
                let wind = (getRc == Int32(PHON_OK.rawValue)) ? st.wind_noise_cancel : false
                let phonDepth: UInt8 = switch level {
                case .gentle: 1
                case .balanced: 2
                case .deep: 3
                }
                let rc = phon_gatt_set_anc(ofClient, curMode, phonDepth, wind, 3000, &devStatus)
                guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
                return try self.readPhonSnapshotLocked(client: ofClient)
            }
            let wireDepth: UInt8 = switch level {
            case .gentle: UInt8(PHON_OH_ANC_DEPTH_LOW.rawValue)
            case .balanced: UInt8(PHON_OH_ANC_DEPTH_MEDIUM.rawValue)
            case .deep: UInt8(PHON_OH_ANC_DEPTH_HIGH.rawValue)
            }
            let client = try self.requireClientLocked()
            let rc = phon_openhaylou_client_set_anc_depth(client, wireDepth)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc, client: client) }
            return try self.readSnapshotLocked(client: client)
        }
    }

    public func setWindNoiseReduction(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            if let ofClient = self.handleLock.withLock({ self.phonClientPtr }) {
                var st = phon_device_state_t()
                var devStatus: UInt8 = 0
                let getRc = phon_gatt_get_state(ofClient, &st, 3000, &devStatus)
                let curMode: UInt8 = (getRc == Int32(PHON_OK.rawValue) && st.anc_mode <= 3) ? st.anc_mode : 1
                let depth: UInt8 = (getRc == Int32(PHON_OK.rawValue) && st.anc_depth >= 1 && st.anc_depth <= 3) ? st.anc_depth : 3
                let rc = phon_gatt_set_anc(ofClient, curMode, depth, enabled, 3000, &devStatus)
                guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
                return try self.readPhonSnapshotLocked(client: ofClient)
            }
            let client = try self.requireClientLocked()
            let rc = phon_openhaylou_client_set_wind_noise_reduction(client, enabled)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc, client: client) }
            return try self.readSnapshotLocked(client: client)
        }
    }

    // MARK: - Equalizer & Sound Presets

    public func setBuiltInEqPreset(_ preset: BuiltInEqPreset) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            phon_openhaylou_client_set_eq_preset(client, preset.rawValue)
        }
    }

    public func setSoundMarketPreset(_ preset: SoundMarketPreset) async throws -> CoreSessionSnapshot {
        let modeByte: UInt8
        switch preset {
        case .vocalClarity: modeByte = UInt8(PHON_MARKET_MODE_6.rawValue)
        case .warmAcoustic: modeByte = UInt8(PHON_MARKET_MODE_7.rawValue)
        case .studioMonitor: modeByte = UInt8(PHON_MARKET_MODE_8.rawValue)
        case .brightTreble: modeByte = UInt8(PHON_MARKET_MODE_9.rawValue)
        }
        return try await runClientMutation { client in
            phon_openhaylou_client_set_sound_market_preset(client, modeByte)
        }
    }

    public func setCustomEqualizerGains(_ gainsDb: [Int8]) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            if let ofClient = self.handleLock.withLock({ self.phonClientPtr }) {
                var freqs = [UInt16](repeating: 0, count: Int(PHON_EQ_BAND_COUNT))
                freqs.withUnsafeMutableBufferPointer { phon_s40_band_frequencies($0.baseAddress) }
                var bands: [phon_peq_band_t] = []
                let count = min(Int(PHON_EQ_BAND_COUNT), gainsDb.count)
                bands.reserveCapacity(count)
                for idx in 0..<count {
                    bands.append(
                        Self.makeCPeqBand(
                            index: idx,
                            enabled: true,
                            type: 0,
                            frequencyHz: Float(freqs[idx]),
                            q: 1.0,
                            gainDb: Float(gainsDb[idx]),
                            layer: .user
                        )
                    )
                }
                var devStatus: UInt8 = 0
                let setRc = bands.withUnsafeBufferPointer { buf in
                    phon_gatt_set_peq_bands(ofClient, buf.baseAddress, buf.count, 3000, &devStatus)
                }
                guard setRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: setRc) }
                var actualRate: UInt32 = 0
                let commitRc = phon_gatt_commit_peq(ofClient, 0, 3000, &actualRate, &devStatus)
                guard commitRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: commitRc) }
                self.handleLock.withLock { self.phonLastBands = Array(gainsDb.prefix(10)) }
                return try self.readPhonSnapshotLocked(client: ofClient)
            }
            let client = try self.requireClientLocked()
            var cfg = phon_eq_config_t()
            phon_eq_config_init_s40_neutral(&cfg)
            withUnsafeMutableBytes(of: &cfg.gains_db) { rawBuf in
                let floats = rawBuf.bindMemory(to: Float.self)
                for idx in 0..<min(Int(PHON_EQ_BAND_COUNT), gainsDb.count) {
                    floats[idx] = Float(gainsDb[idx])
                }
            }
            let rc = phon_openhaylou_client_set_custom_eq(client, &cfg)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc, client: client) }
            return try self.readSnapshotLocked(client: client)
        }
    }

    public func setPhonAudioMode(_ mode: PhonAudioMode) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_set_audio_mode(ofClient, mode.rawValue, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    public func setPhonCueConfig(_ config: PhonCueSettings) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var req = phon_cue_config_t(
                enabled: config.enabled,
                volume_percent: UInt8(clamping: max(0, min(100, config.volumePercent))),
                enabled_mask: config.enabledMask
            )
            var rsp = phon_cue_config_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_set_cue_config(ofClient, &req, &rsp, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            self.handleLock.withLock {
                self.phonLastCues = PhonCueSettings(
                    enabled: rsp.enabled,
                    volumePercent: Int(rsp.volume_percent),
                    enabledMask: rsp.enabled_mask
                )
            }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    public func setPhonFactoryCompensation(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_set_factory_compensation(ofClient, enabled, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            self.handleLock.withLock { self.phonFactoryCompEnabled = enabled }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    public func setPhonSmartAncConfig(_ config: PhonSmartAncConfig) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var req = Self.toCSmartAncConfig(config)
            var rsp = phon_smart_anc_config_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_set_smart_anc_config(ofClient, &req, &rsp, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            let mapped = Self.fromCSmartAncConfig(rsp)
            self.handleLock.withLock {
                self.phonLastSmartAncConfig = mapped
            }
            var telem = phon_smart_anc_telemetry_t()
            if phon_gatt_get_smart_anc_telemetry(ofClient, &telem, 3000, &devStatus) == Int32(PHON_OK.rawValue) {
                let mappedTelem = Self.fromCSmartAncTelemetry(telem)
                self.handleLock.withLock {
                    self.phonLastSmartAncTelemetry = mappedTelem
                }
            }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    public func refreshPhonSmartAncTelemetry() async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var telem = phon_smart_anc_telemetry_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_get_smart_anc_telemetry(ofClient, &telem, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            let mapped = Self.fromCSmartAncTelemetry(telem)
            self.handleLock.withLock {
                self.phonLastSmartAncTelemetry = mapped
            }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    public func runPhonFitCalibration(
        action: PhonFitCalibAction,
        compEnabled: Bool,
        maxBoostDbX10: Int
    ) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            let clamped = UInt8(clamping: max(10, min(60, maxBoostDbX10)))
            var cmd = phon_fit_calib_command_t(
                action: action.rawValue,
                comp_enabled: compEnabled,
                max_boost_db_x10: clamped,
                reserved: 0
            )
            var res = phon_fit_calib_result_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_run_fit_calibration(ofClient, &cmd, &res, 5000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            let mapped = Self.fromCFitCalibResult(res)
            self.handleLock.withLock {
                self.phonLastFitCalib = mapped
                self.phonFitCompEnabled = mapped.isCompEnabled
                if mapped.maxBoostDbX10 > 0 {
                    self.phonFitMaxBoostDbX10 = mapped.maxBoostDbX10
                }
            }
            var telem = phon_smart_anc_telemetry_t()
            if phon_gatt_get_smart_anc_telemetry(ofClient, &telem, 3000, &devStatus) == Int32(PHON_OK.rawValue) {
                let mappedTelem = Self.fromCSmartAncTelemetry(telem)
                self.handleLock.withLock {
                    self.phonLastSmartAncTelemetry = mappedTelem
                }
            }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    public func scanAuracastSources() async throws -> [PhonAuracastSourceItem] {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var devStatus: UInt8 = 0
            var st = phon_auracast_status_t()
            _ = phon_gatt_auracast_scan_start(ofClient, 3000, &st, &devStatus)
            var rawSources = [phon_auracast_source_t](repeating: phon_auracast_source_t(), count: 8)
            var count: Int = 0
            let rc = rawSources.withUnsafeMutableBufferPointer { buf in
                phon_gatt_auracast_get_sources(ofClient, buf.baseAddress, buf.count, &count, 3000, &devStatus)
            }
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return rawSources.prefix(count).map { item in
                PhonAuracastSourceItem(
                    broadcastId: item.broadcast_id,
                    rssiDbm: Int(item.rssi_dbm),
                    encrypted: item.encrypted,
                    broadcastName: Self.stringFromCTuple(item.broadcast_name)
                )
            }
        }
    }

    public func joinAuracast(broadcastId: UInt32, broadcastCode: Data?) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var st = phon_auracast_status_t()
            var devStatus: UInt8 = 0
            let rc: Int32
            if let broadcastCode, !broadcastCode.isEmpty {
                var bytes = [UInt8](broadcastCode.prefix(16))
                if bytes.count < 16 {
                    bytes.append(contentsOf: repeatElement(UInt8(0), count: 16 - bytes.count))
                }
                rc = bytes.withUnsafeBufferPointer { buf in
                    phon_gatt_auracast_join(ofClient, broadcastId, buf.baseAddress, true, 3000, &st, &devStatus)
                }
            } else {
                rc = phon_gatt_auracast_join(ofClient, broadcastId, nil, false, 3000, &st, &devStatus)
            }
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    public func stopAuracast() async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var st = phon_auracast_status_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_auracast_stop(ofClient, 3000, &st, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return try self.readPhonSnapshotLocked(client: ofClient)
        }
    }

    // MARK: - Spatial Audio, Game Mode, Multipoint & LDAC

    public func setSpatialAudioMode(_ mode: SpatialAudioMode) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            self.lastSpatialModeRaw = mode.rawValue
            return phon_openhaylou_client_set_spatial_audio(client, mode.rawValue, self.lastSpatialSceneRaw)
        }
    }

    public func setSpatialAudioScene(_ scene: SpatialAudioScene) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            self.lastSpatialSceneRaw = scene.rawValue
            return phon_openhaylou_client_set_spatial_audio(client, self.lastSpatialModeRaw, scene.rawValue)
        }
    }

    public func setGameMode(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            phon_openhaylou_client_set_game_mode(client, enabled)
        }
    }

    public func setMultipoint(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            let rc = phon_openhaylou_client_set_multipoint(client, enabled)
            if rc == Int32(PHON_OK.rawValue) {
                _ = phon_openhaylou_client_refresh_connected_peers(client)
            }
            return rc
        }
    }

    public func setLdac(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            phon_openhaylou_client_set_ldac(client, enabled)
        }
    }

    // MARK: - Gestures & Device System Actions

    public func setGesture(side: EarSide, trigger: GestureTrigger, action: GestureAction) async throws -> CoreSessionSnapshot {
        let mapping = phon_gesture_mapping_t(
            right_side: side == .right,
            trigger: Self.toCTrigger(trigger),
            action: Self.toCAction(action)
        )
        return try await runClientMutation { client in
            phon_openhaylou_client_set_touch_gesture(client, mapping)
        }
    }

    public func setTouchSleepMode(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            phon_openhaylou_client_set_touch_sleep_mode(client, enabled)
        }
    }

    public func setBluetoothName(_ name: String) async throws -> CoreSessionSnapshot {
        let sanitized = PiiRedactor.redact(name)
        let isPhon = handleLock.withLock { phonClientPtr != nil }
        if isPhon {
            return try await runOnWorker {
                let ofClient = try self.requirePhonClientLocked()
                var outBuf = [CChar](repeating: 0, count: 64)
                var devStatus: UInt8 = 0
                let rc: Int32 = sanitized.withCString { cStr in
                    outBuf.withUnsafeMutableBufferPointer { buf in
                        phon_gatt_set_device_name(
                            ofClient,
                            cStr,
                            buf.baseAddress,
                            buf.count,
                            3000,
                            &devStatus
                        )
                    }
                }
                guard rc == Int32(PHON_OK.rawValue) else {
                    throw OpenHaylouCoreError(code: rc)
                }
                let confirmed = outBuf.withUnsafeBufferPointer { buf in
                    buf.baseAddress.map { String(cString: $0) } ?? ""
                }
                if !confirmed.isEmpty {
                    self.handleLock.withLock { self.phonDeviceName = confirmed }
                }
                return try self.readPhonSnapshotLocked(client: ofClient)
            }
        }
        return try await runClientMutation { client in
            sanitized.withCString { cStr in
                phon_openhaylou_client_set_bluetooth_name(client, cStr)
            }
        }
    }

    public func setFindDeviceRinging(_ ringing: Bool) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            phon_openhaylou_client_find_device(client, ringing)
        }
    }

    public func setWearDetection(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        let isPhon = handleLock.withLock { phonClientPtr != nil }
        if isPhon {
            return try await runOnWorker {
                let ofClient = try self.requirePhonClientLocked()
                var c = phon_peripheral_config_t()
                phon_peripheral_config_defaults(&c)
                var w2 = phon_wave2_snapshot_t()
                if phon_gatt_get_wave2_snapshot(ofClient, &w2) == Int32(PHON_OK.rawValue), w2.has_peripheral_config {
                    c = w2.peripheral_config
                } else {
                    var getStatus: UInt8 = 0
                    var fetched = phon_peripheral_config_t()
                    if phon_gatt_get_peripheral_config(ofClient, &fetched, 2500, &getStatus) == Int32(PHON_OK.rawValue) {
                        c = fetched
                    }
                }
                if enabled {
                    c.imu_flags |= UInt8(PHON_IMU_FLAG_WEAR_DETECT)
                } else {
                    c.imu_flags &= ~UInt8(PHON_IMU_FLAG_WEAR_DETECT)
                }
                var outCfg = phon_peripheral_config_t()
                var devStatus: UInt8 = 0
                let rc = phon_gatt_set_peripheral_config(ofClient, &c, &outCfg, 2500, &devStatus)
                guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
                let wearEn = (outCfg.imu_flags & UInt8(PHON_IMU_FLAG_WEAR_DETECT)) != 0
                self.handleLock.withLock { self.phonLastWearDetection = wearEn }
                return try self.readPhonSnapshotLocked(client: ofClient)
            }
        }
        return try await runClientMutation { client in
            phon_openhaylou_client_set_wear_detection(client, enabled)
        }
    }

    public func setAutoOffTimer(_ option: AutoOffTimerOption) async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            phon_openhaylou_client_set_auto_off_timer(client, UInt16(option.rawValue))
        }
    }

    public func factoryReset() async throws -> CoreSessionSnapshot {
        try await runClientMutation { client in
            phon_openhaylou_client_factory_reset(client)
        }
    }

    // MARK: - Firmware Verification & Update

    public func verifyUfwData(_ data: Data, fileName: String) throws -> UfwVerificationReport {
        var cReport = phon_ufw_report_t()
        let rc: Int32 = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                return Int32(PHON_ERR_INVALID_ARG.rawValue)
            }
            return phon_ufw_verify_bytes(base, data.count, &cReport)
        }

        let chip = Self.stringFromCTuple(cReport.chip_name)
        let isValid = (rc == Int32(PHON_OK.rawValue)) && cReport.valid

        var bankDescriptors: [UfwBankDescriptorSummary] = []
        if cReport.h1000_bank_length > 0 || cReport.h1000_header_crc16 != 0 {
            bankDescriptors.append(
                UfwBankDescriptorSummary(
                    name: "Primary & Backup Banks",
                    headerCrc: cReport.h1000_header_crc16,
                    plaintextCrc: cReport.h1000_plaintext_crc16,
                    ciphertextCrc: cReport.h1000_ciphertext_crc16,
                    bankLength: cReport.h1000_bank_length,
                    sequence: 0xFFFF,
                    isValid: cReport.h1000_valid
                )
            )
        }

        return UfwVerificationReport(
            fileName: fileName,
            fileSizeBytes: cReport.file_size > 0 ? cReport.file_size : data.count,
            isValid: isValid,
            chipName: chip.isEmpty ? "Unknown" : chip,
            derivedChipKey: cReport.derived_chip_key,
            formatVersion: cReport.ufw_version,
            entryCount: Int(cReport.entry_count),
            headerCrcValid: cReport.has_jlufw_trailer && isValid,
            directoryCrcValid: cReport.entry_count > 0 && isValid,
            bankDescriptorsValid: cReport.h1000_valid,
            summaryMessage: isValid
                ? "Verified headphone update package."
                : "This file isn't a valid headphone update.",
            entries: [],
            bankDescriptors: bankDescriptors
        )
    }

    public func verifyPhonOtaData(_ data: Data, fileName: String) throws -> UfwVerificationReport {
        var info = phon_ota_info_t()
        let rc: Int32 = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                return Int32(PHON_ERR_INVALID_ARG.rawValue)
            }
            return phon_ota_verify_bytes(base, data.count, &info)
        }
        let isValid = (rc == Int32(PHON_OK.rawValue)) && info.valid
        return UfwVerificationReport(
            fileName: fileName,
            fileSizeBytes: Int(info.image_size > 0 ? info.image_size : UInt32(data.count)),
            isValid: isValid,
            chipName: "JL708N",
            derivedChipKey: info.chip_key,
            formatVersion: 1,
            entryCount: 1,
            headerCrcValid: isValid,
            directoryCrcValid: isValid,
            bankDescriptorsValid: isValid,
            summaryMessage: isValid
                ? "Verified Phon signed update package."
                : "This file isn't a valid Phon update.",
            entries: [],
            bankDescriptors: []
        )
    }

    public func runPhonOtaUpdate(
        phonotaData: Data,
        onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void
    ) async throws -> CoreSessionSnapshot {
        try await withCheckedThrowingContinuation { continuation in
            otaQueue.async { [self] in
                do {
                    let (ofClient, cbTransport): (OpaquePointer, CoreBluetoothTransport?) = try self.handleLock.withLock {
                        guard let c = self.phonClientPtr else {
                            throw OpenHaylouCoreError(code: Int32(PHON_ERR_NOT_CONNECTED.rawValue))
                        }
                        let tp = self.retainedPlatformBox?.takeUnretainedValue().transport as? CoreBluetoothTransport
                        return (c, tp)
                    }
                    let attLimit = UInt16(clamping: cbTransport?.maxPhonAttWriteLimit() ?? 512)
                    let box = OtaProgressBox(onProgress: onProgress)
                    var options = phon_ota_options_t()
                    phon_ota_options_init(&options)
                    options.max_att_write_limit = max(112, attLimit)
                    var finalizedBytes: UInt32 = 0
                    var devStatus: UInt8 = 0

                    let rc: Int32 = withExtendedLifetime(box) {
                        let userData = Unmanaged.passUnretained(box).toOpaque()
                        return phonotaData.withUnsafeBytes { rawBuf in
                            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                                return Int32(PHON_ERR_INVALID_ARG.rawValue)
                            }
                            return phon_gatt_run_ota(
                                ofClient,
                                base,
                                phonotaData.count,
                                &options,
                                { pPtr, ctxPtr in
                                    guard let pPtr, let ctxPtr else { return }
                                    let b = Unmanaged<OtaProgressBox>.fromOpaque(ctxPtr).takeUnretainedValue()
                                    let p = pPtr.pointee
                                    let mapped: OtaCoordinatorPhase = switch p.phase {
                                    case 1, 2, 3: .enteringUpdateMode
                                    case 4:
                                        .transferringBlocks(
                                            progress: Double(min(max(p.percent / 100.0, 0.0), 1.0)),
                                            offset: p.bytes_transferred,
                                            total: p.total_bytes
                                        )
                                    case 5, 6: .verifyingBankCrc
                                    case 7: .completed
                                    case 8: .failed(reason: CPhonCoreClient.stringFromCTuple(p.message))
                                    default: .idle
                                    }
                                    b.onProgress(mapped)
                                },
                                userData,
                                &finalizedBytes,
                                &devStatus
                            )
                        }
                    }

                    guard rc == Int32(PHON_OK.rawValue) else {
                        throw OpenHaylouCoreError(code: rc)
                    }
                    let snapshot = try self.readPhonSnapshotLocked(client: ofClient)
                    continuation.resume(returning: snapshot)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func runOtaUpdate(
        ufwData: Data,
        onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void
    ) async throws -> CoreSessionSnapshot {
        // Execute OTA on dedicated `otaQueue` so `cancelOtaHandshake()` / `disconnect()` can wake it immediately
        try await withCheckedThrowingContinuation { continuation in
            otaQueue.async { [self] in
                do {
                    let client: OpaquePointer = try self.handleLock.withLock {
                        guard let c = self.clientPtr else {
                            throw OpenHaylouCoreError(code: Int32(PHON_ERR_NOT_CONNECTED.rawValue))
                        }
                        self.retainedPlatformBox?.takeUnretainedValue().resetOtaCancelled()
                        return c
                    }
                    Self.otaLogger.info("OTA workflow started (packageBytes=\(ufwData.count, privacy: .public))")
                    let progressBox = OtaProgressBox(onProgress: onProgress)
                    var finalProgress = phon_rcsp_ota_progress_t()

                    let rc: Int32 = withExtendedLifetime(progressBox) {
                        let userData = Unmanaged.passUnretained(progressBox).toOpaque()
                        return ufwData.withUnsafeBytes { rawBuf in
                            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                                return Int32(PHON_ERR_INVALID_ARG.rawValue)
                            }
                            return phon_openhaylou_client_run_rcsp_ota(
                                client,
                                base,
                                ufwData.count,
                                { progressPtr, ctxPtr in
                                    guard let progressPtr, let ctxPtr else { return }
                                    let box = Unmanaged<OtaProgressBox>.fromOpaque(ctxPtr).takeUnretainedValue()
                                    let rawProgress = progressPtr.pointee
                                    box.recordFailureIfNeeded(rawProgress)
                                    box.logTransitionIfNeeded(rawProgress)
                                    let mapped = CPhonCoreClient.mapOtaProgress(rawProgress)
                                    box.onProgress(mapped)
                                },
                                userData,
                                &finalProgress
                            )
                        }
                    }

                    guard rc == Int32(PHON_OK.rawValue) else {
                        let clientErr = OpenHaylouCoreError(code: rc, client: client)
                        let fallbackDetail = progressBox.latestFailureDetail()
                        let hasClientDetail = phon_openhaylou_client_last_error(client).map {
                            !String(cString: $0).isEmpty
                        } ?? false
                        let coreErr: OpenHaylouCoreError
                        if !hasClientDetail, let fallbackDetail, !fallbackDetail.isEmpty {
                            coreErr = OpenHaylouCoreError(code: rc, message: fallbackDetail)
                        } else {
                            coreErr = clientErr
                        }
                        Self.otaLogger.warning(
                            "OTA workflow failed (code=\(rc, privacy: .public), detail=\(coreErr.message, privacy: .public))"
                        )
                        throw coreErr
                    }
                    Self.otaLogger.info("OTA workflow completed")
                    let snapshot = try self.readSnapshotLocked(client: client)
                    continuation.resume(returning: snapshot)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func cancelOtaHandshake() {
        Self.otaLogger.info("OTA handshake cancel requested")
        let ofClientOpt: OpaquePointer? = handleLock.withLock { phonClientPtr }
        if let ofClient = ofClientOpt {
            phon_gatt_cancel_ota(ofClient)
            return
        }
        let boxOpt: PlatformTransportBox? = handleLock.withLock {
            retainedPlatformBox?.takeUnretainedValue()
        }
        if let box = boxOpt {
            box.markOtaCancelled()
            rxQueue.async {
                if let ptr = box.currentTransportPointer() {
                    "cancelled".withCString { cReason in
                        phon_transport_deliver_state(ptr, UInt8(PHON_CHANNEL_RCSP_SPP.rawValue), false, cReason)
                    }
                }
            }
        } else {
            let clientOpt: OpaquePointer? = handleLock.withLock { clientPtr }
            if let client = clientOpt {
                phon_openhaylou_client_disconnect(client)
            }
        }
    }

    public func setAdapterAvailable(_ available: Bool) {
        adapterLifecycleLock.withLock {
            let (client, ofClient) = handleLock.withLock {
                (clientPtr, phonClientPtr)
            }
            if let client {
                phon_openhaylou_client_set_adapter_available(client, available)
            }
            if let ofClient {
                phon_gatt_client_set_adapter_available(ofClient, available)
            }
        }
        if !available {
            notifyTransportDisconnected()
        }
    }

    public func notifyTransportDisconnected() {
        let boxOpt: PlatformTransportBox? = handleLock.withLock {
            retainedPlatformBox?.takeUnretainedValue()
        }
        guard let box = boxOpt else { return }
        box.setChannelConnected(UInt8(PHON_CHANNEL_RCSP_SPP.rawValue), false)
        box.setChannelConnected(UInt8(PHON_CHANNEL_RCSP_BLE.rawValue), false)
        box.setChannelConnected(UInt8(PHON_CHANNEL_OPENHAYLOU_RFCOMM.rawValue), false)
        box.setChannelConnected(UInt8(PHON_CHANNEL_PHON_GATT.rawValue), false)
        box.setChannelConnected(UInt8(PHON_CHANNEL_PHON_OTA.rawValue), false)
        rxQueue.async {
            if let ptr = box.currentTransportPointer() {
                "disconnected".withCString { cReason in
                    phon_transport_deliver_state(ptr, UInt8(PHON_CHANNEL_RCSP_SPP.rawValue), false, cReason)
                    phon_transport_deliver_state(ptr, UInt8(PHON_CHANNEL_OPENHAYLOU_RFCOMM.rawValue), false, cReason)
                    phon_transport_deliver_state(ptr, UInt8(PHON_CHANNEL_PHON_GATT.rawValue), false, cReason)
                }
            }
        }
    }

    // MARK: - Private Worker & C-Struct Mappers

    private func runOnWorker<T: Sendable>(_ block: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            workerQueue.async {
                do {
                    continuation.resume(returning: try block())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func runClientMutation(_ op: @escaping @Sendable (OpaquePointer) -> Int32) async throws -> CoreSessionSnapshot {
        try await runOnWorker {
            let client = try self.requireClientLocked()
            let rc = op(client)
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc, client: client)
            }
            return try self.readSnapshotLocked(client: client)
        }
    }

    private func requireClientLocked() throws -> OpaquePointer {
        try handleLock.withLock {
            guard let client = clientPtr else {
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_NOT_CONNECTED.rawValue))
            }
            return client
        }
    }

    private func requirePhonClientLocked() throws -> OpaquePointer {
        try handleLock.withLock {
            guard let ofClient = phonClientPtr else {
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_NOT_CONNECTED.rawValue))
            }
            return ofClient
        }
    }

    private func negotiateAndReadPhonSnapshotLocked(
        client: OpaquePointer,
        cacheKey: String,
        fallbackModelId: UInt16
    ) throws -> CoreSessionSnapshot {
        let cached = handleLock.withLock { phonCachedCaps[cacheKey] }
        let capsInfo: PhonCapabilitiesInfo
        if let cached, !cached.synthesizedFallback {
            capsInfo = cached
        } else {
            var cCaps = phon_capabilities_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_get_capabilities(client, fallbackModelId, false, 3000, &cCaps, &devStatus)
            if rc == Int32(PHON_OK.rawValue) {
                capsInfo = PhonCapabilitiesInfo(
                    modelId: cCaps.model_id,
                    hwRev: cCaps.hw_rev,
                    maxPeqBands: Int(cCaps.max_peq_bands),
                    factoryPeqBands: Int(cCaps.factory_peq_bands),
                    ancDepthLevels: Int(cCaps.anc_depth_levels),
                    supportedCodecsMask: cCaps.supported_codecs_mask,
                    featureFlags: cCaps.feature_flags,
                    synthesizedFallback: cCaps.synthesized_fallback
                )
            } else {
                phon_default_capabilities(fallbackModelId, &cCaps)
                capsInfo = PhonCapabilitiesInfo(
                    modelId: cCaps.model_id,
                    hwRev: cCaps.hw_rev,
                    maxPeqBands: Int(cCaps.max_peq_bands),
                    factoryPeqBands: Int(cCaps.factory_peq_bands),
                    ancDepthLevels: Int(cCaps.anc_depth_levels),
                    supportedCodecsMask: cCaps.supported_codecs_mask,
                    featureFlags: cCaps.feature_flags,
                    synthesizedFallback: true
                )
            }
            if !capsInfo.synthesizedFallback {
                handleLock.withLock {
                    phonCachedCaps[cacheKey] = capsInfo
                }
            }
        }
        handleLock.withLock {
            phonActiveCaps = capsInfo
        }
        var devStatus: UInt8 = 0
        var hydrated = phon_session_snapshot_t()
        let hrc = phon_gatt_hydrate_full_session(client, 3000, &hydrated, &devStatus)
        guard hrc == Int32(PHON_OK.rawValue), hydrated.has_device_state else {
            throw OpenHaylouCoreError(code: hrc != Int32(PHON_OK.rawValue) ? hrc : Int32(PHON_ERR_PROTOCOL.rawValue))
        }
        handleLock.withLock {
            if hydrated.has_device_name {
                let hwName = Self.stringFromCTuple(hydrated.device_name)
                if !hwName.isEmpty {
                    phonDeviceName = hwName
                }
            }
            if hydrated.has_cue_config {
                phonLastCues = PhonCueSettings(
                    enabled: hydrated.cue_config.enabled,
                    volumePercent: Int(hydrated.cue_config.volume_percent),
                    enabledMask: hydrated.cue_config.enabled_mask
                )
            }
            if hydrated.has_smart_anc_config {
                phonLastSmartAncConfig = Self.fromCSmartAncConfig(hydrated.smart_anc_config)
            }
            if hydrated.has_smart_anc_telemetry {
                phonLastSmartAncTelemetry = Self.fromCSmartAncTelemetry(hydrated.smart_anc_telemetry)
            }
            if hydrated.has_build_info {
                phonBuildInfo = Self.fromCBuildInfo(hydrated.build_info)
            }
        }
        if handleLock.withLock({ phonBuildInfo == nil }),
           (capsInfo.featureFlags & UInt64(PHON_CAP_FEAT_BUILD_INFO)) != 0 {
            var cBuild = phon_build_info_t()
            if phon_gatt_get_build_info(client, &cBuild, 2500, &devStatus) == Int32(PHON_OK.rawValue) {
                let mappedBuild = Self.fromCBuildInfo(cBuild)
                handleLock.withLock { phonBuildInfo = mappedBuild }
            }
        }
        if (capsInfo.featureFlags & UInt64(PHON_CAP_FEAT_FIT_SEAL_CALIB)) != 0 {
            var cmd = phon_fit_calib_command_t(
                action: PhonFitCalibAction.getStatus.rawValue,
                comp_enabled: true,
                max_boost_db_x10: 40,
                reserved: 0
            )
            var cFit = phon_fit_calib_result_t()
            if phon_gatt_run_fit_calibration(client, &cmd, &cFit, 3000, &devStatus) == Int32(PHON_OK.rawValue) {
                let mappedFit = Self.fromCFitCalibResult(cFit)
                handleLock.withLock {
                    phonLastFitCalib = mappedFit
                    phonFitCompEnabled = mappedFit.isCompEnabled
                    if mappedFit.maxBoostDbX10 > 0 {
                        phonFitMaxBoostDbX10 = mappedFit.maxBoostDbX10
                    }
                }
            }
        }
        var w2 = phon_wave2_snapshot_t()
        if phon_gatt_get_wave2_snapshot(client, &w2) == Int32(PHON_OK.rawValue), w2.has_peripheral_config {
            let wearEn = (w2.peripheral_config.imu_flags & UInt8(PHON_IMU_FLAG_WEAR_DETECT)) != 0
            handleLock.withLock { phonLastWearDetection = wearEn }
        }
        return mapPhonDeviceStateToSnapshotLocked(st: hydrated.device_state)
    }

    public func setPhonMultipointObserver(_ observer: (@Sendable (MultipointSettings) -> Void)?) {
        stateBox.lock.withLock {
            stateBox.multipointHandler = observer
        }
    }

    public func setPhonExtendedObserver(_ observer: (@Sendable (PhonExtendedSyncUpdate) -> Void)?) {
        stateBox.lock.withLock {
            stateBox.extendedObserver = observer
        }
    }

    private func registerPhonSnapshotCallbackLocked(client: OpaquePointer) {
        stateBox.lock.withLock {
            stateBox.weakClient = self
            stateBox.phonClient = client
            stateBox.lastMultipoint = nil
            stateBox.lastStateRevision = 0
        }
        let boxPtr = Unmanaged.passUnretained(stateBox).toOpaque()
        phon_gatt_set_snapshot_callback(
            client,
            { cSnapPtr, userData in
                guard let userData else { return }
                let box = Unmanaged<StateCallbackBox>.fromOpaque(userData).takeUnretainedValue()
                let (ofClient, mpHandler, stateHandler, extHandler) = box.lock.withLock {
                    (box.phonClient, box.multipointHandler, box.handler, box.extendedObserver)
                }
                guard let ofClient else { return }
                var cSnap = phon_session_snapshot_t()
                if let cSnapPtr {
                    cSnap = cSnapPtr.pointee
                } else if phon_gatt_get_snapshot(ofClient, &cSnap) != Int32(PHON_OK.rawValue) {
                    return
                }

                let revChanged = box.lock.withLock { () -> Bool in
                    if cSnap.state_revision != 0 && cSnap.state_revision == box.lastStateRevision {
                        return false
                    }
                    box.lastStateRevision = cSnap.state_revision
                    return true
                }
                if !revChanged { return }

                var extUpdate = PhonExtendedSyncUpdate()
                var w2 = phon_wave2_snapshot_t()
                if phon_gatt_get_wave2_snapshot(ofClient, &w2) == Int32(PHON_OK.rawValue) {
                    if w2.has_psychoacoustics { extUpdate.psychoacoustics = CPhonCoreClient.fromCPsychoConfig(w2.psychoacoustics) }
                    if w2.has_convolver_status { extUpdate.convolver = CPhonCoreClient.fromCConvolverStatus(w2.convolver_status) }
                    if w2.has_peripheral_config {
                        let per = CPhonCoreClient.fromCPeripheralConfig(w2.peripheral_config)
                        extUpdate.peripherals = per
                        if let strongSelf = box.lock.withLock({ box.weakClient }) {
                            strongSelf.handleLock.withLock { strongSelf.phonLastWearDetection = per.imuWearEnabled }
                        }
                    }
                    if w2.has_peq_studio_state,
                       (w2.peq_studio_state.active_band_count > 0 ||
                        (w2.peq_studio_state.flags & 0x07) != 0 ||
                        w2.peq_studio_state.preamp_left_db != 0) {
                        extUpdate.peqFlags = w2.peq_studio_state.flags
                    }
                }
                var w3 = phon_wave3_snapshot_t()
                if phon_gatt_get_wave3_snapshot(ofClient, &w3) == Int32(PHON_OK.rawValue) {
                    if w3.has_multipoint_state {
                        let mappedMp = CPhonCoreClient.fromCMultipointState(w3.multipoint_state)
                        extUpdate.multipoint = mappedMp
                        let mpChanged = box.lock.withLock { () -> Bool in
                            if box.lastMultipoint == mappedMp { return false }
                            box.lastMultipoint = mappedMp
                            return true
                        }
                        if mpChanged {
                            mpHandler?(mappedMp)
                        }
                    }
                    if w3.has_pairing_proto_config {
                        extUpdate.pairingProto = CPhonCoreClient.fromCPairingProto(w3.pairing_proto_config)
                    }
                    if w3.has_find_my_state {
                        extUpdate.findMy = CPhonCoreClient.fromCFindMyState(w3.find_my_state)
                    }
                }
                extUpdate.lastMutationRolledBack = cSnap.last_mutation_rolled_back
                if cSnap.last_mutation_rolled_back {
                    let msg = CPhonCoreClient.stringFromCTuple(cSnap.last_error_message)
                    extUpdate.lastErrorMessage = msg.isEmpty ? "Change was not confirmed by headphones" : msg
                }
                if cSnap.has_device_state, let stateHandler, let mapped = box.weakClient?.mapPhonSnapshotFromCallback(cSnap: cSnap) {
                    stateHandler(mapped)
                }
                extHandler?(extUpdate)
            },
            boxPtr
        )
    }

    private func drainPhonEventsLocked(client: OpaquePointer) {
        var evt = phon_event_t()
        while phon_gatt_pop_event(client, &evt) {
            if evt.id == UInt8(PHON_EVT_SMART_ANC_STATE.rawValue) {
                var cTelem = phon_smart_anc_telemetry_t()
                let rc = withUnsafeBytes(of: evt.payload) { raw in
                    phon_decode_smart_anc_telemetry(
                        raw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        Int(evt.payload_len),
                        &cTelem
                    )
                }
                if rc == Int32(PHON_OK.rawValue) {
                    let mapped = Self.fromCSmartAncTelemetry(cTelem)
                    handleLock.withLock {
                        phonLastSmartAncTelemetry = mapped
                    }
                }
            } else if evt.id == UInt8(PHON_EVT_MULTIPOINT_CHANGED.rawValue) {
                var cMp = phon_multipoint_state_t()
                let rc = withUnsafeBytes(of: evt.payload) { raw in
                    phon_decode_multipoint_state(
                        raw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        Int(evt.payload_len),
                        &cMp
                    )
                }
                if rc == Int32(PHON_OK.rawValue) {
                    let mapped = Self.fromCMultipointState(cMp)
                    let handler = stateBox.lock.withLock { () -> (@Sendable (MultipointSettings) -> Void)? in
                        stateBox.lastMultipoint = mapped
                        return stateBox.multipointHandler
                    }
                    handler?(mapped)
                }
            }
        }
    }

    private func readPhonSnapshotLocked(client: OpaquePointer) throws -> CoreSessionSnapshot {
        drainPhonEventsLocked(client: client)
        var st = phon_device_state_t()
        var devStatus: UInt8 = 0
        let rc = phon_gatt_get_state(client, &st, 3000, &devStatus)
        guard rc == Int32(PHON_OK.rawValue) else {
            throw OpenHaylouCoreError(code: rc)
        }
        var w2 = phon_wave2_snapshot_t()
        if phon_gatt_get_wave2_snapshot(client, &w2) == Int32(PHON_OK.rawValue), w2.has_peripheral_config {
            let wearEn = (w2.peripheral_config.imu_flags & UInt8(PHON_IMU_FLAG_WEAR_DETECT)) != 0
            handleLock.withLock { phonLastWearDetection = wearEn }
        }
        var cSnap = phon_session_snapshot_t()
        if phon_gatt_get_snapshot(client, &cSnap) == Int32(PHON_OK.rawValue) {
            handleLock.withLock {
                if cSnap.has_device_name {
                    let hwName = Self.stringFromCTuple(cSnap.device_name)
                    if !hwName.isEmpty {
                        phonDeviceName = hwName
                    }
                }
                if cSnap.has_build_info {
                    phonBuildInfo = Self.fromCBuildInfo(cSnap.build_info)
                }
            }
        }
        return mapPhonDeviceStateToSnapshotLocked(st: st)
    }

    private func mapPhonSnapshotFromCallback(cSnap: phon_session_snapshot_t) -> CoreSessionSnapshot {
        handleLock.withLock {
            if cSnap.has_device_name {
                let hwName = Self.stringFromCTuple(cSnap.device_name)
                if !hwName.isEmpty {
                    phonDeviceName = hwName
                }
            }
            if cSnap.has_cue_config {
                phonLastCues = PhonCueSettings(
                    enabled: cSnap.cue_config.enabled,
                    volumePercent: Int(cSnap.cue_config.volume_percent),
                    enabledMask: cSnap.cue_config.enabled_mask
                )
            }
            if cSnap.has_smart_anc_config {
                phonLastSmartAncConfig = Self.fromCSmartAncConfig(cSnap.smart_anc_config)
            }
            if cSnap.has_smart_anc_telemetry {
                phonLastSmartAncTelemetry = Self.fromCSmartAncTelemetry(cSnap.smart_anc_telemetry)
            }
            if cSnap.has_build_info {
                phonBuildInfo = Self.fromCBuildInfo(cSnap.build_info)
            }
        }
        return mapPhonDeviceStateToSnapshotLocked(st: cSnap.device_state)
    }

    private func mapPhonDeviceStateToSnapshotLocked(st: phon_device_state_t) -> CoreSessionSnapshot {
        let (capsOpt, devName, cues, lastBands, smartCfg, smartTelem, fitRes, fitCompEn, fitMaxBoost, wearDet, buildInfo, modelId) = handleLock.withLock {
            (
                phonActiveCaps,
                phonDeviceName,
                phonLastCues,
                phonLastBands,
                phonLastSmartAncConfig,
                phonLastSmartAncTelemetry,
                phonLastFitCalib,
                phonFitCompEnabled,
                phonFitMaxBoostDbX10,
                phonLastWearDetection,
                phonBuildInfo,
                phonModelId
            )
        }
        let f = capsOpt?.featureFlags ?? 0
        let codecs = capsOpt?.supportedCodecsMask ?? 0
        let capabilities = DeviceCapabilities(
            supportsAnc: (f & UInt64(PHON_CAP_FEAT_ANC_FIXED)) != 0,
            supportsTransparency: (f & UInt64(PHON_CAP_FEAT_ANC_TRANSPARENCY)) != 0,
            supportsAdaptiveAnc: (f & UInt64(PHON_CAP_FEAT_ANC_ADAPTIVE)) != 0,
            supportsAncDepth: (f & UInt64(PHON_CAP_FEAT_ANC_DEPTH)) != 0,
            supportsWindNoiseReduction: (f & UInt64(PHON_CAP_FEAT_ANC_WIND_CANCEL)) != 0,
            supportsBuiltInEq: false,
            supportsCustomEq10Band: (f & UInt64(PHON_CAP_FEAT_HW_PEQ)) != 0,
            supportsSoundMarketEq: false,
            supportsSpatialAudio: false,
            supportsGameMode: false,
            supportsMultipoint: (f & UInt64(PHON_CAP_FEAT_MULTIPOINT)) != 0,
            supportsLdac: (codecs & UInt8(PHON_CODEC_MASK_LDAC)) != 0,
            supportsTouchGestures: false,
            supportsTouchSleepMode: false,
            supportsFindMyDevice: false,
            supportsRename: (f & UInt64(PHON_CAP_FEAT_DEVICE_RENAME)) != 0,
            supportsFactoryReset: false,
            supportsWearDetection: (f & UInt64(PHON_CAP_FEAT_WEAR_DETECTION)) != 0,
            supportsAutoOffTimer: false,
            supportsDualEarbudBattery: (f & UInt64(PHON_CAP_FEAT_TWS_BATTERY)) != 0,
            supportsJieliOta: false,
            isPhon: true,
            maxPeqBands: capsOpt?.maxPeqBands ?? 64,
            supportsFactoryCurveToggle: (f & UInt64(PHON_CAP_FEAT_FACTORY_CURVE_TOGGLE)) != 0,
            supportsAudioModeSwitch: (f & UInt64(PHON_CAP_FEAT_AUDIO_MODE_SWITCH)) != 0,
            supportsLeAudioUnicast: (f & UInt64(PHON_CAP_FEAT_LE_AUDIO_UNICAST)) != 0,
            supportsAuracastSink: (f & UInt64(PHON_CAP_FEAT_AURACAST_SINK)) != 0,
            supportsCustomCues: (f & UInt64(PHON_CAP_FEAT_CUSTOM_CUES)) != 0,
            supportsSignedDualbankOta: (f & UInt64(PHON_CAP_FEAT_SIGNED_DUALBANK_OTA)) != 0,
            supportsQuietRoomAnc: (f & UInt64(PHON_CAP_FEAT_QUIET_ROOM_ANC)) != 0,
            supportsHoodMode: (f & UInt64(PHON_CAP_FEAT_HOOD_MODE)) != 0,
            supportsFitSealCalib: (f & UInt64(PHON_CAP_FEAT_FIT_SEAL_CALIB)) != 0,
            supportsAntiShockDrc: (f & UInt64(PHON_CAP_FEAT_ANTI_SHOCK_DRC)) != 0,
            supportsHumNotchTracker: (f & UInt64(PHON_CAP_FEAT_HUM_NOTCH_TRACKER)) != 0,
            supportsSpeakToChat: (f & UInt64(PHON_CAP_FEAT_SPEAK_TO_CHAT)) != 0,
            supportsTransparencyProfiles: (f & UInt64(PHON_CAP_FEAT_TRANSPARENCY_PROFILES)) != 0,
            supportsBuildInfo: (f & UInt64(PHON_CAP_FEAT_BUILD_INFO)) != 0,
            supportsBankSwitch: (f & UInt64(PHON_CAP_FEAT_BANK_SWITCH)) != 0,
            supportsDeviceLogs: (f & UInt64(PHON_CAP_FEAT_DEVICE_LOGS)) != 0
        )

        var profile = phon_device_profile_t()
        let resolvedModelId: UInt16 = {
            if let caps = capsOpt, !caps.synthesizedFallback {
                return caps.modelId
            }
            return modelId
        }()
        let unknownModelId = UInt16(PHON_MODEL_UNKNOWN.rawValue)
        let isKnownHaylouModel = resolvedModelId != 0 && resolvedModelId != unknownModelId
        let hasProfile = isKnownHaylouModel
            && phon_registry_find_by_model(resolvedModelId, &profile) == Int32(PHON_OK.rawValue)
        let profileDisplayName = hasProfile ? Self.stringFromCTuple(profile.display_name) : ""
        let profileModelCode = hasProfile ? Self.stringFromCTuple(profile.project_name) : ""
        let resolvedPid: UInt16 = (hasProfile && profile.pid != 0) ? profile.pid : 0
        let resolvedFormFactor: DeviceFormFactor = hasProfile ? Self.mapProfileFormFactor(profile) : .headset

        let resolvedModelName: String
        if let bi = buildInfo, !bi.modelName.isEmpty {
            resolvedModelName = bi.modelName
        } else if !profileDisplayName.isEmpty {
            resolvedModelName = profileDisplayName
        } else if !devName.isEmpty, devName != "Phon Device" {
            resolvedModelName = devName
        } else {
            resolvedModelName = "Phon Device"
        }

        let resolvedBank: Int = (st.active_bank == 1 || st.active_bank == 2)
            ? Int(st.active_bank)
            : (buildInfo?.activeBank ?? Int(st.active_bank))
        var resolvedBuildInfo = buildInfo
        if resolvedBuildInfo != nil && (st.active_bank == 1 || st.active_bank == 2) {
            resolvedBuildInfo?.activeBank = resolvedBank
        }

        let fwVer: String
        if let bi = resolvedBuildInfo, !bi.versionString.isEmpty {
            fwVer = bi.formattedVersion
        } else if st.firmware_version.0 != 0 || st.firmware_version.1 != 0 || st.firmware_version.2 != 0 {
            fwVer = "\(st.firmware_version.0).\(st.firmware_version.1).\(st.firmware_version.2)"
        } else {
            fwVer = "Unknown"
        }

        let hwRev = "Phon r\(capsOpt?.hwRev ?? 1)"
        let identity = DeviceIdentity(
            bluetoothName: devName,
            modelDisplayName: resolvedModelName,
            modelCode: profileModelCode.isEmpty ? "Phon" : profileModelCode,
            pid: resolvedPid,
            formFactor: resolvedFormFactor,
            hardwareVersion: hwRev,
            firmwareVersion: fwVer,
            chipFamily: "JL708N Phon",
            protocolVersion: 1,
            redactedAddress: PiiRedactor.redactedMac
        )
        let battery = BatteryTelemetry(
            headsetPercent: Int(st.battery_percent),
            isLeftCharging: (st.charging_flags & 0x01) != 0
        )
        let listeningMode: ListeningMode = switch st.anc_mode {
        case 1: .noiseCancellation
        case 2: .transparency
        case 3: .adaptive
        default: .off
        }
        let ancLevel: NoiseReductionLevel = switch st.anc_depth {
        case 1: .gentle
        case 2: .balanced
        default: .deep
        }
        let freqs = EqualizerBand.canonicalFrequenciesHz
        let eqBands = (0..<10).map { idx in
            EqualizerBand(
                index: idx,
                frequencyHz: freqs[idx],
                gainDb: idx < lastBands.count ? Double(lastBands[idx]) : 0.0,
                qFactor: 1.0
            )
        }
        let audioMode = PhonAudioMode(rawValue: st.audio_mode) ?? .classicLdac
        let activeCodec = PhonCodec(rawValue: st.codec) ?? .idle
        return CoreSessionSnapshot(
            identity: identity,
            capabilities: capabilities,
            battery: battery,
            listeningMode: listeningMode,
            ancLevel: ancLevel,
            windNoiseReduction: st.wind_noise_cancel,
            eqSelection: .custom(nil),
            customBands: eqBands,
            ldacEnabled: audioMode == .classicLdac,
            wearDetectionEnabled: wearDet,
            gestures: [],
            firmwareFlavor: .phon,
            phonCapabilities: capsOpt,
            phonBuildInfo: resolvedBuildInfo,
            phonAudioMode: audioMode,
            phonCodec: activeCodec,
            phonSampleRateHz: Int(st.sample_rate_hz),
            phonChargingFlags: st.charging_flags,
            phonCueSettings: cues,
            phonActiveBank: resolvedBank,
            phonBatteryMv: Int(st.battery_mv),
            phonAuracastState: Int(st.auracast_state),
            phonBroadcastId: st.broadcast_id,
            phonSmartAncConfig: smartCfg,
            phonSmartAncTelemetry: smartTelem,
            phonFitCalibResult: fitRes,
            phonFitCompEnabled: fitCompEn,
            phonFitMaxBoostDbX10: fitMaxBoost
        )
    }

    private func installStateCallbackLocked(client: OpaquePointer) {
        var profile = phon_device_profile_t()
        if phon_openhaylou_client_get_profile(client, &profile) == Int32(PHON_OK.rawValue) {
            stateBox.lock.withLock {
                stateBox.cachedCapabilities = Self.mapProfileCapabilities(profile)
                let disp = Self.stringFromCTuple(profile.display_name)
                let proj = Self.stringFromCTuple(profile.project_name)
                stateBox.cachedModelDisplayName = disp.isEmpty ? "Haylou S40" : disp
                stateBox.cachedModelCode = proj.isEmpty ? "S40" : proj
                stateBox.cachedFormFactor = Self.mapProfileFormFactor(profile)
            }
        }

        let boxPtr = Unmanaged.passUnretained(stateBox).toOpaque()
        phon_openhaylou_client_set_state_callback(
            client,
            { statePtr, userData in
                guard let statePtr, let userData else { return }
                let box = Unmanaged<StateCallbackBox>.fromOpaque(userData).takeUnretainedValue()
                let (cb, caps, dispName, modelCode, form) = box.lock.withLock {
                    (
                        box.handler,
                        box.cachedCapabilities,
                        box.cachedModelDisplayName,
                        box.cachedModelCode,
                        box.cachedFormFactor
                    )
                }
                guard let cb else { return }
                let snapshot = CPhonCoreClient.mapSnapshot(
                    state: statePtr.pointee,
                    capabilities: caps,
                    modelDisplayName: dispName,
                    modelCode: modelCode,
                    formFactor: form
                )
                cb(snapshot)
            },
            boxPtr
        )
    }

    private func readSnapshotLocked(client: OpaquePointer) throws -> CoreSessionSnapshot {
        var cState = phon_openhaylou_state_t()
        let rc = phon_openhaylou_client_get_state(client, &cState)
        guard rc == Int32(PHON_OK.rawValue) else {
            throw OpenHaylouCoreError(code: rc, client: client)
        }

        var cProfile = phon_device_profile_t()
        var caps = DeviceCapabilities.s40Default
        var modelDisplayName = "Haylou S40"
        var modelCode = "S40"
        var formFactor: DeviceFormFactor = .headset
        if phon_openhaylou_client_get_profile(client, &cProfile) == Int32(PHON_OK.rawValue) {
            caps = Self.mapProfileCapabilities(cProfile)
            let disp = Self.stringFromCTuple(cProfile.display_name)
            let proj = Self.stringFromCTuple(cProfile.project_name)
            if !disp.isEmpty { modelDisplayName = disp }
            if !proj.isEmpty { modelCode = proj }
            formFactor = Self.mapProfileFormFactor(cProfile)

            stateBox.lock.withLock {
                stateBox.cachedCapabilities = caps
                stateBox.cachedModelDisplayName = modelDisplayName
                stateBox.cachedModelCode = modelCode
                stateBox.cachedFormFactor = formFactor
            }
        }

        lastSpatialModeRaw = cState.spatial_mode
        lastSpatialSceneRaw = cState.spatial_scene

        return Self.mapSnapshot(
            state: cState,
            capabilities: caps,
            modelDisplayName: modelDisplayName,
            modelCode: modelCode,
            formFactor: formFactor
        )
    }

    private func teardownHandlesSync() {
        if DispatchQueue.getSpecific(key: Self.queueKey) != nil {
            teardownHandlesLocked()
        } else {
            workerQueue.sync {
                teardownHandlesLocked()
            }
        }
    }

    private static let queueKey = DispatchSpecificKey<UInt8>()

    private func teardownHandlesLocked() {
        let (client, ofClient, sim, custom, retained) = handleLock.withLock { () -> (OpaquePointer?, OpaquePointer?, OpaquePointer?, OpaquePointer?, Unmanaged<PlatformTransportBox>?) in
            let current = (clientPtr, phonClientPtr, simTransportPtr, customTransportPtr, retainedPlatformBox)
            clientPtr = nil
            phonClientPtr = nil
            simTransportPtr = nil
            customTransportPtr = nil
            retainedPlatformBox = nil
            phonActiveCaps = nil
            phonLastSmartAncConfig = PhonSmartAncConfig()
            phonLastSmartAncTelemetry = PhonSmartAncTelemetry()
            phonLastFitCalib = PhonFitCalibResult()
            phonFitCompEnabled = true
            phonFitMaxBoostDbX10 = 40
            phonLastWearDetection = true
            phonBuildInfo = nil
            phonModelId = UInt16(PHON_MODEL_UNKNOWN.rawValue)
            phonDeviceName = "Phon Device"
            return current
        }

        if let retained {
            let box = retained.takeUnretainedValue()
            box.transport.setInboundHandler(nil)
            rxQueue.sync {
                if let ptr = box.currentTransportPointer() {
                    "teardown".withCString { cReason in
                        phon_transport_deliver_state(ptr, UInt8(PHON_CHANNEL_RCSP_SPP.rawValue), false, cReason)
                        phon_transport_deliver_state(ptr, UInt8(PHON_CHANNEL_PHON_GATT.rawValue), false, cReason)
                    }
                }
                box.detachCTransport()
            }
        }

        if let client {
            phon_openhaylou_client_set_state_callback(client, nil, nil)
            // Wakes any in-flight OTA wait on `otaQueue` immediately before draining `otaQueue`
            phon_openhaylou_client_disconnect(client)
        }
        if let ofClient {
            phon_gatt_set_snapshot_callback(ofClient, nil, nil)
            stateBox.lock.withLock {
                stateBox.phonClient = nil
                stateBox.lastMultipoint = nil
            }
            phon_gatt_disconnect(ofClient)
        }
        otaQueue.sync {}
        adapterLifecycleLock.withLock {}

        if let client {
            phon_openhaylou_client_destroy(client)
        }
        if let ofClient {
            phon_gatt_client_destroy(ofClient)
        }
        if let sim {
            phon_transport_destroy(sim)
        }
        if let custom {
            phon_transport_destroy(custom)
        }
        if let retained {
            retained.release()
        }
    }

    // MARK: - Pure Static Mapping Helpers

    private static func mapSnapshot(
        state: phon_openhaylou_state_t,
        capabilities: DeviceCapabilities,
        modelDisplayName: String,
        modelCode: String,
        formFactor: DeviceFormFactor
    ) -> CoreSessionSnapshot {
        let btName = stringFromCTuple(state.bluetooth_name)
        let hwVer = stringFromCTuple(state.hardware_version)
        let fwVer = stringFromCTuple(state.firmware_version)

        let identity = DeviceIdentity(
            bluetoothName: btName.isEmpty ? modelDisplayName : btName,
            modelDisplayName: modelDisplayName,
            modelCode: modelCode,
            pid: state.pid == 0 ? 0x0022 : state.pid,
            formFactor: formFactor,
            hardwareVersion: hwVer.isEmpty ? "1.0" : hwVer,
            firmwareVersion: fwVer.isEmpty ? "Unknown" : fwVer,
            chipFamily: "Haylou",
            protocolVersion: state.comm_protocol_version,
            redactedAddress: PiiRedactor.redactedMac
        )

        let battery = BatteryTelemetry(
            headsetPercent: state.single_battery_pct >= 0 ? Int(state.single_battery_pct) : nil,
            leftPercent: state.left_battery_pct >= 0 ? Int(state.left_battery_pct) : nil,
            rightPercent: state.right_battery_pct >= 0 ? Int(state.right_battery_pct) : nil,
            casePercent: state.case_battery_pct >= 0 ? Int(state.case_battery_pct) : nil,
            isLeftCharging: state.left_charging,
            isRightCharging: state.right_charging,
            isCaseCharging: state.case_charging
        )

        let listeningMode = ListeningMode(rawValue: Int(state.anc_mode)) ?? .off

        let ancLevel: NoiseReductionLevel
        switch UInt32(state.anc_depth) {
        case PHON_OH_ANC_DEPTH_LOW.rawValue: ancLevel = .gentle
        case PHON_OH_ANC_DEPTH_MEDIUM.rawValue: ancLevel = .balanced
        default: ancLevel = .deep
        }

        let eqSelection: ActiveEqSelection
        switch UInt32(state.sound_market_preset) {
        case PHON_MARKET_MODE_6.rawValue:
            eqSelection = .soundMarket(.vocalClarity)
        case PHON_MARKET_MODE_7.rawValue:
            eqSelection = .soundMarket(.warmAcoustic)
        case PHON_MARKET_MODE_8.rawValue:
            eqSelection = .soundMarket(.studioMonitor)
        case PHON_MARKET_MODE_9.rawValue:
            eqSelection = .soundMarket(.brightTreble)
        default:
            if state.eq_preset == UInt8(PHON_EQ_CUSTOM.rawValue) {
                eqSelection = .custom(nil)
            } else if let builtIn = BuiltInEqPreset(rawValue: state.eq_preset) {
                eqSelection = .builtIn(builtIn)
            } else {
                eqSelection = .builtIn(.balancedDefault)
            }
        }

        let freqs: [UInt16] = withUnsafeBytes(of: state.custom_eq.frequencies_hz) {
            Array($0.bindMemory(to: UInt16.self))
        }
        let gains: [Float] = withUnsafeBytes(of: state.custom_eq.gains_db) {
            Array($0.bindMemory(to: Float.self))
        }
        let qs: [Float] = withUnsafeBytes(of: state.custom_eq.q_factors) {
            Array($0.bindMemory(to: Float.self))
        }
        let customBands: [EqualizerBand] = (0..<Int(PHON_EQ_BAND_COUNT)).map { idx in
            let hz = (idx < freqs.count && freqs[idx] > 0)
                ? Int(freqs[idx])
                : EqualizerBand.canonicalFrequenciesHz[idx]
            let db = idx < gains.count ? Double(gains[idx]) : 0.0
            let q = (idx < qs.count && qs[idx] > 0) ? Double(qs[idx]) : 0.7
            return EqualizerBand(index: idx, frequencyHz: hz, gainDb: db, qFactor: q)
        }

        let spatialMode = SpatialAudioMode(rawValue: state.spatial_mode) ?? .off
        let spatialScene = SpatialAudioScene(rawValue: state.spatial_scene) ?? .music

        let rawPeers = [state.connected_peers.0, state.connected_peers.1]
        let peerCount = min(Int(state.connected_peer_count), rawPeers.count)
        var peers: [MultipointPeer] = []
        for idx in 0..<peerCount {
            let p = rawPeers[idx]
            let rawName = stringFromCTuple(p.name)
            let friendlyName: String
            if rawName.isEmpty || rawName == "Studio Host" {
                friendlyName = (idx == 0) ? "This iPhone" : "Secondary Device"
            } else {
                friendlyName = rawName
            }
            peers.append(
                MultipointPeer(
                    slotIndex: idx,
                    displayName: friendlyName,
                    redactedAddress: PiiRedactor.redactedMac,
                    isCurrentHost: idx == 0
                )
            )
        }

        let autoOff = AutoOffTimerOption(rawValue: Int(state.auto_off_minutes)) ?? .never

        let rawGestures = [
            state.gestures.0, state.gestures.1, state.gestures.2, state.gestures.3,
            state.gestures.4, state.gestures.5, state.gestures.6, state.gestures.7
        ]
        let gCount = min(Int(state.gesture_count), rawGestures.count)
        var gestures: [GestureBinding] = []
        if capabilities.supportsTouchGestures {
            gestures = GestureBinding.emptyTouchTemplate
            if gCount > 0 {
                for idx in 0..<gCount {
                    let g = rawGestures[idx]
                    let side: EarSide = g.right_side ? .right : .left
                    if let trig = fromCTrigger(g.trigger) {
                        let act = fromCAction(g.action)
                        if let existingIdx = gestures.firstIndex(where: { $0.side == side && $0.trigger == trig }) {
                            gestures[existingIdx].action = act
                        }
                    }
                }
            }
        }

        return CoreSessionSnapshot(
            identity: identity,
            capabilities: capabilities,
            battery: battery,
            listeningMode: listeningMode,
            ancLevel: ancLevel,
            windNoiseReduction: state.wind_noise_reduction,
            eqSelection: eqSelection,
            customBands: customBands,
            spatialMode: spatialMode,
            spatialScene: spatialScene,
            gameModeEnabled: state.game_mode_enabled,
            multipointEnabled: state.multipoint_enabled,
            multipointPeers: peers,
            ldacEnabled: state.ldac_enabled,
            wearDetectionEnabled: state.wear_detection_enabled,
            autoOffTimer: autoOff,
            isFindingDevice: state.find_my_ringing,
            gestures: gestures,
            touchSleepModeEnabled: state.touch_sleep_mode_enabled
        )
    }

    private static func mapProfileCapabilities(_ profile: phon_device_profile_t) -> DeviceCapabilities {
        var out = mapCapabilities(profile.capabilities)
        let rawPresets = withUnsafeBytes(of: profile.supported_eq_presets) {
            Array($0.bindMemory(to: UInt8.self))
        }
        let count = min(Int(profile.supported_eq_preset_count), rawPresets.count)
        if count > 0 {
            let mapped = rawPresets.prefix(count).compactMap { BuiltInEqPreset(rawValue: $0) }
            if !mapped.isEmpty {
                out.supportedEqPresets = mapped
            }
        }
        return out
    }

    private static func mapCapabilities(_ c: phon_device_capabilities_t) -> DeviceCapabilities {
        DeviceCapabilities(
            supportsAnc: c.supports_anc,
            supportsTransparency: c.supports_transparency,
            supportsAdaptiveAnc: c.supports_adaptive_anc,
            supportsAncDepth: c.supports_anc_depth,
            supportsWindNoiseReduction: c.supports_wind_noise_reduction,
            supportsBuiltInEq: c.supports_eq_presets,
            supportsCustomEq10Band: c.supports_custom_eq_10band,
            supportsSoundMarketEq: c.supports_sound_market,
            supportsSpatialAudio: c.supports_spatial_audio,
            supportsGameMode: c.supports_game_mode,
            supportsMultipoint: c.supports_multipoint,
            supportsLdac: c.supports_ldac,
            supportsTouchGestures: c.supports_touch_gestures,
            supportsTouchSleepMode: c.supports_touch_sleep_mode,
            supportsFindMyDevice: c.supports_find_device,
            supportsRename: c.supports_bluetooth_rename,
            supportsFactoryReset: c.supports_factory_reset,
            supportsWearDetection: c.supports_wear_detection,
            supportsAutoOffTimer: c.supports_auto_off_timer,
            supportsDualEarbudBattery: c.supports_tws_battery,
            supportsJieliOta: c.supports_jieli_ufw_ota
        )
    }

    private static func mapProfileFormFactor(_ profile: phon_device_profile_t) -> DeviceFormFactor {
        switch UInt32(profile.form_factor) {
        case PHON_FORM_TWS_IN_EAR.rawValue:
            return .tws
        case PHON_FORM_OPEN_EAR_BONE.rawValue, PHON_FORM_OPEN_EAR_CLIP.rawValue:
            return .openBack
        default:
            switch profile.group_type {
            case 1: return .tws
            case 2: return .openBack
            default: return .headset
            }
        }
    }

    public static func toCTrigger(_ trigger: GestureTrigger) -> UInt8 {
        switch trigger {
        case .singleTap: return UInt8(PHON_OH_GESTURE_SINGLE_TAP.rawValue)
        case .doubleTap: return UInt8(PHON_OH_GESTURE_DOUBLE_TAP.rawValue)
        case .tripleTap: return UInt8(PHON_OH_GESTURE_TRIPLE_TAP.rawValue)
        case .longPress: return UInt8(PHON_OH_GESTURE_LONG_PRESS.rawValue)
        }
    }

    public static func fromCTrigger(_ raw: UInt8) -> GestureTrigger? {
        switch UInt32(raw) {
        case PHON_OH_GESTURE_SINGLE_TAP.rawValue: return .singleTap
        case PHON_OH_GESTURE_DOUBLE_TAP.rawValue: return .doubleTap
        case PHON_OH_GESTURE_TRIPLE_TAP.rawValue: return .tripleTap
        case PHON_OH_GESTURE_LONG_PRESS.rawValue: return .longPress
        default: return nil
        }
    }

    public static func toCAction(_ action: GestureAction) -> UInt8 {
        switch action {
        case .voiceAssistant: return UInt8(PHON_ACTION_VOICE_ASSISTANT.rawValue)
        case .playPause: return UInt8(PHON_ACTION_PLAY_PAUSE.rawValue)
        case .previousTrack: return UInt8(PHON_ACTION_PREV_TRACK.rawValue)
        case .nextTrack: return UInt8(PHON_ACTION_NEXT_TRACK.rawValue)
        case .volumeUp: return UInt8(PHON_ACTION_VOL_UP.rawValue)
        case .volumeDown: return UInt8(PHON_ACTION_VOL_DOWN.rawValue)
        case .cycleListeningMode: return UInt8(PHON_ACTION_CYCLE_ANC.rawValue)
        case .gameModeToggle: return UInt8(PHON_ACTION_TOGGLE_GAME_MODE.rawValue)
        case .none: return UInt8(PHON_ACTION_NONE.rawValue)
        }
    }

    public static func fromCAction(_ raw: UInt8) -> GestureAction {
        switch UInt32(raw) {
        case PHON_ACTION_VOICE_ASSISTANT.rawValue: return .voiceAssistant
        case PHON_ACTION_PLAY_PAUSE.rawValue: return .playPause
        case PHON_ACTION_PREV_TRACK.rawValue: return .previousTrack
        case PHON_ACTION_NEXT_TRACK.rawValue: return .nextTrack
        case PHON_ACTION_VOL_UP.rawValue: return .volumeUp
        case PHON_ACTION_VOL_DOWN.rawValue: return .volumeDown
        case PHON_ACTION_CYCLE_ANC.rawValue: return .cycleListeningMode
        case PHON_ACTION_TOGGLE_GAME_MODE.rawValue: return .gameModeToggle
        case PHON_ACTION_NONE.rawValue: return .none
        default: return .none
        }
    }

    private static func mapOtaProgress(_ p: phon_rcsp_ota_progress_t) -> OtaCoordinatorPhase {
        switch UInt32(p.phase) {
        case PHON_RCSP_OTA_IDLE.rawValue, PHON_RCSP_OTA_VALIDATING_UFW.rawValue, PHON_RCSP_OTA_PRIMING_SPP_SLOT.rawValue:
            return .primingSppSlot
        case PHON_RCSP_OTA_AUTHENTICATING.rawValue:
            return .authenticating
        case PHON_RCSP_OTA_QUERYING_TARGET_INFO.rawValue:
            return .readingTargetInfo
        case PHON_RCSP_OTA_READING_FILE_OFFSET.rawValue, PHON_RCSP_OTA_INQUIRING_CAN_UPDATE.rawValue:
            return .inquiringPackage
        case PHON_RCSP_OTA_ENTERING_UPDATE_MODE.rawValue:
            return .enteringUpdateMode
        case PHON_RCSP_OTA_TRANSFERRING_BLOCKS.rawValue:
            let frac = Double(min(max(p.percent / 100.0, 0.0), 1.0))
            return .transferringBlocks(
                progress: frac,
                offset: p.bytes_transferred,
                total: p.total_bytes
            )
        case PHON_RCSP_OTA_VERIFYING_ON_DEVICE.rawValue:
            return .verifyingBankCrc
        case PHON_RCSP_OTA_REBOOTING.rawValue:
            return .rebootingDevice
        case PHON_RCSP_OTA_SUCCEEDED.rawValue:
            return .completed
        case PHON_RCSP_OTA_CANCELLED.rawValue:
            return .failed(reason: "Update cancelled.")
        case PHON_RCSP_OTA_FAILED.rawValue:
            let detail = stringFromCTuple(p.message)
            return .failed(reason: OpenHaylouDeviceStore.friendlyOtaFailureReason(code: -1, detail: detail))
        default:
            return .idle
        }
    }

    private static func toCSmartAncConfig(_ cfg: PhonSmartAncConfig) -> phon_smart_anc_config_t {
        phon_smart_anc_config_t(
            quiet_room_mode: cfg.quietRoomMode.rawValue,
            manual_ff_q14: min(cfg.manualFfQ14, 16384),
            manual_fb_q14: min(cfg.manualFbQ14, 16384),
            quiet_min_fb_pct: UInt8(clamping: max(10, min(100, cfg.quietMinFbPct))),
            wind_mode: cfg.windMode.rawValue,
            wind_sens: UInt8(clamping: max(0, min(100, cfg.windSens))),
            hood_mode: cfg.hoodMode.rawValue,
            hood_sens: UInt8(clamping: max(0, min(100, cfg.hoodSens))),
            anti_shock_en: cfg.antiShockEnabled,
            anti_shock_sens: UInt8(clamping: max(0, min(100, cfg.antiShockSens))),
            hum_en: cfg.humEnabled,
            hum_interval_ms: UInt16(clamping: max(40, min(2000, cfg.humIntervalMs))),
            hum_max_boost_db_x10: UInt8(clamping: max(10, min(60, cfg.humMaxBoostDbX10))),
            hum_q_x10: UInt8(clamping: max(20, min(100, cfg.humQX10))),
            trans_profile: cfg.transProfile.rawValue,
            trans_gain_q14: min(cfg.transGainQ14, 24576),
            speak_to_chat_en: cfg.speakToChatEnabled,
            speak_sens: UInt8(clamping: max(0, min(100, cfg.speakSens))),
            speak_hold_s: UInt8(clamping: max(2, min(20, cfg.speakHoldS))),
            speak_duck_pct: UInt8(clamping: max(0, min(90, cfg.speakDuckPct)))
        )
    }

    private static func fromCSmartAncConfig(_ c: phon_smart_anc_config_t) -> PhonSmartAncConfig {
        PhonSmartAncConfig(
            quietRoomMode: PhonQuietRoomMode(rawValue: c.quiet_room_mode) ?? .auto,
            manualFfQ14: c.manual_ff_q14,
            manualFbQ14: c.manual_fb_q14,
            quietMinFbPct: Int(c.quiet_min_fb_pct),
            windMode: PhonWindMode(rawValue: c.wind_mode) ?? .auto,
            windSens: Int(c.wind_sens),
            hoodMode: PhonHoodMode(rawValue: c.hood_mode) ?? .auto,
            hoodSens: Int(c.hood_sens),
            antiShockEnabled: c.anti_shock_en,
            antiShockSens: Int(c.anti_shock_sens),
            humEnabled: c.hum_en,
            humIntervalMs: Int(c.hum_interval_ms),
            humMaxBoostDbX10: Int(c.hum_max_boost_db_x10),
            humQX10: Int(c.hum_q_x10),
            transProfile: PhonTransProfile(rawValue: c.trans_profile) ?? .natural,
            transGainQ14: c.trans_gain_q14,
            speakToChatEnabled: c.speak_to_chat_en,
            speakSens: Int(c.speak_sens),
            speakHoldS: Int(c.speak_hold_s),
            speakDuckPct: Int(c.speak_duck_pct)
        )
    }

    private static func fromCSmartAncTelemetry(_ c: phon_smart_anc_telemetry_t) -> PhonSmartAncTelemetry {
        PhonSmartAncTelemetry(
            effFfQ14: c.eff_ff_q14,
            effFbQ14: c.eff_fb_q14,
            ambientLfDb: Int(c.ambient_lf_db),
            ambientHfDb: Int(c.ambient_hf_db),
            windLevelPct: Int(c.wind_level_pct),
            hoodLevelPct: Int(c.hood_level_pct),
            humFreqHz: Int(c.hum_freq_hz),
            humProminenceDbX10: Int(c.hum_prominence_db_x10),
            stateFlags: c.state_flags,
            sealScoreLPct: Int(c.seal_score_l_pct),
            sealScoreRPct: Int(c.seal_score_r_pct),
            leakLDbX10: Int(c.leak_l_db_x10),
            leakRDbX10: Int(c.leak_r_db_x10),
            fitCompLDbX10: Int(c.fit_comp_l_db_x10),
            fitCompRDbX10: Int(c.fit_comp_r_db_x10),
            dmaFrames: c.dma_frames
        )
    }

    private static func fromCFitCalibResult(_ c: phon_fit_calib_result_t) -> PhonFitCalibResult {
        PhonFitCalibResult(
            fitState: PhonFitState(rawValue: c.fit_state) ?? .idle,
            flags: c.flags,
            maxBoostDbX10: Int(c.max_boost_db_x10),
            sealScoreLPct: Int(c.seal_score_l_pct),
            sealScoreRPct: Int(c.seal_score_r_pct),
            leakLDbX10: Int(c.leak_l_db_x10),
            leakRDbX10: Int(c.leak_r_db_x10),
            appliedCompLDbX10: Int(c.applied_comp_l_db_x10),
            appliedCompRDbX10: Int(c.applied_comp_r_db_x10)
        )
    }

    public func applyProPeqStudio(bands: [ProPeqBand], preampDb: Double, persistFlash: Bool) async throws {
        _ = persistFlash
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return
            }
            var devStatus: UInt8 = 0
            let pre = Float(preampDb)
            let preRc = phon_gatt_set_peq_preamp(ofClient, pre, pre, 3000, &devStatus)
            guard preRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: preRc) }

            let maxSlots = self.handleLock.withLock({ self.phonFactoryCompEnabled ? 54 : Int(PHON_PEQ_MAX_BANDS) })
            let capped = Array(bands.prefix(maxSlots))
            let hwBands = Self.makeCPeqBandArray(from: capped, padTo: maxSlots)
            let chunkSize = 8
            var offset = 0
            while offset < hwBands.count {
                let end = min(offset + chunkSize, hwBands.count)
                let slice = Array(hwBands[offset..<end])
                let rc = slice.withUnsafeBufferPointer { buf in
                    phon_gatt_set_peq_bands(ofClient, buf.baseAddress, buf.count, 3000, &devStatus)
                }
                guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
                offset = end
            }
            var actualRate: UInt32 = 0
            let commitRc = phon_gatt_commit_peq(ofClient, 0, 3000, &actualRate, &devStatus)
            guard commitRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: commitRc) }
        }
    }

    public func applyProPeqDelta(
        bands: [ProPeqBand],
        preampDb: Double,
        globalBypass: Bool,
        autoPreamp: Bool,
        soloActive: Bool,
        soloSlot: UInt8,
        persistFlash: Bool
    ) async throws {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return
            }
            let (caps, factoryComp) = self.handleLock.withLock {
                (self.phonActiveCaps, self.phonFactoryCompEnabled)
            }
            let hasFastDelta = ((caps?.featureFlags ?? 0) & (UInt64(1) << 27)) != 0
            let maxSlots = factoryComp ? 54 : Int(PHON_PEQ_MAX_BANDS)
            let capped = Array(bands.filter { $0.layer != .base }.prefix(maxSlots))

            if hasFastDelta {
                let hwBands = Self.makeCPeqBandArray(from: capped, padTo: nil)
                var baseFlags: UInt8 = 0
                if globalBypass { baseFlags |= UInt8(PHON_PEQ_STUDIO_REQ_BYPASS) }
                if autoPreamp { baseFlags |= UInt8(PHON_PEQ_STUDIO_REQ_AUTO_PREAMP) }

                let validSolo = soloActive && Int(soloSlot) < hwBands.count
                let soloMode: UInt8 = validSolo ? 2 : 0
                let wireSoloSlot: UInt8 = validSolo ? soloSlot : 0
                let pre = Float(preampDb)
                var devStatus: UInt8 = 0

                if !persistFlash && hwBands.count <= 30 {
                    let flags = baseFlags | UInt8(PHON_PEQ_STUDIO_REQ_REPLACE_ALL) | UInt8(PHON_PEQ_STUDIO_REQ_APPLY_PREAMP)
                    hwBands.withUnsafeBufferPointer { buf in
                        var req = phon_peq_delta_request_t(
                            flags: flags,
                            solo_mode: soloMode,
                            solo_slot: wireSoloSlot,
                            preamp_left_db: pre,
                            preamp_right_db: pre,
                            bands: buf.baseAddress,
                            band_count: buf.count
                        )
                        phon_gatt_submit_peq_delta_conflated(ofClient, &req, 2000)
                    }
                } else {
                    var ack = phon_peq_studio_ack_t()
                    var offset = 0
                    var first = true
                    repeat {
                        let end = min(offset + 30, hwBands.count)
                        let slice = offset < end ? Array(hwBands[offset..<end]) : []
                        var flags = baseFlags
                        if first {
                            flags |= UInt8(PHON_PEQ_STUDIO_REQ_REPLACE_ALL) | UInt8(PHON_PEQ_STUDIO_REQ_APPLY_PREAMP)
                        }
                        let applyRc = slice.withUnsafeBufferPointer { buf -> Int32 in
                            var req = phon_peq_delta_request_t(
                                flags: flags,
                                solo_mode: soloMode,
                                solo_slot: wireSoloSlot,
                                preamp_left_db: pre,
                                preamp_right_db: pre,
                                bands: buf.baseAddress,
                                band_count: buf.count
                            )
                            return phon_gatt_apply_peq_studio_delta(ofClient, &req, &ack, 3000, &devStatus)
                        }
                        guard applyRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: applyRc) }
                        first = false
                        offset = end
                    } while offset < hwBands.count

                    if persistFlash {
                        let saveRc = phon_gatt_save_peq_studio_to_flash(ofClient, &ack, 3000, &devStatus)
                        guard saveRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: saveRc) }
                    }
                }
                return
            }

            // Legacy 0x11 fallback when connected to Wave 1 Phon
            var devStatus: UInt8 = 0
            let pre = Float(preampDb)
            let preRc = phon_gatt_set_peq_preamp(ofClient, pre, pre, 3000, &devStatus)
            guard preRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: preRc) }
            let hwBands = Self.makeCPeqBandArray(from: capped, padTo: maxSlots)
            var offset = 0
            while offset < hwBands.count {
                let end = min(offset + 8, hwBands.count)
                let slice = Array(hwBands[offset..<end])
                let rc = slice.withUnsafeBufferPointer { buf in
                    phon_gatt_set_peq_bands(ofClient, buf.baseAddress, buf.count, 3000, &devStatus)
                }
                guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
                offset = end
            }
            var actualRate: UInt32 = 0
            let commitRc = phon_gatt_commit_peq(ofClient, 0, 3000, &actualRate, &devStatus)
            guard commitRc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: commitRc) }
        }
    }

    public func revertProPeqStudio() async throws {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else { return }
            let caps = self.handleLock.withLock { self.phonActiveCaps }
            guard ((caps?.featureFlags ?? 0) & (UInt64(1) << 27)) != 0 else { return }
            var ack = phon_peq_studio_ack_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_revert_peq_studio(ofClient, &ack, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
        }
    }

    public func setPsychoacoustics(_ config: PsychoacousticsSettings) async throws {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else { return }
            let caps = self.handleLock.withLock { self.phonActiveCaps }
            guard ((caps?.featureFlags ?? 0) & (UInt64(1) << 28)) != 0 else { return }
            var c = Self.toCPsychoConfig(config)
            phon_gatt_set_psychoacoustics_optimistic(ofClient, &c, 2500)
        }
    }

    public func setConvolverParams(enabled: Bool, wetPct: Int, gainDbX10: Int) async throws {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else { return }
            let caps = self.handleLock.withLock { self.phonActiveCaps }
            guard ((caps?.featureFlags ?? 0) & (UInt64(1) << 29)) != 0 else { return }
            let clampedWet = UInt8(min(max(wetPct, 0), 100))
            let clampedGain = Int8(min(max(gainDbX10, -120), 60))
            phon_gatt_set_convolver_params_optimistic(ofClient, enabled, clampedWet, clampedGain, 2500)
        }
    }

    public func uploadConvolverWav(_ data: Data) async throws -> ConvolverSettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                var info = phon_ir_info_t()
                let rc = data.withUnsafeBytes { raw -> Int32 in
                    guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                    return phon_convolver_parse_wav(base, data.count, UInt16(PHON_CONVOLVER_MAX_TAPS), &info)
                }
                guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
                return ConvolverSettings(
                    enabled: true,
                    wetPct: 100,
                    gainDbX10: 0,
                    channels: Int(info.channels),
                    loadedTaps: Int(info.taps),
                    maxTaps: Int(PHON_CONVOLVER_MAX_TAPS),
                    sampleRateHz: Int(info.sample_rate_hz)
                )
            }
            var status = phon_convolver_status_t()
            var devStatus: UInt8 = 0
            let rc = data.withUnsafeBytes { raw -> Int32 in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return phon_gatt_upload_convolver_wav(
                    ofClient,
                    base,
                    data.count,
                    UInt16(PHON_CONVOLVER_MAX_TAPS),
                    &status,
                    5000,
                    &devStatus
                )
            }
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCConvolverStatus(status)
        }
    }

    public func clearConvolverIr() async throws {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else { return }
            let caps = self.handleLock.withLock { self.phonActiveCaps }
            guard ((caps?.featureFlags ?? 0) & (UInt64(1) << 29)) != 0 else { return }
            var status = phon_convolver_status_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_clear_convolver_ir(ofClient, &status, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
        }
    }

    public func loadConvolverBuiltinPreset(presetId: UInt8) async throws -> ConvolverSettings {
        try await runOnWorker {
            let preset = ConvolverBuiltinPreset(rawValue: presetId)
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return ConvolverSettings(
                    enabled: true,
                    wetPct: 100,
                    gainDbX10: 0,
                    channels: 2,
                    loadedTaps: preset?.taps ?? 256,
                    maxTaps: Int(PHON_CONVOLVER_MAX_TAPS),
                    sampleRateHz: 48_000,
                    loadedIrName: preset?.title
                )
            }
            let caps = self.handleLock.withLock { self.phonActiveCaps }
            guard ((caps?.featureFlags ?? 0) & (UInt64(1) << 29)) != 0 else {
                throw OpenHaylouCoreError(code: Int32(PHON_ERR_UNSUPPORTED.rawValue))
            }
            let rc = phon_gatt_load_convolver_builtin_preset(ofClient, presetId, 2000)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            var status = phon_convolver_status_t()
            var devStatus: UInt8 = 0
            if phon_gatt_get_convolver_status(ofClient, &status, 2000, &devStatus) == Int32(PHON_OK.rawValue) {
                var mapped = Self.fromCConvolverStatus(status)
                mapped.loadedIrName = preset?.title
                return mapped
            }
            return ConvolverSettings(
                enabled: true,
                wetPct: 100,
                gainDbX10: 0,
                channels: 2,
                loadedTaps: preset?.taps ?? 256,
                maxTaps: Int(PHON_CONVOLVER_MAX_TAPS),
                sampleRateHz: 48_000,
                loadedIrName: preset?.title
            )
        }
    }

    public func setPeripherals(_ config: PeripheralsSettings) async throws {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else { return }
            let caps = self.handleLock.withLock { self.phonActiveCaps }
            guard ((caps?.featureFlags ?? 0) & (UInt64(1) << 30)) != 0 else { return }
            var c = Self.toCPeripheralConfig(config)
            self.handleLock.withLock { self.phonLastWearDetection = config.imuWearEnabled }
            phon_gatt_set_peripheral_config_optimistic(ofClient, &c, 2500)
        }
    }

    private static func makeCPeqBand(
        index: Int,
        channelMask: UInt8 = 3,
        enabled: Bool,
        type: UInt8,
        frequencyHz: Float,
        q: Float,
        gainDb: Float,
        layer: PeqLayerKind
    ) -> phon_peq_band_t {
        phon_peq_band_t(
            index: UInt8(index),
            channel_mask: channelMask,
            enabled: enabled,
            type: type,
            frequency_hz: frequencyHz,
            q: q,
            gain_db: gainDb,
            layer: layer.rawValue
        )
    }

    private static func makeCPeqBandArray(from bands: [ProPeqBand], padTo totalSlots: Int?) -> [phon_peq_band_t] {
        var result: [phon_peq_band_t] = []
        result.reserveCapacity(totalSlots ?? bands.count)
        for (idx, b) in bands.enumerated() {
            result.append(
                makeCPeqBand(
                    index: idx,
                    enabled: b.enabled,
                    type: b.type.rawValue,
                    frequencyHz: Float(b.frequencyHz),
                    q: Float(b.q),
                    gainDb: Float(b.gainDb),
                    layer: b.layer
                )
            )
        }
        if let totalSlots, bands.count < totalSlots {
            for idx in bands.count..<totalSlots {
                result.append(
                    makeCPeqBand(
                        index: idx,
                        enabled: false,
                        type: 0,
                        frequencyHz: 1000.0,
                        q: 1.0,
                        gainDb: 0.0,
                        layer: .base
                    )
                )
            }
        }
        return result
    }

    public func fetchPeqStudioHeader() async -> (flags: UInt8, activeBands: Int, preampDb: Double)? {
        try? await runOnWorker { () -> (flags: UInt8, activeBands: Int, preampDb: Double)? in
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else { return nil }
            let flags = self.handleLock.withLock { self.phonActiveCaps?.featureFlags ?? 0 }
            guard (flags & (UInt64(1) << 27)) != 0 else { return nil }
            var devStatus: UInt8 = 0
            var st = phon_peq_studio_state_t()
            guard phon_gatt_get_peq_studio_state(ofClient, &st, 2500, &devStatus) == Int32(PHON_OK.rawValue) else {
                return nil
            }
            return (flags: st.flags, activeBands: Int(st.active_band_count), preampDb: Double(st.preamp_left_db))
        }
    }

    public func fetchPeqStudioBands() async -> [ProPeqBand]? {
        try? await runOnWorker { () -> [ProPeqBand]? in
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else { return nil }
            let flags = self.handleLock.withLock { self.phonActiveCaps?.featureFlags ?? 0 }
            guard (flags & (UInt64(1) << 27)) != 0 else { return nil }
            var devStatus: UInt8 = 0
            var rawBands = [phon_peq_band_t](
                repeating: phon_peq_band_t(),
                count: Int(PHON_PEQ_MAX_BANDS)
            )
            var outCount: Int = 0
            let rc = rawBands.withUnsafeMutableBufferPointer { buf in
                phon_gatt_get_peq_studio_bands(ofClient, buf.baseAddress, buf.count, &outCount, 2500, &devStatus)
            }
            guard rc == Int32(PHON_OK.rawValue) else { return nil }
            return rawBands.prefix(outCount).map { raw in
                let normalizedLayer = (raw.layer >= 1 && raw.layer <= 3) ? raw.layer : 1
                let layer = PeqLayerKind(rawValue: normalizedLayer) ?? .user
                let filterType = PeqFilterType(rawValue: raw.type) ?? .peaking
                return ProPeqBand(
                    layer: layer,
                    enabled: raw.enabled,
                    type: filterType,
                    frequencyHz: Double(raw.frequency_hz),
                    q: Double(raw.q),
                    gainDb: Double(raw.gain_db)
                )
            }
        }
    }

    public func fetchWave2State() async -> (PsychoacousticsSettings?, ConvolverSettings?, PeripheralsSettings?) {
        (try? await runOnWorker { () -> (PsychoacousticsSettings?, ConvolverSettings?, PeripheralsSettings?) in
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return (nil, nil, nil)
            }
            let flags = self.handleLock.withLock { self.phonActiveCaps?.featureFlags ?? 0 }
            var devStatus: UInt8 = 0
            var psyOut: PsychoacousticsSettings?
            var convOut: ConvolverSettings?
            var perOut: PeripheralsSettings?

            if (flags & (UInt64(1) << 28)) != 0 {
                var c = phon_psychoacoustics_config_t()
                if phon_gatt_get_psychoacoustics(ofClient, &c, 2500, &devStatus) == Int32(PHON_OK.rawValue) {
                    psyOut = Self.fromCPsychoConfig(c)
                }
            }
            if (flags & (UInt64(1) << 29)) != 0 {
                var c = phon_convolver_status_t()
                if phon_gatt_get_convolver_status(ofClient, &c, 2500, &devStatus) == Int32(PHON_OK.rawValue) {
                    convOut = Self.fromCConvolverStatus(c)
                }
            }
            if (flags & (UInt64(1) << 30)) != 0 {
                var c = phon_peripheral_config_t()
                if phon_gatt_get_peripheral_config(ofClient, &c, 2500, &devStatus) == Int32(PHON_OK.rawValue) {
                    perOut = Self.fromCPeripheralConfig(c)
                }
            }
            return (psyOut, convOut, perOut)
        }) ?? (nil, nil, nil)
    }

    private static func toCPsychoConfig(_ s: PsychoacousticsSettings) -> phon_psychoacoustics_config_t {
        var cfg = phon_psychoacoustics_config_t()
        phon_psychoacoustics_defaults(&cfg)
        cfg.loudness_enabled = s.fletcherMunsonEnabled
        cfg.loudness_reference_spl_db = UInt8(min(max(s.referenceSplDb, 65), 95))
        cfg.loudness_volume_pct = 0xFF // S40_PSYCHO_VOL_FOLLOW_A2DP: follow live A2DP volume step
        cfg.loudness_strength = Float(min(max(s.loudnessStrengthPct, 0), 100)) / 100.0
        cfg.loudness_auto_headroom = true
        phon_psychoacoustics_apply_bs2b_preset(&cfg, s.bs2bPreset.rawValue)
        cfg.mid_side_enabled = (s.midSideWidthPct != 100)
        cfg.stereo_width = Float(min(max(s.midSideWidthPct, 50), 150)) / 100.0
        cfg.clip_protect = true
        cfg.tube_warmth_enabled = s.warmTubeEnabled
        cfg.tube_drive = Float(min(max(s.warmTubeDrivePct, 0), 100)) / 100.0
        cfg.psycho_bass_enabled = s.psychoBassEnabled
        cfg.psycho_bass_cutoff_hz = UInt16(min(max(s.psychoBassCutoffHz, 60), 140))
        cfg.psycho_bass_blend = Float(min(max(s.psychoBassBlendPct, 0), 100)) / 100.0
        // Keep cfg.psycho_bass_drive at valid core default (1.0, valid range 0.5..2.0)
        return cfg
    }

    private static func fromCPsychoConfig(_ c: phon_psychoacoustics_config_t) -> PsychoacousticsSettings {
        PsychoacousticsSettings(
            fletcherMunsonEnabled: c.loudness_enabled,
            referenceSplDb: Int(c.loudness_reference_spl_db),
            loudnessStrengthPct: Int((c.loudness_strength * 100.0).rounded()),
            bs2bPreset: Bs2bCrossfeedPreset(rawValue: c.bs2b_preset) ?? .off,
            midSideWidthPct: Int((c.stereo_width * 100.0).rounded()),
            warmTubeEnabled: c.tube_warmth_enabled,
            warmTubeDrivePct: Int((c.tube_drive * 100.0).rounded()),
            psychoBassEnabled: c.psycho_bass_enabled,
            psychoBassBlendPct: Int((c.psycho_bass_blend * 100.0).rounded()),
            psychoBassCutoffHz: Int(c.psycho_bass_cutoff_hz)
        )
    }

    private static func fromCConvolverStatus(_ c: phon_convolver_status_t) -> ConvolverSettings {
        ConvolverSettings(
            enabled: c.enabled,
            wetPct: Int(c.wet_pct),
            gainDbX10: Int(c.gain_db_x10),
            channels: Int(c.channels),
            loadedTaps: Int(c.loaded_taps),
            maxTaps: Int(c.max_taps == 0 ? UInt16(PHON_CONVOLVER_MAX_TAPS) : c.max_taps),
            sampleRateHz: Int(c.sample_rate_hz == 0 ? 48_000 : c.sample_rate_hz)
        )
    }

    private static func toCPeripheralConfig(_ raw: PeripheralsSettings) -> phon_peripheral_config_t {
        let s = raw.healedForLedMode()
        var touchFlags: UInt8 = 0
        if s.touchEnabled { touchFlags |= UInt8(PHON_TOUCH_FLAG_ENABLED) }
        if s.palmTransparencyEnabled { touchFlags |= UInt8(PHON_TOUCH_FLAG_PALM_TRANSPARENCY) }
        if s.tapEnabled { touchFlags |= UInt8(PHON_TOUCH_FLAG_TAP_ENABLED) }
        if s.palmDuckMedia { touchFlags |= UInt8(PHON_TOUCH_FLAG_PALM_DUCK_MEDIA) }

        var ledColors: UInt8 = 0
        if s.ledRedEnabled { ledColors |= UInt8(PHON_LED_COLOR_RED) }
        if s.ledWhiteEnabled { ledColors |= UInt8(PHON_LED_COLOR_WHITE) }

        var imuFlags: UInt8 = 0
        if s.imuWearEnabled { imuFlags |= UInt8(PHON_IMU_FLAG_WEAR_DETECT) }
        if s.imuWearPause { imuFlags |= UInt8(PHON_IMU_FLAG_WEAR_AUTO_PAUSE) }
        if s.imuWearAnc { imuFlags |= UInt8(PHON_IMU_FLAG_WEAR_AUTO_ANC) }
        if s.imuHeadShakeStcGate { imuFlags |= UInt8(PHON_IMU_FLAG_HEAD_SHAKE_SPEAK_GATE) }

        return phon_peripheral_config_t(
            idle_to_standby_sec: UInt16(min(max(s.idleToStandbySec, 5), 3600)),
            layflat_to_deep_sec: UInt16(min(max(s.layflatToDeepSec, 30), 7200)),
            wom_threshold_mg: 30,
            gestures_mask: 0x07,
            touch_flags: touchFlags,
            palm_hold_ms_x10: UInt8(min(max(s.palmHoldMs / 10, 10), 200)),
            palm_duck_pct: UInt8(min(max(s.palmDuckPct, 0), 100)),
            led_mode: s.ledMode.rawValue,
            led_brightness_pct: UInt8(min(max(s.ledBrightnessPct, 0), 100)),
            led_color_mask: ledColors,
            imu_flags: imuFlags,
            auto_off_minutes: UInt8(min(max(s.autoOffMinutes, 0), 240))
        )
    }

    private static func fromCPeripheralConfig(_ c: phon_peripheral_config_t) -> PeripheralsSettings {
        PeripheralsSettings(
            idleToStandbySec: Int(c.idle_to_standby_sec),
            layflatToDeepSec: Int(c.layflat_to_deep_sec),
            touchEnabled: (c.touch_flags & UInt8(PHON_TOUCH_FLAG_ENABLED)) != 0,
            palmTransparencyEnabled: (c.touch_flags & UInt8(PHON_TOUCH_FLAG_PALM_TRANSPARENCY)) != 0,
            tapEnabled: (c.touch_flags & UInt8(PHON_TOUCH_FLAG_TAP_ENABLED)) != 0,
            palmDuckMedia: (c.touch_flags & UInt8(PHON_TOUCH_FLAG_PALM_DUCK_MEDIA)) != 0,
            palmHoldMs: Int(c.palm_hold_ms_x10) * 10,
            palmDuckPct: Int(c.palm_duck_pct),
            ledMode: LedIndicatorMode(rawValue: c.led_mode) ?? .offSilent,
            ledBrightnessPct: Int(c.led_brightness_pct),
            ledRedEnabled: (c.led_color_mask & UInt8(PHON_LED_COLOR_RED)) != 0,
            ledWhiteEnabled: (c.led_color_mask & UInt8(PHON_LED_COLOR_WHITE)) != 0,
            imuWearEnabled: (c.imu_flags & UInt8(PHON_IMU_FLAG_WEAR_DETECT)) != 0,
            imuWearPause: (c.imu_flags & UInt8(PHON_IMU_FLAG_WEAR_AUTO_PAUSE)) != 0,
            imuWearAnc: (c.imu_flags & UInt8(PHON_IMU_FLAG_WEAR_AUTO_ANC)) != 0,
            imuHeadShakeStcGate: (c.imu_flags & UInt8(PHON_IMU_FLAG_HEAD_SHAKE_SPEAK_GATE)) != 0,
            autoOffMinutes: Int(c.auto_off_minutes)
        )
    }

    public func readCrashDump() async -> CrashDumpSummary? {
        try? await runOnWorker { () -> CrashDumpSummary? in
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return nil
            }
            var dump = phon_crash_dump_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_read_crash_dump(ofClient, &dump, 2000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue), dump.present else {
                return nil
            }
            var outBuf = [CChar](repeating: 0, count: 2048)
            let formattedLen = outBuf.withUnsafeMutableBufferPointer { buf in
                phon_format_crash_report(&dump, false, buf.baseAddress, buf.count)
            }
            let safeLen = min(formattedLen, max(0, outBuf.count - 1))
            let formatted = safeLen > 0
                ? String(
                    decoding: outBuf.prefix(safeLen).prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                    as: UTF8.self
                )
                : ""
            let lastLog = Self.stringFromCTuple(dump.last_log)
            var summary = CrashDumpSummary.from(
                present: true,
                crcValid: dump.crc_valid,
                uptimeMs: dump.uptime_ms,
                activeBankBase: dump.active_bank_base,
                reti: dump.reti,
                rets: dump.rets,
                psr: dump.psr,
                lastLog: lastLog
            )
            if !formatted.isEmpty {
                summary.formattedReport = formatted
            }
            return summary
        }
    }

    public func switchPhonBank(to targetBank: UInt8) async throws {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_switch_bank(ofClient, targetBank, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc)
            }
            var cBuild = phon_build_info_t()
            if phon_gatt_get_build_info(ofClient, &cBuild, 1500, &devStatus) == Int32(PHON_OK.rawValue) {
                let updated = Self.fromCBuildInfo(cBuild)
                self.handleLock.withLock { self.phonBuildInfo = updated }
            }
        }
    }

    public func rebootPhonToMaskromDfu() async throws {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_reboot_maskrom_dfu(ofClient, 3000, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else {
                throw OpenHaylouCoreError(code: rc)
            }
        }
    }

    public func fetchDeviceLogs() async throws -> [DeviceLogEntry] {
        try await runOnWorker {
            let ofClient = try self.requirePhonClientLocked()
            let fetchDate = Date()
            var devStatus: UInt8 = 0
            var entries: [DeviceLogEntry] = []

            // 1. Runtime log ring (0x38)
            var logBuf = [CChar](repeating: 0, count: 65_536)
            var logLen: Int = 0
            let logRc = logBuf.withUnsafeMutableBufferPointer { buf in
                phon_gatt_read_device_logs(ofClient, buf.baseAddress, buf.count, &logLen, 4000, &devStatus)
            }
            var maxRuntimeUptimeMs: UInt32 = 0
            var parsedRuntimeLines: [(uptimeMs: UInt32?, text: String)] = []
            if logRc == Int32(PHON_OK.rawValue) {
                let rawText = logBuf.withUnsafeBufferPointer { buf in
                    let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                    return PiiRedactor.redact(String(decoding: bytes, as: UTF8.self))
                }
                for rawLine in rawText.split(whereSeparator: \.isNewline) {
                    let line = rawLine.trimmingCharacters(in: .whitespaces)
                    guard !line.isEmpty else { continue }
                    let parsedUptime = Self.parseRuntimeLogUptimeMs(line)
                    if let parsedUptime, parsedUptime > maxRuntimeUptimeMs {
                        maxRuntimeUptimeMs = parsedUptime
                    }
                    parsedRuntimeLines.append((parsedUptime, line))
                }
            }

            for (idx, item) in parsedRuntimeLines.enumerated() {
                let ts: Date
                if let u = item.uptimeMs {
                    ts = fetchDate.addingTimeInterval(-Double(maxRuntimeUptimeMs - u) / 1000.0)
                } else {
                    ts = fetchDate.addingTimeInterval(-Double(parsedRuntimeLines.count - idx) * 0.001)
                }
                entries.append(
                    DeviceLogEntry(
                        id: "runtime-\(idx)-\(item.uptimeMs ?? 0)",
                        capturedAt: ts,
                        uptimeMs: item.uptimeMs,
                        category: .runtime,
                        title: Self.runtimeLogHeadline(item.text),
                        detail: item.text,
                        formattedExport: "[Runtime] \(item.text)"
                    )
                )
            }

            // 2. Crash dumps (0x35)
            let maxSlots = 16
            var slots = [phon_crash_slot_t](repeating: phon_crash_slot_t(), count: maxSlots)
            var slotCount: Int = 0
            let crashRc = slots.withUnsafeMutableBufferPointer { buf in
                phon_gatt_read_all_crash_dumps(ofClient, buf.baseAddress, maxSlots, &slotCount, 4000, &devStatus)
            }
            if crashRc == Int32(PHON_OK.rawValue), slotCount > 0 {
                for idx in 0..<min(slotCount, maxSlots) {
                    let s = slots[idx]
                    let reason = Self.stringFromCTuple(s.reason)
                    let logTail = PiiRedactor.redact(Self.stringFromCTuple(s.log_tail))
                    let formatted = PiiRedactor.redact(Self.stringFromCTuple(s.formatted))
                    let title = reason.isEmpty ? "Crash Slot \(s.slot_index)" : "Crash · \(reason)"
                    let detail = formatted.isEmpty ? logTail : formatted
                    let fp = DeviceLogEntry.makeCrashFingerprint(
                        slotIndex: Int(s.slot_index),
                        bank: Int(s.bank),
                        uptimeMs: s.uptime_ms,
                        body: detail
                    )
                    entries.append(
                        DeviceLogEntry(
                            id: "crash-\(s.slot_index)-\(s.bank)-\(s.uptime_ms)-\(s.crc16)",
                            capturedAt: fetchDate,
                            firstSeenAt: fetchDate,
                            uptimeMs: s.uptime_ms,
                            slotIndex: Int(s.slot_index),
                            bank: Int(s.bank),
                            crashFingerprint: fp,
                            category: .crash,
                            title: title,
                            detail: detail,
                            formattedExport: formatted.isEmpty ? "\(title)\n\(detail)" : formatted
                        )
                    )
                }
            }

            if logRc != Int32(PHON_OK.rawValue) && crashRc != Int32(PHON_OK.rawValue) {
                throw OpenHaylouCoreError(code: logRc)
            }
            return entries
        }
    }

    private static func fromCBuildInfo(_ c: phon_build_info_t) -> PhonBuildInfo {
        PhonBuildInfo(
            major: c.major,
            minor: c.minor,
            patch: c.patch,
            isRelease: c.is_release,
            isDirty: c.is_dirty,
            activeBank: Int(c.active_bank),
            bank1Valid: c.bank1_valid,
            bank2Valid: c.bank2_valid,
            bank1Seq: c.bank1_seq,
            bank2Seq: c.bank2_seq,
            versionString: stringFromCTuple(c.version_string),
            modelName: stringFromCTuple(c.model_name)
        )
    }

    private static func parseRuntimeLogUptimeMs(_ line: String) -> UInt32? {
        guard line.hasPrefix("["),
              let closeIdx = line.firstIndex(of: "]") else {
            return nil
        }
        let stamp = line[line.index(after: line.startIndex)..<closeIdx]
        let dotParts = stamp.split(separator: ".", maxSplits: 1)
        let hmsParts = dotParts[0].split(separator: ":")
        guard hmsParts.count == 3,
              let h = UInt32(hmsParts[0]),
              let m = UInt32(hmsParts[1]),
              let s = UInt32(hmsParts[2]) else {
            return nil
        }
        let ms: UInt32 = dotParts.count == 2 ? (UInt32(dotParts[1]) ?? 0) : 0
        return ((h * 3600) + (m * 60) + s) * 1000 + ms
    }

    private static func runtimeLogHeadline(_ line: String) -> String {
        if let closeIdx = line.firstIndex(of: "]") {
            let after = line[line.index(after: closeIdx)...].trimmingCharacters(in: .whitespaces)
            if let colon = after.firstIndex(of: ":") {
                return String(after[..<colon])
            }
        }
        return "Runtime Log"
    }

    // MARK: - Wave 3 Ecosystem C-API Bridge (0x25 Multipoint, 0x26 Fast/Swift Pair, 0x27 Find-My)

    public func fetchWave3State() async -> (MultipointSettings?, PairingProtoSettings?, FindMySettings?) {
        (try? await runOnWorker { () -> (MultipointSettings?, PairingProtoSettings?, FindMySettings?) in
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return (nil, nil, nil)
            }
            let flags = self.handleLock.withLock { self.phonActiveCaps?.featureFlags ?? 0 }
            var devStatus: UInt8 = 0
            var mpOut: MultipointSettings?
            var ppOut: PairingProtoSettings?
            var fmOut: FindMySettings?

            if (flags & (UInt64(1) << 31)) != 0 {
                var c = phon_multipoint_state_t()
                if phon_gatt_get_multipoint_state(ofClient, &c, 2500, &devStatus) == Int32(PHON_OK.rawValue) {
                    mpOut = Self.fromCMultipointState(c)
                }
            }
            if (flags & (UInt64(1) << 32)) != 0 {
                var c = phon_pairing_proto_config_t()
                if phon_gatt_get_pairing_proto_config(ofClient, &c, 2500, &devStatus) == Int32(PHON_OK.rawValue) {
                    ppOut = Self.fromCPairingProto(c)
                }
            }
            if (flags & (UInt64(1) << 33)) != 0 {
                var c = phon_find_my_state_t()
                if phon_gatt_get_find_my_state(ofClient, &c, 2500, &devStatus) == Int32(PHON_OK.rawValue) {
                    fmOut = Self.fromCFindMyState(c)
                }
            }
            return (mpOut, ppOut, fmOut)
        }) ?? (nil, nil, nil)
    }

    public func setMultipointConfig(enabled: Bool, policy: MultipointPolicy) async throws -> MultipointSettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return MultipointSettings(enabled: enabled, policy: policy)
            }
            var rsp = phon_multipoint_state_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_set_multipoint_config(ofClient, enabled, policy.rawValue, &rsp, 2500, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCMultipointState(rsp)
        }
    }

    public func switchMultipointActive(slot: Int) async throws -> MultipointSettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return MultipointSettings(activeSlot: slot)
            }
            var rsp = phon_multipoint_state_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_switch_multipoint_active(ofClient, UInt8(min(max(slot, 0), 1)), &rsp, 2500, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCMultipointState(rsp)
        }
    }

    public func disconnectMultipointHost(slot: Int) async throws -> MultipointSettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return MultipointSettings()
            }
            var rsp = phon_multipoint_state_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_disconnect_multipoint_host(ofClient, UInt8(min(max(slot, 0), 1)), &rsp, 2500, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCMultipointState(rsp)
        }
    }

    public func setPairingProtoConfig(_ config: PairingProtoSettings) async throws -> PairingProtoSettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return config
            }
            var req = Self.toCPairingProto(config)
            var rsp = phon_pairing_proto_config_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_set_pairing_proto_config(ofClient, &req, &rsp, 2500, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCPairingProto(rsp)
        }
    }

    public func setFastPairKey(_ key: Data?) async throws -> PairingProtoSettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return PairingProtoSettings(fastPairKeyLoaded: (key?.count ?? 0) == 32)
            }
            var rsp = phon_pairing_proto_config_t()
            var devStatus: UInt8 = 0
            let rc: Int32
            if let key, !key.isEmpty {
                rc = key.withUnsafeBytes { raw in
                    phon_gatt_set_fast_pair_key(
                        ofClient,
                        raw.bindMemory(to: UInt8.self).baseAddress,
                        key.count,
                        &rsp,
                        2500,
                        &devStatus
                    )
                }
            } else {
                rc = phon_gatt_set_fast_pair_key(ofClient, nil, 0, &rsp, 2500, &devStatus)
            }
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCPairingProto(rsp)
        }
    }

    public func setFindMySiren(active: Bool, volumePct: Int, timeoutSec: Int) async throws -> FindMySettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return FindMySettings(sirenActive: active, sirenVolumePct: volumePct, sirenRemainingSec: active ? timeoutSec : 0)
            }
            var rsp = phon_find_my_state_t()
            var devStatus: UInt8 = 0
            let vol = UInt8(min(max(volumePct, 10), 100))
            let timeout = UInt8(min(max(timeoutSec, 0), 255))
            let rc = phon_gatt_set_find_my_siren(ofClient, active, vol, timeout, &rsp, 2500, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCFindMyState(rsp)
        }
    }

    public func setFindMyBeaconConfig(_ config: FindMySettings) async throws -> FindMySettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return config
            }
            var req = phon_find_my_beacon_config_t()
            phon_find_my_beacon_defaults(&req)
            req.apple_haystack_enabled = config.appleHaystackEnabled
            req.google_fmdn_enabled = config.googleFmdnEnabled
            req.periodic_wake_enabled = config.periodicWakeEnabled
            req.wake_interval_s = UInt16(min(max(config.wakeIntervalSec, 30), 3600))
            req.burst_duration_s = UInt8(min(max(config.burstDurationSec, 1), 15))
            req.beacon_tx_power_dbm = Int8(min(max(config.beaconTxPowerDbm, -40), 8))
            req.key_rotation_min = UInt8(config.keyRotationMin == 0 ? 0 : min(max(config.keyRotationMin, 15), 240))
            var rsp = phon_find_my_state_t()
            var devStatus: UInt8 = 0
            let rc = phon_gatt_set_find_my_beacon_config(ofClient, &req, &rsp, 2500, &devStatus)
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCFindMyState(rsp)
        }
    }

    public func setFindMyBeaconKey(network: FindMyNetwork, key: Data?) async throws -> FindMySettings {
        try await runOnWorker {
            guard let ofClient = self.handleLock.withLock({ self.phonClientPtr }) else {
                return FindMySettings(
                    appleKeyLoaded: network == .appleHaystack && (key?.count ?? 0) == 28,
                    googleKeyLoaded: network == .googleFmdn && (key?.count ?? 0) == 32
                )
            }
            var rsp = phon_find_my_state_t()
            var devStatus: UInt8 = 0
            let rc: Int32
            if let key, !key.isEmpty {
                rc = key.withUnsafeBytes { raw in
                    phon_gatt_set_find_my_beacon_key(
                        ofClient,
                        network.rawValue,
                        raw.bindMemory(to: UInt8.self).baseAddress,
                        key.count,
                        &rsp,
                        2500,
                        &devStatus
                    )
                }
            } else {
                rc = phon_gatt_set_find_my_beacon_key(ofClient, network.rawValue, nil, 0, &rsp, 2500, &devStatus)
            }
            guard rc == Int32(PHON_OK.rawValue) else { throw OpenHaylouCoreError(code: rc) }
            return Self.fromCFindMyState(rsp)
        }
    }

    private static func fromCMultipointState(_ c: phon_multipoint_state_t) -> MultipointSettings {
        let rawHosts = [c.hosts.0, c.hosts.1]
        let count = min(Int(c.host_count), 2)
        var hosts: [MultipointHostSlot] = []
        hosts.reserveCapacity(count)
        for i in 0..<count {
            let h = rawHosts[i]
            let name = Self.stringFromCTuple(h.name)
            hosts.append(
                MultipointHostSlot(
                    id: i,
                    name: name.isEmpty ? "Device \(i + 1)" : name,
                    connected: (h.flags & UInt8(PHON_MP_HOST_FLAG_CONNECTED)) != 0,
                    a2dpStreaming: (h.flags & UInt8(PHON_MP_HOST_FLAG_A2DP_STREAMING)) != 0,
                    hfpCallActive: (h.flags & UInt8(PHON_MP_HOST_FLAG_HFP_CALL_ACTIVE)) != 0,
                    activeAudioSource: (h.flags & UInt8(PHON_MP_HOST_FLAG_ACTIVE_AUDIO)) != 0,
                    rssiDbm: Int(h.rssi_dbm)
                )
            )
        }
        return MultipointSettings(
            enabled: c.enabled,
            policy: MultipointPolicy(rawValue: c.policy) ?? .callPriority,
            activeSlot: c.active_slot == 0xFF ? nil : Int(c.active_slot),
            hosts: hosts
        )
    }

    private static func toCPairingProto(_ s: PairingProtoSettings) -> phon_pairing_proto_config_t {
        var cfg = phon_pairing_proto_config_t()
        phon_pairing_proto_defaults(&cfg)
        cfg.fast_pair_enabled = s.fastPairEnabled
        cfg.swift_pair_enabled = s.swiftPairEnabled
        cfg.fast_pair_discoverable_only = s.fastPairDiscoverableOnly
        if let mid = EcosystemKeyCodec.parseHex(s.fastPairModelIdHex, expectedBytes: 3), mid.count == 3 {
            cfg.fast_pair_model_id = (mid[0], mid[1], mid[2])
        }
        cfg.fast_pair_tx_power_dbm = Int8(min(max(s.fastPairTxPowerDbm, -100), 20))
        cfg.swift_pair_interval_ms = UInt16(min(max(s.swiftPairIntervalMs, 100), 2000))
        cfg.swift_pair_icon = UInt8(PHON_SWIFT_PAIR_ICON_HEADPHONES.rawValue)
        let utf8 = Array(s.swiftPairName.utf8.prefix(32))
        withUnsafeMutableBytes(of: &cfg.swift_pair_name) { dst in
            dst.initializeMemory(as: UInt8.self, repeating: 0)
            for (i, b) in utf8.enumerated() {
                dst[i] = b
            }
        }
        return cfg
    }

    private static func fromCPairingProto(_ c: phon_pairing_proto_config_t) -> PairingProtoSettings {
        let midHex = String(format: "%02X%02X%02X", c.fast_pair_model_id.0, c.fast_pair_model_id.1, c.fast_pair_model_id.2)
        let name = Self.stringFromCTuple(c.swift_pair_name)
        return PairingProtoSettings(
            fastPairEnabled: c.fast_pair_enabled,
            swiftPairEnabled: c.swift_pair_enabled,
            fastPairKeyLoaded: c.fast_pair_key_loaded,
            fastPairDiscoverableOnly: c.fast_pair_discoverable_only,
            fastPairModelIdHex: midHex,
            fastPairTxPowerDbm: Int(c.fast_pair_tx_power_dbm),
            swiftPairIntervalMs: Int(c.swift_pair_interval_ms),
            swiftPairName: name.isEmpty ? "Haylou S40" : name
        )
    }

    private static func fromCFindMyState(_ c: phon_find_my_state_t) -> FindMySettings {
        FindMySettings(
            sirenActive: c.siren_active,
            sirenVolumePct: Int(c.siren_volume_pct),
            sirenRemainingSec: Int(c.siren_remaining_s),
            appleHaystackEnabled: c.apple_haystack_enabled,
            googleFmdnEnabled: c.google_fmdn_enabled,
            periodicWakeEnabled: c.periodic_wake_enabled,
            appleKeyLoaded: c.apple_key_loaded,
            googleKeyLoaded: c.google_key_loaded,
            wakeIntervalSec: Int(c.wake_interval_s),
            burstDurationSec: Int(c.burst_duration_s),
            beaconTxPowerDbm: Int(c.beacon_tx_power_dbm),
            keyRotationMin: Int(c.key_rotation_min)
        )
    }

    fileprivate static func stringFromCTuple<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            let slice = bytes.prefix { $0 != 0 }
            return String(decoding: slice, as: UTF8.self)
        }
    }
}

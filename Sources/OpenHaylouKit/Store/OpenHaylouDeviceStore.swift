// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import CryptoKit
import Observation

/// Snapshot returned by the C++ `openhaylou` core session (`c_api.h`) after state updates or sync.
public struct CoreSessionSnapshot: Sendable, Equatable {
    public var identity: DeviceIdentity
    public var capabilities: DeviceCapabilities
    public var battery: BatteryTelemetry
    public var listeningMode: ListeningMode
    public var ancLevel: NoiseReductionLevel
    public var windNoiseReduction: Bool
    public var eqSelection: ActiveEqSelection
    public var customBands: [EqualizerBand]
    public var spatialMode: SpatialAudioMode
    public var spatialScene: SpatialAudioScene
    public var gameModeEnabled: Bool
    public var multipointEnabled: Bool
    public var multipointPeers: [MultipointPeer]
    public var ldacEnabled: Bool
    public var wearDetectionEnabled: Bool
    public var autoOffTimer: AutoOffTimerOption
    public var isFindingDevice: Bool
    public var gestures: [GestureBinding]
    public var touchSleepModeEnabled: Bool
    public var firmwareFlavor: FirmwareFlavor
    public var phonCapabilities: PhonCapabilitiesInfo?
    public var phonBuildInfo: PhonBuildInfo?
    public var phonAudioMode: PhonAudioMode
    public var phonCodec: PhonCodec
    public var phonSampleRateHz: Int
    public var phonChargingFlags: UInt8
    public var phonCueSettings: PhonCueSettings
    public var phonActiveBank: Int
    public var phonBatteryMv: Int
    public var phonAuracastState: Int
    public var phonBroadcastId: UInt32

    public var vbusPresent: Bool {
        (phonChargingFlags & 0x02) != 0
    }

    public var phonAuracastStatus: PhonAuracastState {
        PhonAuracastState(rawValue: phonAuracastState) ?? .idle
    }
    public var phonSmartAncConfig: PhonSmartAncConfig
    public var phonSmartAncTelemetry: PhonSmartAncTelemetry
    public var phonFitCalibResult: PhonFitCalibResult
    public var phonFitCompEnabled: Bool
    public var phonFitMaxBoostDbX10: Int

    public init(
        identity: DeviceIdentity = DeviceIdentity(),
        capabilities: DeviceCapabilities = .s40Default,
        battery: BatteryTelemetry = BatteryTelemetry(headsetPercent: 85),
        listeningMode: ListeningMode = .noiseCancellation,
        ancLevel: NoiseReductionLevel = .deep,
        windNoiseReduction: Bool = true,
        eqSelection: ActiveEqSelection = .builtIn(.balancedDefault),
        customBands: [EqualizerBand] = EqualizerBand.flat10Band,
        spatialMode: SpatialAudioMode = .off,
        spatialScene: SpatialAudioScene = .music,
        gameModeEnabled: Bool = false,
        multipointEnabled: Bool = false,
        multipointPeers: [MultipointPeer] = [
            MultipointPeer(slotIndex: 0, displayName: "This iPhone", isCurrentHost: true)
        ],
        ldacEnabled: Bool = false,
        wearDetectionEnabled: Bool = false,
        autoOffTimer: AutoOffTimerOption = .minutes30,
        isFindingDevice: Bool = false,
        gestures: [GestureBinding] = [],
        touchSleepModeEnabled: Bool = false,
        firmwareFlavor: FirmwareFlavor = .stockHaylou,
        phonCapabilities: PhonCapabilitiesInfo? = nil,
        phonBuildInfo: PhonBuildInfo? = nil,
        phonAudioMode: PhonAudioMode = .classicLdac,
        phonCodec: PhonCodec = .idle,
        phonSampleRateHz: Int = 0,
        phonChargingFlags: UInt8 = 0,
        phonCueSettings: PhonCueSettings = PhonCueSettings(),
        phonActiveBank: Int = 1,
        phonBatteryMv: Int = 0,
        phonAuracastState: Int = 0,
        phonBroadcastId: UInt32 = 0,
        phonSmartAncConfig: PhonSmartAncConfig = PhonSmartAncConfig(),
        phonSmartAncTelemetry: PhonSmartAncTelemetry = PhonSmartAncTelemetry(),
        phonFitCalibResult: PhonFitCalibResult = PhonFitCalibResult(),
        phonFitCompEnabled: Bool = true,
        phonFitMaxBoostDbX10: Int = 40
    ) {
        self.identity = identity
        self.capabilities = capabilities
        self.battery = battery
        self.listeningMode = listeningMode
        self.ancLevel = ancLevel
        self.windNoiseReduction = windNoiseReduction
        self.eqSelection = eqSelection
        self.customBands = customBands
        self.spatialMode = spatialMode
        self.spatialScene = spatialScene
        self.gameModeEnabled = gameModeEnabled
        self.multipointEnabled = multipointEnabled
        self.multipointPeers = multipointPeers
        self.ldacEnabled = ldacEnabled
        self.wearDetectionEnabled = wearDetectionEnabled
        self.autoOffTimer = autoOffTimer
        self.isFindingDevice = isFindingDevice
        self.gestures = gestures
        self.touchSleepModeEnabled = touchSleepModeEnabled
        self.firmwareFlavor = firmwareFlavor
        self.phonCapabilities = phonCapabilities
        self.phonBuildInfo = phonBuildInfo
        self.phonAudioMode = phonAudioMode
        self.phonCodec = phonCodec
        self.phonSampleRateHz = phonSampleRateHz
        self.phonChargingFlags = phonChargingFlags
        self.phonCueSettings = phonCueSettings
        self.phonActiveBank = phonActiveBank
        self.phonBatteryMv = phonBatteryMv
        self.phonAuracastState = phonAuracastState
        self.phonBroadcastId = phonBroadcastId
        self.phonSmartAncConfig = phonSmartAncConfig
        self.phonSmartAncTelemetry = phonSmartAncTelemetry
        self.phonFitCalibResult = phonFitCalibResult
        self.phonFitCompEnabled = phonFitCompEnabled
        self.phonFitMaxBoostDbX10 = phonFitMaxBoostDbX10
    }
}

/// Narrow interface to the C99 `CPhon` (`cphon/c_api.h`) session, model registry, `.ufw` verifier, and OTA engine.
public protocol OpenHaylouCoreClient: AnyObject, Sendable {
    func catalogModels() -> [HaylouCatalogModel]
    func resolveModel(pid: UInt16) -> (name: String, formFactor: DeviceFormFactor, capabilities: DeviceCapabilities)
    func setStateObserver(_ observer: (@Sendable (CoreSessionSnapshot) -> Void)?)

    #if DEBUG
    func connectSimulatedS40() async throws -> CoreSessionSnapshot
    func connectSimulatedModel(modelId: UInt16) async throws -> CoreSessionSnapshot
    func connectSimulatedPhon() async throws -> CoreSessionSnapshot
    #endif
    func attachPlatformTransport(_ transport: OpenHaylouPlatformTransport, pid: UInt16, deviceName: String) async throws -> CoreSessionSnapshot
    func attachPhonTransport(_ transport: OpenHaylouPlatformTransport, modelId: UInt16, deviceName: String) async throws -> CoreSessionSnapshot
    func disconnect() async
    func refreshAllState() async throws -> CoreSessionSnapshot

    func setListeningMode(_ mode: ListeningMode) async throws -> CoreSessionSnapshot
    func setAncLevel(_ level: NoiseReductionLevel) async throws -> CoreSessionSnapshot
    func setWindNoiseReduction(_ enabled: Bool) async throws -> CoreSessionSnapshot

    func setBuiltInEqPreset(_ preset: BuiltInEqPreset) async throws -> CoreSessionSnapshot
    func setSoundMarketPreset(_ preset: SoundMarketPreset) async throws -> CoreSessionSnapshot
    func setCustomEqualizerGains(_ gainsDb: [Int8]) async throws -> CoreSessionSnapshot
    func setPhonAudioMode(_ mode: PhonAudioMode) async throws -> CoreSessionSnapshot
    func setPhonCueConfig(_ config: PhonCueSettings) async throws -> CoreSessionSnapshot
    func setPhonFactoryCompensation(_ enabled: Bool) async throws -> CoreSessionSnapshot
    func setPhonSmartAncConfig(_ config: PhonSmartAncConfig) async throws -> CoreSessionSnapshot
    func refreshPhonSmartAncTelemetry() async throws -> CoreSessionSnapshot
    func runPhonFitCalibration(
        action: PhonFitCalibAction,
        compEnabled: Bool,
        maxBoostDbX10: Int
    ) async throws -> CoreSessionSnapshot
    func scanAuracastSources() async throws -> [PhonAuracastSourceItem]
    func joinAuracast(broadcastId: UInt32, broadcastCode: Data?) async throws -> CoreSessionSnapshot
    func stopAuracast() async throws -> CoreSessionSnapshot

    func setSpatialAudioMode(_ mode: SpatialAudioMode) async throws -> CoreSessionSnapshot
    func setSpatialAudioScene(_ scene: SpatialAudioScene) async throws -> CoreSessionSnapshot
    func setGameMode(_ enabled: Bool) async throws -> CoreSessionSnapshot
    func setMultipoint(_ enabled: Bool) async throws -> CoreSessionSnapshot
    func setLdac(_ enabled: Bool) async throws -> CoreSessionSnapshot

    func setGesture(side: EarSide, trigger: GestureTrigger, action: GestureAction) async throws -> CoreSessionSnapshot
    func setTouchSleepMode(_ enabled: Bool) async throws -> CoreSessionSnapshot
    func setBluetoothName(_ name: String) async throws -> CoreSessionSnapshot
    func setFindDeviceRinging(_ ringing: Bool) async throws -> CoreSessionSnapshot
    func setWearDetection(_ enabled: Bool) async throws -> CoreSessionSnapshot
    func setAutoOffTimer(_ option: AutoOffTimerOption) async throws -> CoreSessionSnapshot
    func factoryReset() async throws -> CoreSessionSnapshot

    func verifyUfwData(_ data: Data, fileName: String) throws -> UfwVerificationReport
    func verifyPhonOtaData(_ data: Data, fileName: String) throws -> UfwVerificationReport
    func runOtaUpdate(
        ufwData: Data,
        onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void
    ) async throws -> CoreSessionSnapshot
    func runPhonOtaUpdate(
        phonotaData: Data,
        onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void
    ) async throws -> CoreSessionSnapshot
    func cancelOtaHandshake()
    func setAdapterAvailable(_ available: Bool)
    func notifyTransportDisconnected()
    func setPhonMultipointObserver(_ observer: (@Sendable (MultipointSettings) -> Void)?)
    func setPhonExtendedObserver(_ observer: (@Sendable (CPhonCoreClient.PhonExtendedSyncUpdate) -> Void)?)
    func applyProPeqStudio(bands: [ProPeqBand], preampDb: Double, persistFlash: Bool) async throws
    func applyProPeqDelta(
        bands: [ProPeqBand],
        preampDb: Double,
        globalBypass: Bool,
        autoPreamp: Bool,
        soloActive: Bool,
        soloSlot: UInt8,
        persistFlash: Bool
    ) async throws
    func revertProPeqStudio() async throws
    func setPsychoacoustics(_ config: PsychoacousticsSettings) async throws
    func setConvolverParams(enabled: Bool, wetPct: Int, gainDbX10: Int) async throws
    func uploadConvolverWav(_ data: Data) async throws -> ConvolverSettings
    func loadConvolverBuiltinPreset(presetId: UInt8) async throws -> ConvolverSettings
    func clearConvolverIr() async throws
    func setPeripherals(_ config: PeripheralsSettings) async throws
    func fetchPeqStudioHeader() async -> (flags: UInt8, activeBands: Int, preampDb: Double)?
    func fetchPeqStudioBands() async -> [ProPeqBand]?
    func fetchWave2State() async -> (PsychoacousticsSettings?, ConvolverSettings?, PeripheralsSettings?)
    func readCrashDump() async -> CrashDumpSummary?
    func switchPhonBank(to targetBank: UInt8) async throws
    func rebootPhonToMaskromDfu() async throws
    func fetchDeviceLogs() async throws -> [DeviceLogEntry]
    func fetchWave3State() async -> (MultipointSettings?, PairingProtoSettings?, FindMySettings?)
    func setMultipointConfig(enabled: Bool, policy: MultipointPolicy) async throws -> MultipointSettings
    func switchMultipointActive(slot: Int) async throws -> MultipointSettings
    func disconnectMultipointHost(slot: Int) async throws -> MultipointSettings
    func setPairingProtoConfig(_ config: PairingProtoSettings) async throws -> PairingProtoSettings
    func setFastPairKey(_ key: Data?) async throws -> PairingProtoSettings
    func setFindMySiren(active: Bool, volumePct: Int, timeoutSec: Int) async throws -> FindMySettings
    func setFindMyBeaconConfig(_ config: FindMySettings) async throws -> FindMySettings
    func setFindMyBeaconKey(network: FindMyNetwork, key: Data?) async throws -> FindMySettings
}

public extension OpenHaylouCoreClient {
    #if DEBUG
    func connectSimulatedPhon() async throws -> CoreSessionSnapshot {
        try await connectSimulatedS40()
    }
    #endif
    func setTouchSleepMode(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func attachPhonTransport(_ transport: OpenHaylouPlatformTransport, modelId: UInt16, deviceName: String) async throws -> CoreSessionSnapshot {
        try await attachPlatformTransport(transport, pid: 0x22, deviceName: deviceName)
    }
    func setPhonAudioMode(_ mode: PhonAudioMode) async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func setPhonCueConfig(_ config: PhonCueSettings) async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func setPhonFactoryCompensation(_ enabled: Bool) async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func setPhonSmartAncConfig(_ config: PhonSmartAncConfig) async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func refreshPhonSmartAncTelemetry() async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func runPhonFitCalibration(
        action: PhonFitCalibAction,
        compEnabled: Bool,
        maxBoostDbX10: Int
    ) async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func scanAuracastSources() async throws -> [PhonAuracastSourceItem] { [] }
    func joinAuracast(broadcastId: UInt32, broadcastCode: Data?) async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func stopAuracast() async throws -> CoreSessionSnapshot {
        try await refreshAllState()
    }
    func verifyPhonOtaData(_ data: Data, fileName: String) throws -> UfwVerificationReport {
        try verifyUfwData(data, fileName: fileName)
    }
    func runPhonOtaUpdate(
        phonotaData: Data,
        onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void
    ) async throws -> CoreSessionSnapshot {
        try await runOtaUpdate(ufwData: phonotaData, onProgress: onProgress)
    }
    func cancelOtaHandshake() {}
    func setAdapterAvailable(_ available: Bool) {}
    func notifyTransportDisconnected() {}
    func setPhonMultipointObserver(_ observer: (@Sendable (MultipointSettings) -> Void)?) {}
    func setPhonExtendedObserver(_ observer: (@Sendable (CPhonCoreClient.PhonExtendedSyncUpdate) -> Void)?) {}
    func applyProPeqStudio(bands: [ProPeqBand], preampDb: Double, persistFlash: Bool) async throws {}
    func applyProPeqDelta(
        bands: [ProPeqBand],
        preampDb: Double,
        globalBypass: Bool,
        autoPreamp: Bool,
        soloActive: Bool,
        soloSlot: UInt8,
        persistFlash: Bool
    ) async throws {
        try await applyProPeqStudio(bands: bands, preampDb: preampDb, persistFlash: persistFlash)
    }
    func revertProPeqStudio() async throws {}
    func setPsychoacoustics(_ config: PsychoacousticsSettings) async throws {}
    func setConvolverParams(enabled: Bool, wetPct: Int, gainDbX10: Int) async throws {}
    func uploadConvolverWav(_ data: Data) async throws -> ConvolverSettings {
        ConvolverSettings(enabled: true, loadedTaps: 128)
    }
    func loadConvolverBuiltinPreset(presetId: UInt8) async throws -> ConvolverSettings {
        let preset = ConvolverBuiltinPreset(rawValue: presetId)
        return ConvolverSettings(
            enabled: true,
            wetPct: 100,
            gainDbX10: 0,
            channels: 2,
            loadedTaps: preset?.taps ?? 256,
            maxTaps: 1024,
            sampleRateHz: 48_000,
            loadedIrName: preset?.title
        )
    }
    func clearConvolverIr() async throws {}
    func setPeripherals(_ config: PeripheralsSettings) async throws {}
    func fetchPeqStudioHeader() async -> (flags: UInt8, activeBands: Int, preampDb: Double)? { nil }
    func fetchPeqStudioBands() async -> [ProPeqBand]? { nil }
    func fetchWave2State() async -> (PsychoacousticsSettings?, ConvolverSettings?, PeripheralsSettings?) {
        (nil, nil, nil)
    }
    func readCrashDump() async -> CrashDumpSummary? { nil }
    func switchPhonBank(to targetBank: UInt8) async throws {}
    func rebootPhonToMaskromDfu() async throws {}
    func fetchDeviceLogs() async throws -> [DeviceLogEntry] { [] }
    func fetchWave3State() async -> (MultipointSettings?, PairingProtoSettings?, FindMySettings?) {
        (nil, nil, nil)
    }
    func setMultipointConfig(enabled: Bool, policy: MultipointPolicy) async throws -> MultipointSettings {
        MultipointSettings(enabled: enabled, policy: policy)
    }
    func switchMultipointActive(slot: Int) async throws -> MultipointSettings {
        MultipointSettings(activeSlot: slot)
    }
    func disconnectMultipointHost(slot: Int) async throws -> MultipointSettings {
        MultipointSettings()
    }
    func setPairingProtoConfig(_ config: PairingProtoSettings) async throws -> PairingProtoSettings { config }
    func setFastPairKey(_ key: Data?) async throws -> PairingProtoSettings {
        PairingProtoSettings(fastPairKeyLoaded: (key?.count ?? 0) == 32)
    }
    func setFindMySiren(active: Bool, volumePct: Int, timeoutSec: Int) async throws -> FindMySettings {
        FindMySettings(sirenActive: active, sirenVolumePct: volumePct, sirenRemainingSec: active ? timeoutSec : 0)
    }
    func setFindMyBeaconConfig(_ config: FindMySettings) async throws -> FindMySettings { config }
    func setFindMyBeaconKey(network: FindMyNetwork, key: Data?) async throws -> FindMySettings {
        FindMySettings(
            appleKeyLoaded: network == .appleHaystack && (key?.count ?? 0) == 28,
            googleKeyLoaded: network == .googleFmdn && (key?.count ?? 0) == 32
        )
    }
}

/// Primary `@MainActor @Observable` application view model for iOS and iPadOS.
@MainActor
@Observable
public final class OpenHaylouDeviceStore {
    // MARK: - Connection, Catalog & Discovery State
    public private(set) var connectionState: ConnectionState = .disconnected
    #if DEBUG
    public private(set) var activeTransportKind: ConnectionTransportKind = .simulatedS40
    public private(set) var activeDemoModelId: UInt16 = 18
    #else
    public private(set) var activeTransportKind: ConnectionTransportKind = .coreBluetooth
    #endif
    public private(set) var activeDevice: DiscoveredHaylouDevice?
    public private(set) var catalogModels: [HaylouCatalogModel] = []
    public private(set) var discoveredBleDevices: [DiscoveredHaylouDevice] = []
    public private(set) var connectedAccessories: [DiscoveredHaylouDevice] = []
    public var lastBannerMessage: String?

    // MARK: - Synchronized Hardware State (from `core`)
    public private(set) var identity: DeviceIdentity = DeviceIdentity()
    public private(set) var capabilities: DeviceCapabilities = .s40Default
    public private(set) var battery: BatteryTelemetry = BatteryTelemetry(headsetPercent: 85)
    public private(set) var listeningMode: ListeningMode = .noiseCancellation
    public private(set) var ancLevel: NoiseReductionLevel = .deep
    public private(set) var windNoiseReduction: Bool = true

    public private(set) var eqSelection: ActiveEqSelection = .builtIn(.balancedDefault)
    public private(set) var customBands: [EqualizerBand] = EqualizerBand.flat10Band
    public private(set) var savedCustomProfiles: [CustomEqualizerProfile] = []

    public private(set) var spatialMode: SpatialAudioMode = .off
    public private(set) var spatialScene: SpatialAudioScene = .music
    public private(set) var gameModeEnabled: Bool = false
    public private(set) var multipointEnabled: Bool = false
    public private(set) var multipointPeers: [MultipointPeer] = []
    public private(set) var ldacEnabled: Bool = false

    public private(set) var wearDetectionEnabled: Bool = false
    public private(set) var autoOffTimer: AutoOffTimerOption = .minutes30
    public private(set) var isFindingDevice: Bool = false
    public private(set) var gestures: [GestureBinding] = []
    public private(set) var touchSleepModeEnabled: Bool = false

    // MARK: - Phon State
    public private(set) var firmwareFlavor: FirmwareFlavor = .stockHaylou
    public private(set) var phonCapabilities: PhonCapabilitiesInfo?
    public private(set) var phonBuildInfo: PhonBuildInfo?
    public private(set) var phonAudioMode: PhonAudioMode = .classicLdac
    public private(set) var phonCodec: PhonCodec = .idle
    public private(set) var phonSampleRateHz: Int = 0
    public private(set) var phonChargingFlags: UInt8 = 0
    public private(set) var phonCueSettings: PhonCueSettings = PhonCueSettings()
    public private(set) var phonActiveBank: Int = 1
    public private(set) var phonBatteryMv: Int = 0
    public private(set) var phonAuracastState: Int = 0
    public private(set) var phonBroadcastId: UInt32 = 0

    public var vbusPresent: Bool {
        (phonChargingFlags & 0x02) != 0
    }

    public var phonAuracastStatus: PhonAuracastState {
        PhonAuracastState(rawValue: phonAuracastState) ?? .idle
    }
    public private(set) var auracastSources: [PhonAuracastSourceItem] = []
    public private(set) var isScanningAuracast: Bool = false
    public private(set) var phonFactoryCompEnabled: Bool = true
    public private(set) var phonSmartAncConfig: PhonSmartAncConfig = PhonSmartAncConfig()
    public private(set) var phonSmartAncTelemetry: PhonSmartAncTelemetry = PhonSmartAncTelemetry()
    public private(set) var phonFitCalibResult: PhonFitCalibResult = PhonFitCalibResult()
    public private(set) var phonFitCompEnabled: Bool = true
    public private(set) var phonFitMaxBoostDbX10: Int = 40

    // MARK: - 64-Band Pro PEQ Studio (B4), Psychoacoustics (C1-C3), Convolver (C4), Peripherals (0x20) & Crash Dump (F3)
    public private(set) var peqStudio: PeqStudioState = PeqStudioState.makeDefault()
    public private(set) var psychoacoustics: PsychoacousticsSettings = PsychoacousticsSettings()
    public private(set) var convolver: ConvolverSettings = ConvolverSettings()
    public private(set) var peripherals: PeripheralsSettings = PeripheralsSettings()
    public private(set) var multipointSettings: MultipointSettings = MultipointSettings()
    public private(set) var pairingProtoSettings: PairingProtoSettings = PairingProtoSettings()
    public private(set) var findMySettings: FindMySettings = FindMySettings()
    public private(set) var crashDump: CrashDumpSummary = CrashDumpSummary()
    public private(set) var deviceLogs: [DeviceLogEntry] = []
    public private(set) var isSyncingStudio: Bool = false
    public private(set) var proPeqTxCount: Int = 0

    private struct PendingProPeqRequest {
        var bands: [ProPeqBand]
        var preampDb: Double
        var globalBypass: Bool
        var autoPreamp: Bool
        var soloActive: Bool
        var soloSlot: UInt8
        var persistFlash: Bool
    }
    private var pendingProPeqRequest: PendingProPeqRequest?
    private var pendingProPeqRevert = false
    private var proPeqConflationTask: Task<Void, Never>?
    private var pendingPsychoRequest: PsychoacousticsSettings?
    private var psychoConflationTask: Task<Void, Never>?
    private var pendingConvolverRequest: (enabled: Bool, wetPct: Int, gainDbX10: Int)?
    private var convolverConflationTask: Task<Void, Never>?
    private var peripheralsConflationTask: Task<Void, Never>?
    private var pendingPeripherals: PeripheralsSettings?
    private var audioModeEditGen: UInt64 = 0
    private var audioModeConflationTask: Task<Void, Never>?
    private var pendingAudioMode: PhonAudioMode?
    private var autoSaveProPeqTask: Task<Void, Never>?
    private var perDeviceStudioCache: [String: PeqStudioState] = [:]

    private struct PersistedPeqStudioSnapshot: Codable {
        var bands: [ProPeqBand]
        var enabledLayers: [PeqLayerKind]
        var activeEditLayer: PeqLayerKind
        var autoPreampEnabled: Bool
        var manualPreampDb: Double
        var activeAutoEqName: String?
        var activeEmulationName: String?
    }

    public var syncStatus: ConnectionSyncStatus {
        if isSyncingStudio { return .syncing }
        switch connectionState {
        case .disconnected, .failed: return .disconnected
        case .scanning, .connecting: return .connecting
        case .reconnecting: return .reconnecting
        case .connected:
            #if DEBUG
            return activeTransportKind == .simulatedS40 ? .demo : .connected
            #else
            return .connected
            #endif
        }
    }

    public static let dismissedCrashFingerprintKey = "openhaylou.dismissedCrashFingerprint"
    public static let crashFirstSeenTimestampsKey = "openhaylou.deviceLogs.crashFirstSeenAt"
    public static let lastDeviceRecordKey = "openhaylou.lastDeviceRecord"
    public static let autoReconnectLastDeviceKey = "openhaylou.autoReconnectLastDevice"
    private static let maxPersistedCrashTimestamps = 64

    public private(set) var lastDeviceRecord: LastDeviceRecord?
    public var autoReconnectLastDevice: Bool {
        didSet {
            appDefaults.set(autoReconnectLastDevice, forKey: Self.autoReconnectLastDeviceKey)
            if !autoReconnectLastDevice {
                cancelBleAutoReconnect()
                if connectionState == .reconnecting {
                    connectionState = .disconnected
                }
            } else if !userExplicitDisconnect, isAdapterAvailable {
                Task { [weak self] in
                    await self?.attemptAutoReconnectIfEligible()
                }
            }
        }
    }
    public private(set) var isAdapterAvailable: Bool = true

    public var isAwaitingBleAutoReconnect: Bool {
        let isSim: Bool
        #if DEBUG
        isSim = activeTransportKind == .simulatedS40
        #else
        isSim = false
        #endif
        return autoReconnectLastDevice
            && !userExplicitDisconnect
            && isAdapterAvailable
            && !otaPhase.isRunning
            && (connectionState != .connected || isSim)
            && lastDeviceRecord?.transportKind == .coreBluetooth
    }

    private var userExplicitDisconnect: Bool = false
    private var autoConnectingDeviceId: String?

    // MARK: - Firmware & Update State
    public private(set) var loadedUfwData: Data?
    public private(set) var ufwReport: UfwVerificationReport?
    public private(set) var otaPhase: OtaCoordinatorPhase = .idle
    public private(set) var availableUpdates: AvailableUpdatesSummary?
    public private(set) var isCheckingUpdates: Bool = false
    public private(set) var isDownloadingFirmwareUpdate: Bool = false
    public var isUpdateBannerDismissed: Bool = false
    public var updateCheckInterval: UpdateCheckInterval {
        get { releaseUpdater.checkInterval }
        set { releaseUpdater.checkInterval = newValue }
    }

    // MARK: - Tactile Haptic Counter
    public private(set) var hapticTick: Int = 0

    // MARK: - Dependencies
    private let coreClient: OpenHaylouCoreClient
    private let presetStore: CustomPresetStore
    private let proEqDefaults: UserDefaults
    private let appDefaults: UserDefaults
    private let releaseUpdater: GitHubReleaseUpdater
    private let autoSaveDelay: Duration
    private let bleTransport: CoreBluetoothTransport
    private let accessoryTransport: ExternalAccessoryTransport
    private var bleAutoReconnectTask: Task<Void, Never>?
    private var listeningModeEditSeq: UInt64 = 0
    private var pendingListeningMode: ListeningMode?
    private var listeningModeWorkerRunning = false

    public convenience init() {
        self.init(coreClient: CPhonCoreClient(), presetStore: CustomPresetStore())
    }

    public init(
        coreClient: OpenHaylouCoreClient,
        presetStore: CustomPresetStore = CustomPresetStore(),
        proEqDefaults: UserDefaults = UserDefaults(suiteName: "phon_pro_eq_v1") ?? .standard,
        appDefaults: UserDefaults = .standard,
        releaseUpdater: GitHubReleaseUpdater? = nil,
        autoSaveDelay: Duration = .milliseconds(1800)
    ) {
        self.coreClient = coreClient
        self.presetStore = presetStore
        self.proEqDefaults = proEqDefaults
        self.appDefaults = appDefaults
        self.releaseUpdater = releaseUpdater ?? GitHubReleaseUpdater(userDefaults: appDefaults)
        self.autoSaveDelay = autoSaveDelay
        if let rawRecord = appDefaults.data(forKey: Self.lastDeviceRecordKey),
           let decoded = try? JSONDecoder().decode(LastDeviceRecord.self, from: rawRecord) {
            self.lastDeviceRecord = decoded
        } else {
            self.lastDeviceRecord = nil
        }
        self.autoReconnectLastDevice = appDefaults.object(forKey: Self.autoReconnectLastDeviceKey) as? Bool ?? true
        self.catalogModels = coreClient.catalogModels()

        self.bleTransport = CoreBluetoothTransport { pid in
            let info = coreClient.resolveModel(pid: UInt16(pid))
            return (info.name, info.formFactor)
        }
        self.accessoryTransport = ExternalAccessoryTransport { accessoryName in
            if let pid = BleAdvertisementParser.matchKnownAdvertisedName(accessoryName) {
                let info = coreClient.resolveModel(pid: UInt16(pid))
                return (UInt16(pid), info.name, info.formFactor)
            }
            let fallback = coreClient.resolveModel(pid: UInt16(HaylouTransportConstants.s40ProductId))
            return (UInt16(HaylouTransportConstants.s40ProductId), fallback.name, fallback.formFactor)
        }

        setupCallbacks()
        Task { [weak self] in
            guard let self else { return }
            let loaded = await presetStore.loadProfiles()
            if self.savedCustomProfiles.isEmpty {
                self.savedCustomProfiles = loaded
            }
        }
    }

    private func setupCallbacks() {
        coreClient.setStateObserver { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.applySnapshot(snapshot)
            }
        }
        coreClient.setPhonMultipointObserver { [weak self] mp in
            Task { @MainActor [weak self] in
                self?.multipointSettings = mp
            }
        }
        coreClient.setPhonExtendedObserver { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let psy = update.psychoacoustics { self.psychoacoustics = psy }
                if var conv = update.convolver {
                    if conv.loadedTaps > 0, conv.loadedIrName == nil {
                        conv.loadedIrName = self.convolver.loadedIrName
                    }
                    self.convolver = conv
                }
                if let per = update.peripherals {
                    self.peripherals = per
                    if self.firmwareFlavor == .phon {
                        self.wearDetectionEnabled = per.imuWearEnabled
                    }
                }
                if let mp = update.multipoint { self.multipointSettings = mp }
                if let pp = update.pairingProto { self.pairingProtoSettings = pp }
                if let fm = update.findMy { self.findMySettings = fm }
                if let flags = update.peqFlags {
                    let prevAuto = self.peqStudio.autoPreampEnabled
                    let prevBypass = self.peqStudio.globalBypass
                    self.peqStudio.globalBypass = (flags & 0x01) != 0
                    self.peqStudio.autoPreampEnabled = (flags & 0x02) != 0
                    self.peqStudio.ramDirty = (flags & 0x04) != 0
                    if (flags & 0x08) != 0 {
                        self.peqStudio.enabledLayers.insert(.base)
                    } else {
                        self.peqStudio.enabledLayers.remove(.base)
                    }
                    if prevAuto != self.peqStudio.autoPreampEnabled || prevBypass != self.peqStudio.globalBypass {
                        self.peqStudio.recomputePreamp()
                    }
                }
                if update.lastMutationRolledBack, let msg = update.lastErrorMessage {
                    self.lastBannerMessage = PiiRedactor.redact(msg)
                }
            }
        }
        bleTransport.setDiscoveryHandler { [weak self] devices in
            Task { @MainActor [weak self] in
                self?.handleDiscoveredBleDevices(devices)
            }
        }
        bleTransport.setAdapterStateHandler { [weak self] available in
            Task { @MainActor [weak self] in
                await self?.handleBleAdapterStateChange(available: available)
            }
        }
        bleTransport.setStateHandler { [weak self] state, detail in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.activeTransportKind == .coreBluetooth {
                    if !self.isAdapterAvailable && (state == .disconnected || state == .failed) {
                        self.resetHydratedStateToDisconnected()
                        if let detail {
                            self.lastBannerMessage = PiiRedactor.redact(detail)
                        }
                        return
                    }
                    self.connectionState = state
                    if state == .disconnected || state == .failed {
                        self.deviceLogs = []
                        self.coreClient.notifyTransportDisconnected()
                        if self.isAdapterAvailable,
                           self.autoReconnectLastDevice,
                           !self.userExplicitDisconnect,
                           !self.otaPhase.isRunning,
                           let retained = self.activeDevice,
                           retained.transportKind == .coreBluetooth {
                            self.scheduleBleAutoReconnect(for: retained)
                        }
                    }
                    if let detail {
                        self.lastBannerMessage = PiiRedactor.redact(detail)
                    }
                }
            }
        }
        accessoryTransport.setAccessoriesChangedHandler { [weak self] accessories in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.connectedAccessories = accessories
                await self.handleExternalAccessoryConnectUpdate(accessories)
            }
        }
        accessoryTransport.setStateHandler { [weak self] state, detail in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.activeTransportKind == .externalAccessory {
                    self.connectionState = state
                    if state == .disconnected || state == .failed {
                        self.deviceLogs = []
                        self.coreClient.notifyTransportDisconnected()
                    }
                    if let detail {
                        self.lastBannerMessage = PiiRedactor.redact(detail)
                    }
                }
            }
        }
    }

    public func bootstrap(autoConnectSimulated: Bool = true) async {
        catalogModels = coreClient.catalogModels()
        savedCustomProfiles = await presetStore.loadProfiles()
        accessoryTransport.startMonitoring()
        connectedAccessories = accessoryTransport.connectedAccessories()
        await attemptAutoReconnectIfEligible()
        #if DEBUG
        if autoConnectSimulated && connectionState == .disconnected {
            await connectSimulatedS40()
        }
        #endif
        if releaseUpdater.shouldRunAutomaticCheck() {
            Task { [weak self] in
                await self?.checkForUpdates(manual: false)
            }
        }
    }

    // MARK: - Discovery & Universal Connection

    public func refreshDiscovery() {
        catalogModels = coreClient.catalogModels()
        connectedAccessories = accessoryTransport.connectedAccessories()
        if let record = lastDeviceRecord, record.transportKind == .coreBluetooth {
            bleTransport.retrieveKnownAndConnectedPeripherals(
                savedDeviceId: record.stableId,
                savedDisplayName: record.displayName,
                savedFlavor: record.firmwareFlavor
            )
        }
        bleTransport.startScanning()
    }

    public func handleDiscoveredBleDevices(
        _ devices: [DiscoveredHaylouDevice],
        autoConnectIfReady: Bool = true
    ) {
        discoveredBleDevices = devices
        let isSimulatedSession: Bool
        #if DEBUG
        isSimulatedSession = activeTransportKind == .simulatedS40
        #else
        isSimulatedSession = false
        #endif
        let canAutoReplace = isSimulatedSession
            || connectionState == .disconnected
            || connectionState == .failed
            || connectionState == .reconnecting
            || connectionState == .scanning
        guard autoConnectIfReady,
              isAdapterAvailable,
              !userExplicitDisconnect,
              canAutoReplace,
              connectionState != .connecting,
              (connectionState != .connected || isSimulatedSession) else {
            return
        }

        let target: DiscoveredHaylouDevice?
        if let record = lastDeviceRecord, record.transportKind == .coreBluetooth {
            guard autoReconnectLastDevice else { return }
            if let savedMatch = devices.first(where: { dev in
                guard dev.id == record.stableId else { return false }
                if dev.firmwareFlavor == .phon {
                    return dev.phonBeacon?.isConnectableReady ?? true
                }
                return true
            }) {
                target = savedMatch
            } else if record.firmwareFlavor == .phon {
                target = devices.first(where: {
                    $0.firmwareFlavor == .phon && ($0.phonBeacon?.isConnectableReady ?? true)
                })
            } else {
                target = nil
            }
        } else {
            target = devices.first(where: {
                $0.firmwareFlavor == .phon && ($0.phonBeacon?.isConnectableReady ?? true)
            })
        }

        if let target, autoConnectingDeviceId != target.id {
            autoConnectingDeviceId = target.id
            Task { [weak self] in
                guard let self else { return }
                await self.connect(device: target)
                if self.autoConnectingDeviceId == target.id {
                    self.autoConnectingDeviceId = nil
                }
            }
        }
    }

    #if DEBUG
    public func connectSimulatedPhon() async {
        cancelBleAutoReconnect()
        autoConnectingDeviceId = nil
        bleTransport.stopScanning()
        await bleTransport.disconnect()
        await accessoryTransport.disconnect()
        userExplicitDisconnect = false
        activeTransportKind = .simulatedS40
        activeDemoModelId = 18
        connectionState = .connecting
        lastBannerMessage = nil
        deviceLogs = []
        prepareProPeqCache(forDeviceId: "sim-phon-s40")
        do {
            let snapshot = try await coreClient.connectSimulatedPhon()
            activeDevice = DiscoveredHaylouDevice(
                id: "sim-phon-s40",
                name: "Phon-S40",
                pid: 0x0022,
                modelId: 18,
                modelName: "Haylou S40",
                formFactor: .headset,
                transportKind: .simulatedS40,
                firmwareFlavor: .phon,
                phonBeacon: PhonBeaconMetadata(modelId: 18, hasServiceUuid: true, hasManufacturerBeacon: true),
                rssi: -40
            )
            applySnapshot(snapshot)
            await checkSilentCrashDump()
            connectionState = .connected
            hapticTick &+= 1
        } catch {
            connectionState = .failed
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }
    #endif

    public func stopDiscovery() {
        bleTransport.stopScanning()
    }

    #if DEBUG
    public func connectSimulatedS40() async {
        cancelBleAutoReconnect()
        autoConnectingDeviceId = nil
        if let s40 = catalogModels.first(where: { $0.pid == 0x0022 }) {
            await connectDemoModel(s40)
        } else {
            bleTransport.stopScanning()
            await bleTransport.disconnect()
            await accessoryTransport.disconnect()
            activeTransportKind = .simulatedS40
            activeDemoModelId = 18
            connectionState = .connecting
            lastBannerMessage = nil
            deviceLogs = []
            do {
                let snapshot = try await coreClient.connectSimulatedS40()
                activeDevice = .simulatedS40
                applySnapshot(snapshot)
                connectionState = .connected
                hapticTick &+= 1
            } catch {
                connectionState = .failed
                lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
            }
        }
    }

    public func connectDemoModel(_ model: HaylouCatalogModel) async {
        cancelBleAutoReconnect()
        autoConnectingDeviceId = nil
        bleTransport.stopScanning()
        await bleTransport.disconnect()
        await accessoryTransport.disconnect()
        activeTransportKind = .simulatedS40
        activeDemoModelId = model.modelId
        connectionState = .connecting
        lastBannerMessage = nil
        deviceLogs = []
        do {
            let snapshot = try await coreClient.connectSimulatedModel(modelId: model.modelId)
            activeDevice = DiscoveredHaylouDevice(
                id: "demo-\(model.modelId)",
                name: model.displayName,
                pid: model.pid,
                modelId: model.modelId,
                modelName: model.displayName,
                formFactor: model.formFactor,
                transportKind: .simulatedS40,
                rssi: nil,
                redactedAddress: PiiRedactor.redactedMac
            )
            applySnapshot(snapshot)
            crashDump = CrashDumpSummary()
            connectionState = .connected
            hapticTick &+= 1
        } catch {
            connectionState = .failed
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }
    #endif

    public func connect(device: DiscoveredHaylouDevice) async {
        userExplicitDisconnect = false
        cancelBleAutoReconnect()
        if device.transportKind == .externalAccessory {
            bleTransport.stopScanning()
            await bleTransport.disconnect()
        }
        await connectInternal(device: device, bleTimeoutSeconds: 10.0)
    }

    private func connectInternal(
        device: DiscoveredHaylouDevice,
        bleTimeoutSeconds: TimeInterval?,
        isAutoReconnect: Bool = false
    ) async {
        switch device.transportKind {
        #if DEBUG
        case .simulatedS40:
            if device.firmwareFlavor == .phon {
                await connectSimulatedPhon()
            } else if let mid = device.modelId,
               let model = catalogModels.first(where: { $0.modelId == mid }) {
                await connectDemoModel(model)
            } else {
                await connectSimulatedS40()
            }
        #endif
        case .coreBluetooth:
            guard isAdapterAvailable else {
                connectionState = .disconnected
                return
            }
            activeTransportKind = .coreBluetooth
            connectionState = isAutoReconnect ? .reconnecting : .connecting
            if !isAutoReconnect {
                lastBannerMessage = nil
            }
            deviceLogs = []
            if device.firmwareFlavor == .phon {
                prepareProPeqCache(forDeviceId: device.id)
            }
            do {
                try await bleTransport.connect(deviceId: device.id, timeoutSeconds: bleTimeoutSeconds)
                let snapshot: CoreSessionSnapshot
                if device.firmwareFlavor == .phon {
                    snapshot = try await coreClient.attachPhonTransport(
                        bleTransport,
                        modelId: device.modelId ?? 0xFFFF,
                        deviceName: device.name
                    )
                } else {
                    snapshot = try await coreClient.attachPlatformTransport(
                        bleTransport,
                        pid: device.pid,
                        deviceName: device.name
                    )
                }
                activeDevice = device
                applySnapshot(snapshot)
                if device.firmwareFlavor == .phon {
                    await checkSilentCrashDump()
                } else {
                    crashDump = CrashDumpSummary()
                    if let synced = try? await coreClient.refreshAllState() {
                        applySnapshot(synced)
                    }
                }
                saveLastDeviceRecord(
                    for: device,
                    resolvedName: identity.bluetoothName.isEmpty ? device.name : identity.bluetoothName,
                    resolvedFlavor: firmwareFlavor
                )
                connectionState = .connected
                hapticTick &+= 1
            } catch is CancellationError {
                if connectionState == .connecting || connectionState == .reconnecting {
                    connectionState = .disconnected
                }
            } catch {
                await bleTransport.disconnect()
                if isAutoReconnect {
                    connectionState = isAdapterAvailable ? .reconnecting : .disconnected
                } else {
                    connectionState = .failed
                    lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
                }
            }
        case .externalAccessory:
            activeTransportKind = .externalAccessory
            connectionState = isAutoReconnect ? .reconnecting : .connecting
            if !isAutoReconnect {
                lastBannerMessage = nil
            }
            deviceLogs = []
            do {
                let snapshot = try await coreClient.attachPlatformTransport(
                    accessoryTransport,
                    pid: device.pid,
                    deviceName: device.name
                )
                try await accessoryTransport.connect(deviceId: device.id)
                activeDevice = device
                applySnapshot(snapshot)
                // Allow Classic RFCOMM stream 1.5s post-open staging settle on physical Haylou headphones
                try? await Task.sleep(for: .milliseconds(1500))
                if let synced = try? await coreClient.refreshAllState() {
                    applySnapshot(synced)
                }
                saveLastDeviceRecord(
                    for: device,
                    resolvedName: identity.bluetoothName.isEmpty ? device.name : identity.bluetoothName,
                    resolvedFlavor: firmwareFlavor
                )
                connectionState = .connected
                hapticTick &+= 1
            } catch {
                if isAutoReconnect {
                    connectionState = .disconnected
                } else {
                    connectionState = .failed
                    lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
                }
            }
        }
    }

    public func disconnect() async {
        cancelAutoSaveProPeq()
        cancelBleAutoReconnect()
        userExplicitDisconnect = true
        autoConnectingDeviceId = nil
        bleTransport.stopScanning()
        await bleTransport.disconnect()
        await accessoryTransport.disconnect()
        await coreClient.disconnect()
        activeDevice = nil
        deviceLogs = []
        connectionState = .disconnected
    }

    public func refreshTelemetry() async {
        guard connectionState == .connected, !otaPhase.isRunning else { return }
        do {
            let snapshot = try await coreClient.refreshAllState()
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    // MARK: - Noise Control & Ambient

    public func selectListeningMode(_ mode: ListeningMode) async {
        guard !otaPhase.isRunning else { return }
        if listeningMode == mode && pendingListeningMode == nil && !listeningModeWorkerRunning {
            return
        }
        let baselineBeforeBatch = listeningMode
        listeningModeEditSeq &+= 1
        listeningMode = mode
        pendingListeningMode = mode
        hapticTick &+= 1

        guard !listeningModeWorkerRunning else { return }
        listeningModeWorkerRunning = true
        defer { listeningModeWorkerRunning = false }

        var rollbackTarget = baselineBeforeBatch
        while let nextMode = pendingListeningMode {
            pendingListeningMode = nil
            let seqAtSend = listeningModeEditSeq
            do {
                let snapshot = try await coreClient.setListeningMode(nextMode)
                rollbackTarget = snapshot.listeningMode
                if listeningModeEditSeq == seqAtSend && pendingListeningMode == nil {
                    listeningModeWorkerRunning = false
                    applySnapshot(snapshot)
                    return
                }
            } catch {
                if listeningModeEditSeq == seqAtSend && pendingListeningMode == nil {
                    listeningMode = rollbackTarget
                    lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
                    return
                }
            }
        }
    }

    public func selectAncLevel(_ level: NoiseReductionLevel) async {
        guard !otaPhase.isRunning, ancLevel != level else { return }
        let previous = ancLevel
        ancLevel = level
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setAncLevel(level)
            applySnapshot(snapshot)
        } catch {
            ancLevel = previous
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func setWindNoiseReduction(_ enabled: Bool) async {
        guard !otaPhase.isRunning, windNoiseReduction != enabled else { return }
        let previous = windNoiseReduction
        windNoiseReduction = enabled
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setWindNoiseReduction(enabled)
            applySnapshot(snapshot)
        } catch {
            windNoiseReduction = previous
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    // MARK: - Equalizer & Presets

    public func selectBuiltInPreset(_ preset: BuiltInEqPreset) async {
        guard !otaPhase.isRunning else { return }
        eqSelection = .builtIn(preset)
        let ref = preset.referenceGainsDb
        for idx in customBands.indices where idx < ref.count {
            customBands[idx].gainDb = ref[idx]
        }
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setBuiltInEqPreset(preset)
            applySnapshot(snapshot, preserveCustomSelection: nil)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func selectSoundMarketPreset(_ preset: SoundMarketPreset) async {
        guard !otaPhase.isRunning else { return }
        eqSelection = .soundMarket(preset)
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setSoundMarketPreset(preset)
            applySnapshot(snapshot, preserveSoundMarket: preset)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func previewCustomBandGain(index: Int, gainDb: Double) {
        guard customBands.indices.contains(index) else { return }
        let rounded = gainDb.rounded()
        if Int(customBands[index].gainDb.rounded()) == 0 && Int(rounded) != 0
            || Int(customBands[index].gainDb.rounded()) != 0 && Int(rounded) == 0 {
            hapticTick &+= 1
        }
        customBands[index].gainDb = min(max(gainDb, -12.0), 12.0)
        if case .custom = eqSelection {
            // Keep active custom selection ID while adjusting
        } else {
            eqSelection = .custom(nil)
        }
    }

    public func commitCustomEqualizer(selectedProfileId: UUID? = nil) async {
        guard !otaPhase.isRunning else { return }
        let intGains: [Int8] = customBands.map { band in
            let clamped = min(max(Int(band.gainDb.rounded()), -12), 12)
            return Int8(clamped)
        }
        for i in customBands.indices {
            customBands[i].gainDb = Double(intGains[i])
        }
        persistDeviceCustomEqCurve(gains: intGains, selectedProfileId: selectedProfileId)
        eqSelection = .custom(selectedProfileId)
        do {
            let snapshot = try await coreClient.setCustomEqualizerGains(intGains)
            applySnapshot(snapshot, preserveCustomSelection: selectedProfileId)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func applySavedCustomProfile(_ profile: CustomEqualizerProfile) async {
        for (idx, gain) in profile.gainsDb.enumerated() where customBands.indices.contains(idx) {
            customBands[idx].gainDb = Double(gain)
        }
        hapticTick &+= 1
        await commitCustomEqualizer(selectedProfileId: profile.id)
    }

    public func saveCurrentCustomProfile(named rawName: String) async {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let intGains: [Int8] = customBands.map { Int8(min(max(Int($0.gainDb.rounded()), -12), 12)) }
        let existingId = savedCustomProfiles.first(where: {
            $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        })?.id
        let profile = CustomEqualizerProfile(
            id: existingId ?? UUID(),
            name: trimmed,
            gainsDb: intGains
        )
        do {
            savedCustomProfiles = try await presetStore.saveProfile(profile)
            eqSelection = .custom(profile.id)
            hapticTick &+= 1
            await commitCustomEqualizer(selectedProfileId: profile.id)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func deleteCustomProfile(id: UUID) async {
        do {
            savedCustomProfiles = try await presetStore.deleteProfile(id: id)
            if eqSelection == .custom(id) {
                eqSelection = .custom(nil)
            }
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func resetCustomBandsFlat() async {
        for idx in customBands.indices {
            customBands[idx].gainDb = 0.0
        }
        hapticTick &+= 1
        await commitCustomEqualizer(selectedProfileId: nil)
    }

    // MARK: - Spatial Audio, Game Mode, Multipoint & LDAC

    public func selectSpatialMode(_ mode: SpatialAudioMode) async {
        guard !otaPhase.isRunning, spatialMode != mode else { return }
        spatialMode = mode
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setSpatialAudioMode(mode)
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func selectSpatialScene(_ scene: SpatialAudioScene) async {
        guard !otaPhase.isRunning, spatialScene != scene else { return }
        spatialScene = scene
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setSpatialAudioScene(scene)
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func setGameMode(_ enabled: Bool) async {
        guard !otaPhase.isRunning, gameModeEnabled != enabled else { return }
        gameModeEnabled = enabled
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setGameMode(enabled)
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func setMultipoint(_ enabled: Bool) async {
        guard !otaPhase.isRunning, multipointEnabled != enabled else { return }
        multipointEnabled = enabled
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setMultipoint(enabled)
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func setLdacPreference(_ enabled: Bool) async {
        guard !otaPhase.isRunning, ldacEnabled != enabled else { return }
        connectionState = .reconnecting
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setLdac(enabled)
            applySnapshot(snapshot)
            connectionState = .connected
        } catch {
            connectionState = .connected
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    // MARK: - Gestures & Device Management

    public func updateGesture(side: EarSide, trigger: GestureTrigger, action: GestureAction) async {
        guard !otaPhase.isRunning else { return }
        if let idx = gestures.firstIndex(where: { $0.side == side && $0.trigger == trigger }) {
            gestures[idx].action = action
        }
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setGesture(side: side, trigger: trigger, action: action)
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func setTouchSleepMode(_ enabled: Bool) async {
        guard !otaPhase.isRunning else { return }
        let prev = touchSleepModeEnabled
        touchSleepModeEnabled = enabled
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setTouchSleepMode(enabled)
            applySnapshot(snapshot)
        } catch {
            touchSleepModeEnabled = prev
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public var maxBluetoothNameUtf8Bytes: Int {
        (firmwareFlavor == .phon || capabilities.isPhon) ? 28 : 31
    }

    public static func containsControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F || CharacterSet.controlCharacters.contains(scalar)
        }
    }

    /// Silently trims Bluetooth local name on a valid UTF-8 character boundary without exposing byte limits in UI.
    @discardableResult
    public func renameDevice(to newName: String) async -> Bool {
        guard !otaPhase.isRunning, connectionState == .connected, capabilities.supportsRename else {
            return false
        }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if Self.containsControlCharacters(trimmed) {
            lastBannerMessage = "Headphone name can't contain control characters."
            return false
        }
        let cleaned = PiiRedactor.redact(trimmed)
        let safeName = Self.trimUtf8Prefix(cleaned, maxUtf8Length: maxBluetoothNameUtf8Bytes)
        guard !safeName.isEmpty else { return false }
        do {
            let snapshot = try await coreClient.setBluetoothName(safeName)
            applySnapshot(snapshot)
            if let activeDevice,
               activeDevice.transportKind == .coreBluetooth || activeDevice.transportKind == .externalAccessory {
                saveLastDeviceRecord(
                    for: activeDevice,
                    resolvedName: snapshot.identity.bluetoothName,
                    resolvedFlavor: snapshot.firmwareFlavor
                )
            }
            hapticTick &+= 1
            return true
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
            return false
        }
    }

    public func setFindDeviceRinging(_ ringing: Bool) async {
        guard !otaPhase.isRunning else { return }
        isFindingDevice = ringing
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setFindDeviceRinging(ringing)
            applySnapshot(snapshot)
        } catch {
            isFindingDevice = false
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func setWearDetection(_ enabled: Bool) async {
        guard !otaPhase.isRunning else { return }
        let prev = wearDetectionEnabled
        wearDetectionEnabled = enabled
        if firmwareFlavor == .phon {
            peripherals.imuWearEnabled = enabled
        }
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setWearDetection(enabled)
            applySnapshot(snapshot)
            if firmwareFlavor == .phon {
                peripherals.imuWearEnabled = snapshot.wearDetectionEnabled
            }
        } catch {
            wearDetectionEnabled = prev
            if firmwareFlavor == .phon {
                peripherals.imuWearEnabled = prev
            }
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func selectAutoOffTimer(_ option: AutoOffTimerOption) async {
        guard !otaPhase.isRunning else { return }
        autoOffTimer = option
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setAutoOffTimer(option)
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func performFactoryReset() async {
        guard !otaPhase.isRunning else { return }
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.factoryReset()
            applySnapshot(snapshot)
            lastBannerMessage = "Headphone settings restored to defaults."
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    // MARK: - Firmware Verification & Update

    public func inspectUfwFile(at url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            inspectUfwData(data, fileName: url.lastPathComponent)
        } catch {
            lastBannerMessage = "Couldn't open the selected update file."
        }
    }

    public func selectPhonAudioMode(_ mode: PhonAudioMode) async {
        guard !otaPhase.isRunning, phonAudioMode != mode else { return }
        audioModeEditGen &+= 1
        let gen = audioModeEditGen
        phonAudioMode = mode
        hapticTick &+= 1
        if audioModeConflationTask != nil {
            pendingAudioMode = mode
            return
        }
        // Apply the initial click inline so callers/tests observe the updated mode/codec
        // immediately, then hold a short 250 ms conflation cooldown for any rapid taps.
        do {
            let snapshot = try await coreClient.setPhonAudioMode(mode)
            if audioModeEditGen == gen {
                applySnapshot(snapshot)
            }
        } catch {
            if audioModeEditGen == gen {
                lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
            }
        }
        audioModeConflationTask = Task { [weak self] in
            defer { self?.audioModeConflationTask = nil }
            while let self {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let target = self.pendingAudioMode else { break }
                self.pendingAudioMode = nil
                let batchGen = self.audioModeEditGen
                do {
                    let snapshot = try await self.coreClient.setPhonAudioMode(target)
                    if self.audioModeEditGen == batchGen {
                        self.applySnapshot(snapshot)
                    }
                } catch {
                    if self.audioModeEditGen == batchGen {
                        self.lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
                    }
                }
            }
        }
    }

    public func updatePhonCueSettings(_ settings: PhonCueSettings) async {
        guard !otaPhase.isRunning else { return }
        let prev = phonCueSettings
        phonCueSettings = settings
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setPhonCueConfig(settings)
            applySnapshot(snapshot)
        } catch {
            phonCueSettings = prev
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func setPhonFactoryCompensation(_ enabled: Bool) async {
        guard !otaPhase.isRunning else { return }
        let prev = phonFactoryCompEnabled
        phonFactoryCompEnabled = enabled
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setPhonFactoryCompensation(enabled)
            applySnapshot(snapshot)
        } catch {
            phonFactoryCompEnabled = prev
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func updateSmartAncConfig(_ config: PhonSmartAncConfig) async {
        guard !otaPhase.isRunning else { return }
        let prev = phonSmartAncConfig
        phonSmartAncConfig = config
        windNoiseReduction = (config.windMode != .off)
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.setPhonSmartAncConfig(config)
            applySnapshot(snapshot)
        } catch {
            phonSmartAncConfig = prev
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func refreshSmartAncTelemetry() async {
        guard !otaPhase.isRunning else { return }
        do {
            let snapshot = try await coreClient.refreshPhonSmartAncTelemetry()
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func runFitCalibration(
        action: PhonFitCalibAction,
        compEnabled: Bool,
        maxBoostDbX10: Int
    ) async {
        guard !otaPhase.isRunning else { return }
        let clamped = max(10, min(60, maxBoostDbX10))
        phonFitCompEnabled = compEnabled
        phonFitMaxBoostDbX10 = clamped
        hapticTick &+= 1
        do {
            let snapshot = try await coreClient.runPhonFitCalibration(
                action: action,
                compEnabled: compEnabled,
                maxBoostDbX10: clamped
            )
            applySnapshot(snapshot)
            if snapshot.phonFitCalibResult.fitState == .ancRequired {
                lastBannerMessage = "Enable Noise Cancellation before Fit calibration."
            } else if snapshot.phonFitCalibResult.fitState == .refMissing {
                lastBannerMessage = "Calibrate Reference seal before running seal check."
            } else if snapshot.phonFitCalibResult.fitState == .noisyEnv {
                lastBannerMessage = "Environment too noisy for reliable Fit calibration."
            }
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func refreshAuracastSources() async {
        guard !otaPhase.isRunning else { return }
        isScanningAuracast = true
        defer { isScanningAuracast = false }
        do {
            auracastSources = try await coreClient.scanAuracastSources()
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func joinAuracastSource(broadcastId: UInt32, broadcastCode: Data? = nil) async {
        guard !otaPhase.isRunning else { return }
        do {
            let snapshot = try await coreClient.joinAuracast(broadcastId: broadcastId, broadcastCode: broadcastCode)
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func stopAuracast() async {
        guard !otaPhase.isRunning else { return }
        do {
            let snapshot = try await coreClient.stopAuracast()
            applySnapshot(snapshot)
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    private func validateFirmwareContainer(_ data: Data, fileName: String, for flavor: FirmwareFlavor) throws -> UfwVerificationReport {
        let lower = fileName.lowercased()
        let hasPhonOtaMagic = data.count >= 7 && data[data.startIndex] == 0x50 &&
            data[data.startIndex + 1] == 0x48 && data[data.startIndex + 2] == 0x4F &&
            data[data.startIndex + 3] == 0x4E && data[data.startIndex + 4] == 0x4F &&
            data[data.startIndex + 5] == 0x54 && data[data.startIndex + 6] == 0x41
        let looksLikePhonOta = lower.hasSuffix(".phonota") || hasPhonOtaMagic
        if flavor == .phon {
            if !looksLikePhonOta && lower.hasSuffix(".ufw") {
                return UfwVerificationReport(
                    fileName: fileName,
                    fileSizeBytes: data.count,
                    isValid: false,
                    chipName: "JL708N",
                    derivedChipKey: 0,
                    formatVersion: 0,
                    entryCount: 0,
                    headerCrcValid: false,
                    directoryCrcValid: false,
                    bankDescriptorsValid: false,
                    summaryMessage: "Phon headphones require a signed .phonota package (not a stock .ufw file)."
                )
            }
            return try coreClient.verifyPhonOtaData(data, fileName: fileName)
        } else {
            if looksLikePhonOta {
                return UfwVerificationReport(
                    fileName: fileName,
                    fileSizeBytes: data.count,
                    isValid: false,
                    chipName: "",
                    derivedChipKey: 0,
                    formatVersion: 0,
                    entryCount: 0,
                    headerCrcValid: false,
                    directoryCrcValid: false,
                    bankDescriptorsValid: false,
                    summaryMessage: "Stock Haylou headphones require a .ufw update file (not an Phon .phonota package)."
                )
            }
            return try coreClient.verifyUfwData(data, fileName: fileName)
        }
    }

    private func evaluateFirmwareContainer(_ data: Data, fileName: String, for flavor: FirmwareFlavor) -> UfwVerificationReport {
        do {
            return try validateFirmwareContainer(data, fileName: fileName, for: flavor)
        } catch {
            return UfwVerificationReport(
                fileName: fileName,
                fileSizeBytes: data.count,
                isValid: false,
                chipName: "",
                derivedChipKey: 0,
                formatVersion: 0,
                entryCount: 0,
                headerCrcValid: false,
                directoryCrcValid: false,
                bankDescriptorsValid: false,
                summaryMessage: "This file isn't a valid headphone update."
            )
        }
    }

    public func inspectUfwData(_ data: Data, fileName: String) {
        loadedUfwData = data
        otaPhase = .idle
        ufwReport = evaluateFirmwareContainer(data, fileName: fileName, for: firmwareFlavor)
        hapticTick &+= 1
    }

    public func startOtaUpdate() async {
        guard let ufwData = loadedUfwData, let report = ufwReport, report.isValid else {
            otaPhase = .failed(reason: "Choose a verified update file first.")
            return
        }
        let rechecked = evaluateFirmwareContainer(ufwData, fileName: report.fileName, for: firmwareFlavor)
        if !rechecked.isValid {
            ufwReport = rechecked
            otaPhase = .failed(reason: rechecked.summaryMessage)
            return
        }
        guard battery.meetsOtaSafetyThreshold else {
            otaPhase = .failed(reason: "Charge your headphones to at least 50% before updating.")
            return
        }
        guard !otaPhase.isRunning else { return }

        otaPhase = .primingSppSlot
        lastBannerMessage = nil
        hapticTick &+= 1
        do {
            let onProgress: @Sendable (OtaCoordinatorPhase) -> Void = { [weak self] phase in
                guard phase.isRunning else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.otaPhase.isRunning else { return }
                    self.otaPhase = phase
                }
            }
            let snapshot: CoreSessionSnapshot
            if firmwareFlavor == .phon {
                snapshot = try await coreClient.runPhonOtaUpdate(phonotaData: ufwData, onProgress: onProgress)
            } else {
                snapshot = try await coreClient.runOtaUpdate(ufwData: ufwData, onProgress: onProgress)
            }
            applySnapshot(snapshot)
            otaPhase = .completed
            hapticTick &+= 1
        } catch let coreErr as OpenHaylouCoreError {
            if otaPhase == .failed(reason: "Update cancelled.") {
                return
            }
            let reason = Self.friendlyOtaFailureReason(code: coreErr.code, detail: coreErr.message)
            otaPhase = .failed(reason: reason)
            lastBannerMessage = reason
        } catch {
            if otaPhase == .failed(reason: "Update cancelled.") {
                return
            }
            let reason = "Update couldn't be completed. Keep headphones nearby and try again."
            otaPhase = .failed(reason: reason)
            lastBannerMessage = reason
        }
    }

    nonisolated public static func canCancelOta(phase: OtaCoordinatorPhase, for flavor: FirmwareFlavor) -> Bool {
        if flavor == .phon {
            switch phase {
            case .primingSppSlot, .authenticating, .readingTargetInfo, .inquiringPackage,
                 .enteringUpdateMode, .transferringBlocks:
                return true
            default:
                return false
            }
        }
        return phase.canCancelSafely
    }

    public var canCancelActiveOta: Bool {
        Self.canCancelOta(phase: otaPhase, for: firmwareFlavor)
    }

    /// Safely cancels a stalled pre-transfer OTA handshake or cooperative Phon OTA session.
    public func cancelOtaHandshake() {
        guard canCancelActiveOta else { return }
        coreClient.cancelOtaHandshake()
        otaPhase = .failed(reason: "Update cancelled.")
        hapticTick &+= 1
    }

    nonisolated private static func isDetailedRcspOtaDiagnostic(_ lowerDetail: String) -> Bool {
        lowerDetail.contains("0x8e")
            || lowerDetail.contains("remote_file_not_match")
            || lowerDetail.contains("flash/bank layout")
            || lowerDetail.contains("flash mismatch")
            || lowerDetail.contains("incompatible stock flash")
            || lowerDetail.contains("rfcomm read timeout")
    }

    /// Maps `phon_error_code_t` and non-PII `core` diagnostic detail to plain Apple HIG consumer copy
    /// without ever masking non-timeout errors as timeouts or exposing protocol/hex jargon,
    /// while preserving `libphon`'s clear `0x8E` flash-layout vs stall explanations.
    nonisolated public static func friendlyOtaFailureReason(code: Int32, detail: String = "") -> String {
        let lower = detail.lowercased()
        let cleanedDetail = PiiRedactor.redact(detail).trimmingCharacters(in: .whitespacesAndNewlines)
        if code == 13 || lower.contains("cancel") {
            return "Update cancelled."
        }
        switch code {
        case 2: // PHON_ERR_NOT_CONNECTED
            return "Headphones disconnected during update setup. Reconnect and try again."
        case 3: // PHON_ERR_TRANSPORT
            return "Bluetooth connection was interrupted during update. Keep your headphones nearby and try again."
        case 4: // PHON_ERR_TIMEOUT
            return "Update connection timed out. Close other audio apps and try again."
        case 5: // PHON_ERR_PROTOCOL
            return "Unexpected response from headphones during update setup. Reconnect your headphones and try again."
        case 6: // PHON_ERR_DEVICE_REJECTED
            if lower.contains("up to date") || lower.contains("same version") || lower.contains("already") {
                return "Your headphones already have this software version installed."
            }
            if lower.contains("battery") || lower.contains("low") {
                return "Charge your headphones to at least 50% before updating."
            }
            if lower.contains("busy") || lower.contains("call") {
                return "Pause audio playback or end active calls before updating."
            }
            return "Your headphones declined the update request. Make sure battery is above 50% and try again."
        case 7: // PHON_ERR_UNSUPPORTED
            return "This headphone model doesn't support wireless software updates."
        case 8: // PHON_ERR_UFW_INVALID
            return "This file isn't a valid headphone update."
        case 9: // PHON_ERR_OTA_AUTH
            return "Headphone verification didn't complete. Reconnect your headphones and try again."
        case 10: // PHON_ERR_OTA_PRECONDITION
            if lower.contains("up to date") || lower.contains("same version") || lower.contains("already") {
                return "Your headphones already have this software version installed."
            }
            if lower.contains("battery") || lower.contains("low") {
                return "Charge your headphones to at least 50% before updating."
            }
            return "Charge your headphones to at least 50% and disconnect secondary devices before updating."
        case 11: // PHON_ERR_OTA_TRANSFER
            if isDetailedRcspOtaDiagnostic(lower), !cleanedDetail.isEmpty {
                return cleanedDetail
            }
            return "Software transfer was interrupted. Keep your headphones powered on and try again."
        case 12: // PHON_ERR_OTA_VERIFICATION
            if isDetailedRcspOtaDiagnostic(lower), !cleanedDetail.isEmpty {
                return cleanedDetail
            }
            return "Update verification failed on your headphones. No changes were applied — please try again."
        default:
            if isDetailedRcspOtaDiagnostic(lower), !cleanedDetail.isEmpty {
                return cleanedDetail
            }
            if lower.contains("timed out") {
                return "Update connection timed out. Close other audio apps and try again."
            }
            if lower.contains("auth") {
                return "Headphone verification didn't complete. Reconnect your headphones and try again."
            }
            if lower.contains("up to date") || lower.contains("same version") {
                return "Your headphones already have this software version installed."
            }
            if lower.contains("battery") {
                return "Charge your headphones to at least 50% before updating."
            }
            if lower.contains("disconnect") {
                return "Headphones disconnected during update setup. Reconnect and try again."
            }
            return "Update couldn't be completed. Keep headphones nearby and try again."
        }
    }

    // MARK: - Internal Helpers

    private static func trimUtf8Prefix(_ text: String, maxUtf8Length: Int) -> String {
        guard text.utf8.count > maxUtf8Length else { return text }
        var result = ""
        var used = 0
        for ch in text {
            let len = String(ch).utf8.count
            if used + len > maxUtf8Length { break }
            result.append(ch)
            used += len
        }
        return result
    }

    public static func stableDeviceId(for device: DiscoveredHaylouDevice) -> String {
        switch device.transportKind {
        case .coreBluetooth:
            return PiiRedactor.redact(device.id)
        case .externalAccessory:
            let seed = "ea|\(PiiRedactor.redact(device.name))|\(device.pid)|\(device.modelName)"
            let digest = SHA256.hash(data: Data(seed.utf8))
            let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
            return "ea-hash-\(hex)"
        #if DEBUG
        case .simulatedS40:
            return PiiRedactor.redact(device.id)
        #endif
        }
    }

    private static func matchesExternalAccessory(_ accessory: DiscoveredHaylouDevice, record: LastDeviceRecord) -> Bool {
        guard accessory.transportKind == .externalAccessory,
              record.transportKind == .externalAccessory else {
            return false
        }
        if accessory.id == record.stableId || stableDeviceId(for: accessory) == record.stableId {
            return true
        }
        return !record.displayName.isEmpty
            && accessory.name.caseInsensitiveCompare(record.displayName) == .orderedSame
    }

    private func saveLastDeviceRecord(
        for device: DiscoveredHaylouDevice,
        resolvedName: String? = nil,
        resolvedFlavor: FirmwareFlavor? = nil
    ) {
        guard device.transportKind == .coreBluetooth || device.transportKind == .externalAccessory else {
            return
        }
        let trimmed = resolvedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = (trimmed?.isEmpty == false) ? trimmed! : device.name
        let record = LastDeviceRecord(
            stableId: Self.stableDeviceId(for: device),
            displayName: effectiveName,
            firmwareFlavor: resolvedFlavor ?? device.firmwareFlavor,
            transportKind: device.transportKind
        )
        lastDeviceRecord = record
        if let encoded = try? JSONEncoder().encode(record) {
            appDefaults.set(encoded, forKey: Self.lastDeviceRecordKey)
        }
    }

    private func resetHydratedStateToDisconnected() {
        cancelAutoSaveProPeq()
        activeDevice = nil
        deviceLogs = []
        crashDump = CrashDumpSummary()
        phonCapabilities = nil
        phonBuildInfo = nil
        auracastSources = []
        isScanningAuracast = false
        isFindingDevice = false
        if otaPhase.isRunning {
            otaPhase = .failed(reason: "Bluetooth was turned off during update.")
        }
        identity = DeviceIdentity()
        capabilities = .s40Default
        battery = BatteryTelemetry(headsetPercent: nil)
        firmwareFlavor = .stockHaylou
        listeningMode = .off
        ancLevel = .deep
        windNoiseReduction = false
        eqSelection = .builtIn(.balancedDefault)
        customBands = EqualizerBand.flat10Band
        spatialMode = .off
        spatialScene = .music
        gameModeEnabled = false
        multipointEnabled = false
        multipointPeers = []
        ldacEnabled = false
        wearDetectionEnabled = false
        touchSleepModeEnabled = false
        connectionState = .disconnected
    }

    public func handleSceneBecameActive() async {
        connectedAccessories = accessoryTransport.connectedAccessories()
        await attemptAutoReconnectIfEligible()
    }

    private func handleBleAdapterStateChange(available: Bool) async {
        if !available {
            isAdapterAvailable = false
            cancelBleAutoReconnect()
            autoConnectingDeviceId = nil
            discoveredBleDevices = []
            #if DEBUG
            if activeTransportKind == .simulatedS40 {
                return
            }
            #endif
            coreClient.setAdapterAvailable(false)
            if activeTransportKind == .coreBluetooth || activeDevice?.transportKind == .coreBluetooth {
                resetHydratedStateToDisconnected()
            }
            return
        }

        isAdapterAvailable = true
        coreClient.setAdapterAvailable(true)
        await attemptAutoReconnectIfEligible()
    }

    private func handleExternalAccessoryConnectUpdate(_ accessories: [DiscoveredHaylouDevice]) async {
        guard autoReconnectLastDevice,
              !userExplicitDisconnect,
              !otaPhase.isRunning else {
            return
        }
        let isSim: Bool
        #if DEBUG
        isSim = activeTransportKind == .simulatedS40
        #else
        isSim = false
        #endif
        guard (connectionState != .connected || isSim), connectionState != .connecting else {
            return
        }
        if let record = lastDeviceRecord {
            guard record.transportKind == .externalAccessory else { return }
            if let matched = accessories.first(where: { Self.matchesExternalAccessory($0, record: record) }) {
                await connect(device: matched)
            }
        } else if let firstStock = accessories.first(where: { $0.transportKind == .externalAccessory }) {
            await connect(device: firstStock)
        }
    }

    private func attemptAutoReconnectIfEligible() async {
        guard autoReconnectLastDevice, !userExplicitDisconnect, !otaPhase.isRunning else {
            return
        }
        let isSim: Bool
        #if DEBUG
        isSim = activeTransportKind == .simulatedS40
        #else
        isSim = false
        #endif
        guard (connectionState != .connected || isSim), connectionState != .connecting else {
            return
        }
        guard let record = lastDeviceRecord else {
            connectedAccessories = accessoryTransport.connectedAccessories()
            if let firstStock = connectedAccessories.first(where: { $0.transportKind == .externalAccessory }) {
                await connectInternal(device: firstStock, bleTimeoutSeconds: nil, isAutoReconnect: true)
            }
            return
        }

        switch record.transportKind {
        case .externalAccessory:
            connectedAccessories = accessoryTransport.connectedAccessories()
            if let matched = connectedAccessories.first(where: { Self.matchesExternalAccessory($0, record: record) }) {
                await connectInternal(device: matched, bleTimeoutSeconds: nil, isAutoReconnect: true)
            }
        case .coreBluetooth:
            guard isAdapterAvailable else { return }
            bleTransport.retrieveKnownAndConnectedPeripherals(
                savedDeviceId: record.stableId,
                savedDisplayName: record.displayName,
                savedFlavor: record.firmwareFlavor
            )
            let resolvedPid = BleAdvertisementParser.matchKnownAdvertisedName(record.displayName)
                ?? HaylouTransportConstants.s40ProductId
            let resolved = coreClient.resolveModel(pid: UInt16(resolvedPid))
            let target = DiscoveredHaylouDevice(
                id: record.stableId,
                name: record.displayName,
                pid: UInt16(resolvedPid),
                modelName: resolved.name,
                formFactor: resolved.formFactor,
                transportKind: .coreBluetooth,
                firmwareFlavor: record.firmwareFlavor,
                rssi: nil,
                redactedAddress: PiiRedactor.redactedMac
            )
            bleTransport.startScanning(backgroundPhonOnly: false)
            scheduleBleAutoReconnect(for: target)
        #if DEBUG
        case .simulatedS40:
            break
        #endif
        }
    }

    private func cancelBleAutoReconnect() {
        bleAutoReconnectTask?.cancel()
        bleAutoReconnectTask = nil
        bleTransport.cancelPassiveWake(cancelConnection: true)
    }

    private func scheduleBleAutoReconnect(for device: DiscoveredHaylouDevice) {
        guard autoReconnectLastDevice,
              !userExplicitDisconnect,
              isAdapterAvailable,
              !otaPhase.isRunning,
              bleAutoReconnectTask == nil else {
            return
        }
        bleAutoReconnectTask = Task { @MainActor [weak self] in
            defer { self?.bleAutoReconnectTask = nil }
            let isSimulatedSessionNow: () -> Bool = { [weak self] in
                guard let self else { return false }
                #if DEBUG
                return self.activeTransportKind == .simulatedS40
                #else
                return false
                #endif
            }
            let delaysMs = [900, 2200, 4500]
            for waitMs in delaysMs {
                try? await Task.sleep(for: .milliseconds(waitMs))
                guard let self,
                      !Task.isCancelled,
                      self.autoReconnectLastDevice,
                      !self.userExplicitDisconnect,
                      self.isAdapterAvailable,
                      !self.otaPhase.isRunning else {
                    return
                }
                if self.connectionState == .connected && !isSimulatedSessionNow() { return }
                self.bleTransport.retrieveKnownAndConnectedPeripherals(
                    savedDeviceId: device.id,
                    savedDisplayName: device.name,
                    savedFlavor: device.firmwareFlavor
                )
                self.bleTransport.startScanning(backgroundPhonOnly: device.firmwareFlavor == .phon)
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled,
                      self.autoReconnectLastDevice,
                      !self.userExplicitDisconnect,
                      self.isAdapterAvailable,
                      !self.otaPhase.isRunning else {
                    return
                }
                if !isSimulatedSessionNow() || self.discoveredBleDevices.contains(where: { $0.id == device.id }) {
                    await self.connectInternal(device: device, bleTimeoutSeconds: 8.0, isAutoReconnect: true)
                    if self.connectionState == .connected && !isSimulatedSessionNow() { return }
                }
            }
            // Keep CoreBluetooth hardware peripheral reconnect + background scan armed across suspension
            // without leaving connectionState stuck in .connecting (so UI & discovery stay responsive).
            while !Task.isCancelled {
                guard let self,
                      self.autoReconnectLastDevice,
                      !self.userExplicitDisconnect,
                      self.isAdapterAvailable,
                      !self.otaPhase.isRunning else {
                    return
                }
                if self.connectionState == .connected && !isSimulatedSessionNow() { return }
                self.bleTransport.retrieveKnownAndConnectedPeripherals(
                    savedDeviceId: device.id,
                    savedDisplayName: device.name,
                    savedFlavor: device.firmwareFlavor
                )
                self.bleTransport.startScanning(backgroundPhonOnly: device.firmwareFlavor == .phon)
                switch await self.bleTransport.awaitPeripheralWake(id: device.id) {
                case .ready:
                    guard !Task.isCancelled,
                          self.autoReconnectLastDevice,
                          !self.userExplicitDisconnect,
                          self.isAdapterAvailable,
                          !self.otaPhase.isRunning else {
                        return
                    }
                    if self.connectionState == .connected && !isSimulatedSessionNow() { return }
                    await self.connectInternal(device: device, bleTimeoutSeconds: 10.0, isAutoReconnect: true)
                    if self.connectionState == .connected && !isSimulatedSessionNow() { return }
                case .transientFailure:
                    break
                case .unavailable:
                    if !self.isAdapterAvailable {
                        return
                    }
                }
                if Task.isCancelled
                    || !self.autoReconnectLastDevice
                    || self.userExplicitDisconnect
                    || !self.isAdapterAvailable
                    || (self.connectionState == .connected && !isSimulatedSessionNow()) {
                    return
                }
                try? await Task.sleep(for: .milliseconds(3000))
            }
        }
    }

    private func currentCustomEqDeviceKey() -> String {
        if let id = activeDevice?.id, !id.isEmpty {
            return id
        }
        return "pid-\(identity.pid)"
    }

    private func persistDeviceCustomEqCurve(gains: [Int8], selectedProfileId: UUID?) {
        guard gains.count == 10 else { return }
        let key = currentCustomEqDeviceKey()
        proEqDefaults.set(gains.map(Int.init), forKey: "custom_eq_bands_\(key)")
        if let selectedProfileId {
            proEqDefaults.set(selectedProfileId.uuidString, forKey: "custom_eq_profile_\(key)")
        } else {
            proEqDefaults.removeObject(forKey: "custom_eq_profile_\(key)")
        }
    }

    private func loadPersistedDeviceCustomEqCurve() -> (gains: [Int8], profileId: UUID?)? {
        let key = currentCustomEqDeviceKey()
        guard let raw = proEqDefaults.array(forKey: "custom_eq_bands_\(key)") as? [Int],
              raw.count == 10 else {
            return nil
        }
        let gains = raw.map { Int8(min(max($0, -12), 12)) }
        let pid = proEqDefaults.string(forKey: "custom_eq_profile_\(key)").flatMap(UUID.init(uuidString:))
        return (gains, pid)
    }

    private func applySnapshot(
        _ snapshot: CoreSessionSnapshot,
        preserveCustomSelection: UUID?? = .none,
        preserveSoundMarket: SoundMarketPreset? = nil
    ) {
        identity = snapshot.identity
        capabilities = snapshot.capabilities
        battery = snapshot.battery
        if !listeningModeWorkerRunning && pendingListeningMode == nil {
            listeningMode = snapshot.listeningMode
        }
        ancLevel = snapshot.ancLevel
        windNoiseReduction = snapshot.windNoiseReduction

        let persistedCustom = (snapshot.firmwareFlavor == .stockHaylou) ? loadPersistedDeviceCustomEqCurve() : nil
        let snapshotBandsAllZero = snapshot.customBands.allSatisfy { abs($0.gainDb) < 0.001 }

        if !snapshot.customBands.isEmpty {
            if snapshot.firmwareFlavor == .stockHaylou,
               snapshotBandsAllZero,
               let saved = persistedCustom {
                customBands = snapshot.customBands.enumerated().map { idx, band in
                    var copy = band
                    copy.gainDb = idx < saved.gains.count ? Double(saved.gains[idx]) : 0.0
                    return copy
                }
            } else {
                customBands = snapshot.customBands
            }
        }

        if let market = preserveSoundMarket {
            eqSelection = .soundMarket(market)
        } else if let customIdOpt = preserveCustomSelection {
            eqSelection = .custom(customIdOpt)
        } else if case .custom(nil) = snapshot.eqSelection, snapshot.firmwareFlavor == .stockHaylou {
            let curIntGains = customBands.map { Int8(min(max(Int($0.gainDb.rounded()), -12), 12)) }
            let matchedId = persistedCustom?.profileId.flatMap { pid in
                savedCustomProfiles.contains(where: { $0.id == pid }) ? pid : nil
            } ?? savedCustomProfiles.first(where: { $0.gainsDb == curIntGains })?.id
            eqSelection = .custom(matchedId)
        } else {
            eqSelection = snapshot.eqSelection
        }
        spatialMode = snapshot.spatialMode
        spatialScene = snapshot.spatialScene
        gameModeEnabled = snapshot.gameModeEnabled
        multipointEnabled = snapshot.multipointEnabled
        multipointPeers = snapshot.multipointPeers
        ldacEnabled = snapshot.ldacEnabled
        wearDetectionEnabled = snapshot.wearDetectionEnabled
        autoOffTimer = snapshot.autoOffTimer
        isFindingDevice = snapshot.isFindingDevice
        gestures = snapshot.gestures
        touchSleepModeEnabled = snapshot.touchSleepModeEnabled
        let previousFlavor = firmwareFlavor
        firmwareFlavor = snapshot.firmwareFlavor
        if previousFlavor != snapshot.firmwareFlavor,
           !otaPhase.isRunning,
           let stagedData = loadedUfwData,
           let prevReport = ufwReport {
            ufwReport = evaluateFirmwareContainer(stagedData, fileName: prevReport.fileName, for: snapshot.firmwareFlavor)
        }
        phonCapabilities = snapshot.phonCapabilities
        phonBuildInfo = snapshot.phonBuildInfo
        phonAudioMode = snapshot.phonAudioMode
        phonCodec = snapshot.phonCodec
        phonSampleRateHz = snapshot.phonSampleRateHz
        phonChargingFlags = snapshot.phonChargingFlags
        phonCueSettings = snapshot.phonCueSettings
        phonActiveBank = snapshot.phonActiveBank
        phonBatteryMv = snapshot.phonBatteryMv
        phonAuracastState = snapshot.phonAuracastState
        phonBroadcastId = snapshot.phonBroadcastId
        phonSmartAncConfig = snapshot.phonSmartAncConfig
        phonSmartAncTelemetry = snapshot.phonSmartAncTelemetry
        phonFitCalibResult = snapshot.phonFitCalibResult
        phonFitCompEnabled = snapshot.phonFitCompEnabled
        phonFitMaxBoostDbX10 = snapshot.phonFitMaxBoostDbX10
    }

    // MARK: - 64-Band Pro PEQ Studio (B4) — Optimistic RAM Editing + Save/Revert

    public func addProPeqBand(
        frequencyHz: Double = 1000.0,
        gainDb: Double = 2.0,
        type: PeqFilterType = .peaking,
        layer: PeqLayerKind? = nil
    ) {
        guard !otaPhase.isRunning else { return }
        let cap = peqStudio.editableBandCap
        guard peqStudio.bands.count < cap else {
            lastBannerMessage = cap < PeqStudioState.maxBands
                ? "Hardware limit reached (\(cap) editable + 10 Base)"
                : "64-band hardware limit reached"
            return
        }
        let requested = (layer == .base) ? nil : layer
        var targetLayer = requested ?? ((peqStudio.activeEditLayer == .base) ? .user : peqStudio.activeEditLayer)
        if !peqStudio.enabledLayers.contains(targetLayer) {
            if let visibleEditable = [PeqLayerKind.user, .autoEq, .emulation].first(where: { peqStudio.enabledLayers.contains($0) }) {
                targetLayer = visibleEditable
            } else {
                targetLayer = .user
                peqStudio.enabledLayers.insert(.user)
            }
        }
        let band = ProPeqBand(layer: targetLayer, enabled: true, type: type, frequencyHz: frequencyHz, q: 1.41, gainDb: gainDb)
        peqStudio.bands.append(band)
        peqStudio.selectedBandId = band.id
        peqStudio.activeEditLayer = targetLayer
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func stageProPeqBand(
        id: UUID,
        frequencyHz: Double? = nil,
        gainDb: Double? = nil,
        q: Double? = nil
    ) {
        guard let idx = peqStudio.bands.firstIndex(where: { $0.id == id }) else { return }
        if let frequencyHz {
            peqStudio.bands[idx].frequencyHz = min(max(frequencyHz, 20.0), 20_000.0)
        }
        if let gainDb {
            peqStudio.bands[idx].gainDb = min(max((gainDb * 10.0).rounded() / 10.0, -15.0), 15.0)
        }
        if let q {
            peqStudio.bands[idx].q = min(max((q * 100.0).rounded() / 100.0, 0.1), 24.0)
        }
        peqStudio.selectedBandId = id
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        scheduleProPeqSync(persistFlash: false)
    }

    public func commitProPeqRam() {
        scheduleProPeqSync(persistFlash: false)
    }

    public func selectProPeqBand(id: UUID?) {
        peqStudio.selectedBandId = id
    }

    public func setProPeqBandType(id: UUID, type: PeqFilterType) {
        guard let idx = peqStudio.bands.firstIndex(where: { $0.id == id }) else { return }
        peqStudio.bands[idx].type = type
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func toggleProPeqBandEnabled(id: UUID) {
        guard let idx = peqStudio.bands.firstIndex(where: { $0.id == id }) else { return }
        peqStudio.bands[idx].enabled.toggle()
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func deleteProPeqBand(id: UUID) {
        peqStudio.bands.removeAll(where: { $0.id == id })
        if peqStudio.selectedBandId == id {
            peqStudio.selectedBandId = peqStudio.bands.last?.id
        }
        if peqStudio.soloBandId == id {
            peqStudio.soloBandId = nil
        }
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func toggleProPeqSolo(id: UUID?) {
        if let id, peqStudio.soloBandId != id {
            peqStudio.soloBandId = id
        } else {
            peqStudio.soloBandId = nil
        }
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func toggleProPeqLayer(_ layer: PeqLayerKind) {
        if layer == .base {
            let nowEnabled = !peqStudio.enabledLayers.contains(.base)
            if nowEnabled {
                peqStudio.enabledLayers.insert(.base)
            } else {
                peqStudio.enabledLayers.remove(.base)
            }
            phonFactoryCompEnabled = nowEnabled
            if peqStudio.activeEditLayer == .base {
                peqStudio.activeEditLayer = .user
            }
            peqStudio.recomputePreamp()
            hapticTick += 1
            Task { [weak self] in
                await self?.setPhonFactoryCompensation(nowEnabled)
            }
            return
        }
        if peqStudio.enabledLayers.contains(layer) {
            peqStudio.enabledLayers.remove(layer)
            if peqStudio.activeEditLayer == layer {
                peqStudio.activeEditLayer = [PeqLayerKind.user, .autoEq, .emulation]
                    .first(where: { peqStudio.enabledLayers.contains($0) }) ?? .user
            }
        } else {
            peqStudio.enabledLayers.insert(layer)
            peqStudio.activeEditLayer = layer
        }
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func toggleProPeqAutoPreamp(_ enabled: Bool) {
        peqStudio.autoPreampEnabled = enabled
        if !enabled {
            peqStudio.manualPreampDb = 0.0
        }
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        scheduleProPeqSync(persistFlash: false)
    }

    public func setProPeqManualPreamp(_ db: Double) {
        peqStudio.manualPreampDb = min(max((db * 10.0).rounded() / 10.0, -18.0), 0.0)
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        scheduleProPeqSync(persistFlash: false)
    }

    public func toggleProPeqBypass(_ bypass: Bool) {
        peqStudio.globalBypass = bypass
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func importAutoEqText(_ rawText: String, presetName: String? = nil) {
        let otherCount = peqStudio.bands.filter { $0.layer != .autoEq }.count
        let budget = max(0, peqStudio.editableBandCap - otherCount)
        let parsed = AutoEqParser.parse(rawText, maxBands: budget)
        guard !parsed.bands.isEmpty else {
            lastBannerMessage = "No valid AutoEQ filters found"
            return
        }
        peqStudio.bands.removeAll(where: { $0.layer == .autoEq })
        peqStudio.bands.append(contentsOf: parsed.bands)
        peqStudio.enabledLayers.insert(.autoEq)
        peqStudio.activeEditLayer = .autoEq
        peqStudio.activeAutoEqName = presetName ?? parsed.name ?? "AutoEQ Import"
        peqStudio.selectedBandId = parsed.bands.last?.id
        if !peqStudio.autoPreampEnabled, let parsedPreamp = parsed.preampDb {
            peqStudio.manualPreampDb = min(max(parsedPreamp, -18.0), 0.0)
        }
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        lastBannerMessage = "Imported \(parsed.bands.count) AutoEQ filters"
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func applyTargetEmulation(_ preset: TargetEmulationPreset) {
        let isSame = (peqStudio.activeEmulationName == preset.name)
        peqStudio.bands.removeAll(where: { $0.layer == .emulation })
        if isSame {
            peqStudio.activeEmulationName = nil
        } else {
            let budget = max(0, peqStudio.editableBandCap - peqStudio.bands.count)
            let fresh = preset.bands.prefix(budget).map { b in
                ProPeqBand(layer: .emulation, enabled: true, type: b.type, frequencyHz: b.frequencyHz, q: b.q, gainDb: b.gainDb)
            }
            peqStudio.bands.append(contentsOf: fresh)
            peqStudio.enabledLayers.insert(.emulation)
            peqStudio.activeEditLayer = .emulation
            peqStudio.activeEmulationName = preset.name
            lastBannerMessage = "Applied target: \(preset.name)"
        }
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        hapticTick += 1
        scheduleProPeqSync(persistFlash: false)
    }

    public func clearProPeqLayer(_ layer: PeqLayerKind) {
        peqStudio.bands.removeAll(where: { $0.layer == layer })
        if layer == .autoEq { peqStudio.activeAutoEqName = nil }
        if layer == .emulation { peqStudio.activeEmulationName = nil }
        peqStudio.ramDirty = true
        peqStudio.recomputePreamp()
        scheduleProPeqSync(persistFlash: false)
    }

    public func saveProPeqToFlash() {
        saveProPeqToFlash(silent: false)
    }

    public func saveProPeqToFlash(silent: Bool) {
        guard !otaPhase.isRunning else { return }
        cancelAutoSaveProPeq()
        peqStudio.savedFlashBands = peqStudio.bands
        peqStudio.ramDirty = false
        setPeqStudioForActiveDevice(peqStudio)
        if !silent {
            hapticTick += 1
            lastBannerMessage = "PEQ profile saved to flash"
        }
        scheduleProPeqSync(persistFlash: true)
    }

    public func revertProPeqToSaved() {
        guard !otaPhase.isRunning else { return }
        cancelAutoSaveProPeq()
        pendingProPeqRequest = nil
        pendingProPeqRevert = true
        peqStudio.bands = peqStudio.savedFlashBands
        peqStudio.soloBandId = nil
        peqStudio.ramDirty = false
        peqStudio.recomputePreamp()
        setPeqStudioForActiveDevice(peqStudio)
        hapticTick += 1
        lastBannerMessage = "Reverted to saved flash profile"
        ensureProPeqWorker()
    }

    public func updatePsychoacoustics(_ next: PsychoacousticsSettings) {
        guard !otaPhase.isRunning else { return }
        psychoacoustics = next
        pendingPsychoRequest = next
        guard psychoConflationTask == nil else { return }
        psychoConflationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.psychoConflationTask = nil }
            while let cfg = self.pendingPsychoRequest {
                self.pendingPsychoRequest = nil
                do {
                    try await self.coreClient.setPsychoacoustics(cfg)
                } catch {
                    self.lastBannerMessage = "Could not sync psychoacoustics"
                }
                if self.pendingPsychoRequest != nil {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
        }
    }

    public func updateConvolverParams(enabled: Bool, wetPct: Int, gainDbX10: Int) {
        guard !otaPhase.isRunning else { return }
        convolver.enabled = enabled
        convolver.wetPct = min(max(wetPct, 0), 100)
        convolver.gainDbX10 = min(max(gainDbX10, -120), 60)
        pendingConvolverRequest = (self.convolver.enabled, self.convolver.wetPct, self.convolver.gainDbX10)
        guard convolverConflationTask == nil else { return }
        convolverConflationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.convolverConflationTask = nil }
            while let req = self.pendingConvolverRequest {
                self.pendingConvolverRequest = nil
                do {
                    try await self.coreClient.setConvolverParams(
                        enabled: req.enabled,
                        wetPct: req.wetPct,
                        gainDbX10: req.gainDbX10
                    )
                } catch {
                    self.lastBannerMessage = "Could not update convolver"
                }
                if self.pendingConvolverRequest != nil {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
        }
    }

    public func uploadConvolverWav(_ data: Data, fileName: String) {
        guard !otaPhase.isRunning else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                var status = try await self.coreClient.uploadConvolverWav(data)
                status.loadedIrName = fileName
                self.convolver = status
                self.lastBannerMessage = "Loaded IR: \(fileName) (\(status.loadedTaps) taps)"
            } catch {
                self.lastBannerMessage = "Could not upload impulse response"
            }
        }
    }

    public func loadConvolverBuiltinPreset(_ preset: ConvolverBuiltinPreset) {
        guard !otaPhase.isRunning else { return }
        convolver.enabled = true
        convolver.loadedIrName = preset.title
        convolver.loadedTaps = preset.taps
        hapticTick += 1
        Task { [weak self] in
            guard let self else { return }
            do {
                let status = try await self.coreClient.loadConvolverBuiltinPreset(presetId: preset.rawValue)
                self.convolver = status
                self.lastBannerMessage = "Loaded preset: \(preset.title)"
            } catch {
                self.lastBannerMessage = "Could not load convolver preset"
            }
        }
    }

    public func clearConvolverIr() {
        guard !otaPhase.isRunning else { return }
        pendingConvolverRequest = nil
        let pendingTask = convolverConflationTask
        convolver.enabled = false
        convolver.loadedTaps = 0
        convolver.loadedIrName = nil
        Task { [weak self] in
            guard let self else { return }
            _ = await pendingTask?.value
            try? await self.coreClient.clearConvolverIr()
        }
    }

    public func updatePeripherals(_ next: PeripheralsSettings) {
        guard !otaPhase.isRunning else { return }
        let healed = next.healedForLedMode()
        peripherals = healed
        if firmwareFlavor == .phon {
            wearDetectionEnabled = healed.imuWearEnabled
        }
        pendingPeripherals = healed
        guard peripheralsConflationTask == nil else { return }
        peripheralsConflationTask = Task { [weak self] in
            defer { self?.peripheralsConflationTask = nil }
            while let self, let batch = self.pendingPeripherals {
                self.pendingPeripherals = nil
                do {
                    try await self.coreClient.setPeripherals(batch)
                } catch {
                    self.lastBannerMessage = "Could not update hardware controls"
                }
                try? await Task.sleep(nanoseconds: 90_000_000)
            }
        }
    }

    public func dismissCrashDump() {
        crashDump.dismissed = true
        if !crashDump.fingerprint.isEmpty {
            appDefaults.set(crashDump.fingerprint, forKey: Self.dismissedCrashFingerprintKey)
        }
    }

    public func checkSilentCrashDump() async {
        if var summary = await coreClient.readCrashDump(), summary.present {
            let dismissedFp = appDefaults.string(forKey: Self.dismissedCrashFingerprintKey)
            if !summary.fingerprint.isEmpty && dismissedFp == summary.fingerprint {
                summary.dismissed = true
            }
            crashDump = summary
        }
        if let peqHdr = await coreClient.fetchPeqStudioHeader() {
            let fetchedBands = await coreClient.fetchPeqStudioBands()
            var next = peqStudio
            let factoryComp = (peqHdr.flags & 0x08) != 0
            if factoryComp {
                next.enabledLayers.insert(.base)
            } else {
                next.enabledLayers.remove(.base)
            }

            let bandsAreAuthoritative: Bool
            let resolvedBands: [ProPeqBand]
            let bandsUnknown: Bool
            if let fetchedBands, !fetchedBands.isEmpty || peqHdr.activeBands == 0 {
                resolvedBands = fetchedBands.filter { $0.layer != .base }
                bandsAreAuthoritative = true
                bandsUnknown = false
            } else {
                // Older firmware or simulator without 0x14 ACT_GET_BANDS:
                // preserve locally cached bands from UserDefaults instead of wiping.
                resolvedBands = next.bands
                bandsAreAuthoritative = false
                bandsUnknown = peqHdr.activeBands > 0 && next.bands.isEmpty
            }

            if bandsAreAuthoritative {
                next.bands = resolvedBands
                for band in resolvedBands {
                    next.enabledLayers.insert(band.layer)
                }
                if let currentSelected = next.selectedBandId,
                   resolvedBands.contains(where: { $0.id == currentSelected }) {
                    next.selectedBandId = currentSelected
                } else {
                    next.selectedBandId = resolvedBands.first?.id
                }
                let autoEqCount = resolvedBands.filter { $0.layer == .autoEq }.count
                next.activeAutoEqName = autoEqCount > 0 ? (next.activeAutoEqName ?? "AutoEQ (\(autoEqCount))") : nil
                if !resolvedBands.contains(where: { $0.layer == .emulation }) {
                    next.activeEmulationName = nil
                }
            }

            if peqHdr.activeBands == 0 && (peqHdr.flags & 0x07) == 0 && peqHdr.preampDb == 0.0 {
                if bandsAreAuthoritative {
                    next.savedFlashBands = resolvedBands
                }
                next.ramDirty = false
                next.recomputePreamp()
            } else {
                let bypass = (peqHdr.flags & 0x01) != 0
                let autoPre = (peqHdr.flags & 0x02) != 0
                let dirty = (peqHdr.flags & 0x04) != 0
                if bandsAreAuthoritative && !dirty {
                    next.savedFlashBands = resolvedBands
                }
                next.globalBypass = bypass
                next.autoPreampEnabled = autoPre
                next.ramDirty = dirty
                if !autoPre {
                    next.manualPreampDb = min(max(peqHdr.preampDb, -24.0), 0.0)
                }
                next.effectivePreampDb = bypass ? 0.0 : min(max(peqHdr.preampDb, -24.0), 6.0)
                if autoPre && !bandsUnknown {
                    next.recomputePreamp()
                }
            }
            setPeqStudioForActiveDevice(next)
        }
        let (psy, conv, per) = await coreClient.fetchWave2State()
        if let psy { psychoacoustics = psy }
        if let conv { convolver = conv }
        if let per {
            peripherals = per
            if firmwareFlavor == .phon {
                wearDetectionEnabled = per.imuWearEnabled
            }
        }
        let (mp, pp, fm) = await coreClient.fetchWave3State()
        if let mp { multipointSettings = mp }
        if let pp { pairingProtoSettings = pp }
        if let fm { findMySettings = fm }
    }

    // MARK: - Wave 3 Ecosystem Actions (D1 Multipoint, D2 Fast/Swift Pair, D3 Find-My)

    public func setPhonMultipointConfig(enabled: Bool, policy: MultipointPolicy) {
        guard !otaPhase.isRunning else { return }
        multipointSettings.enabled = enabled
        multipointSettings.policy = policy
        Task { [weak self] in
            guard let self else { return }
            do {
                self.multipointSettings = try await self.coreClient.setMultipointConfig(enabled: enabled, policy: policy)
            } catch {
                self.lastBannerMessage = "Could not update Multipoint"
            }
        }
    }

    public func switchPhonMultipointActive(slot: Int) {
        guard !otaPhase.isRunning else { return }
        multipointSettings.activeSlot = slot
        multipointSettings.hosts = multipointSettings.hosts.map { h in
            var copy = h
            copy.activeAudioSource = (h.id == slot)
            return copy
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                self.multipointSettings = try await self.coreClient.switchMultipointActive(slot: slot)
            } catch {
                self.lastBannerMessage = "Could not switch active source"
            }
        }
    }

    public func disconnectPhonMultipointHost(slot: Int) {
        guard !otaPhase.isRunning else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                self.multipointSettings = try await self.coreClient.disconnectMultipointHost(slot: slot)
            } catch {
                self.lastBannerMessage = "Could not disconnect device"
            }
        }
    }

    public func updatePairingProtoSettings(_ next: PairingProtoSettings) {
        guard !otaPhase.isRunning else { return }
        var optimistic = next
        optimistic.fastPairKeyLoaded = pairingProtoSettings.fastPairKeyLoaded
        pairingProtoSettings = optimistic
        Task { [weak self] in
            guard let self else { return }
            do {
                self.pairingProtoSettings = try await self.coreClient.setPairingProtoConfig(next)
            } catch {
                self.lastBannerMessage = "Could not update pairing protocol"
            }
        }
    }

    public func setFastPairAntiSpoofingKey(_ key: Data?) {
        guard !otaPhase.isRunning else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                self.pairingProtoSettings = try await self.coreClient.setFastPairKey(key)
                self.lastBannerMessage = self.pairingProtoSettings.fastPairKeyLoaded
                    ? "Fast Pair key stored (write-only)"
                    : "Fast Pair key cleared"
            } catch {
                self.lastBannerMessage = "Could not update Fast Pair key"
            }
        }
    }

    public func setFindMySiren(active: Bool, volumePct: Int? = nil, timeoutSec: Int = 60) {
        guard !otaPhase.isRunning else { return }
        let vol = min(max(volumePct ?? findMySettings.sirenVolumePct, 10), 100)
        findMySettings.sirenActive = active
        findMySettings.sirenVolumePct = vol
        findMySettings.sirenRemainingSec = active ? timeoutSec : 0
        Task { [weak self] in
            guard let self else { return }
            do {
                self.findMySettings = try await self.coreClient.setFindMySiren(
                    active: active,
                    volumePct: vol,
                    timeoutSec: timeoutSec
                )
            } catch {
                self.lastBannerMessage = "Could not update locator siren"
            }
        }
    }

    public func updateFindMyBeaconSettings(_ next: FindMySettings) {
        guard !otaPhase.isRunning else { return }
        var optimistic = next
        optimistic.appleKeyLoaded = findMySettings.appleKeyLoaded
        optimistic.googleKeyLoaded = findMySettings.googleKeyLoaded
        findMySettings = optimistic
        Task { [weak self] in
            guard let self else { return }
            do {
                self.findMySettings = try await self.coreClient.setFindMyBeaconConfig(next)
            } catch {
                self.lastBannerMessage = "Could not update offline beacons"
            }
        }
    }

    public func setFindMyBeaconKey(network: FindMyNetwork, key: Data?) {
        guard !otaPhase.isRunning else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                self.findMySettings = try await self.coreClient.setFindMyBeaconKey(network: network, key: key)
                let loaded = (network == .appleHaystack) ? self.findMySettings.appleKeyLoaded : self.findMySettings.googleKeyLoaded
                self.lastBannerMessage = "\(network.title) key " + (loaded ? "stored (write-only)" : "cleared")
            } catch {
                self.lastBannerMessage = "Could not update beacon key"
            }
        }
    }

    // MARK: - Phon Recovery, Maintenance & GitHub Releases Auto-OTA

    public func switchPhonBank(to targetBank: UInt8) async {
        guard !otaPhase.isRunning, firmwareFlavor == .phon else { return }
        hapticTick &+= 1
        do {
            try await coreClient.switchPhonBank(to: targetBank)
            lastBannerMessage = "Switching to Bank \(targetBank). Headphones will restart."
            if let synced = try? await coreClient.refreshAllState() {
                applySnapshot(synced)
            }
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func rebootPhonToMaskromDfu() async {
        guard !otaPhase.isRunning, firmwareFlavor == .phon else { return }
        hapticTick &+= 1
        do {
            try await coreClient.rebootPhonToMaskromDfu()
            lastBannerMessage = "Headphones are restarting into USB DFU recovery mode."
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
        }
    }

    public func fetchDeviceLogs() async throws -> [DeviceLogEntry] {
        try await loadDeviceLogs()
    }

    @discardableResult
    public func loadDeviceLogs(now: Date = Date()) async throws -> [DeviceLogEntry] {
        guard firmwareFlavor == .phon else {
            deviceLogs = []
            return []
        }
        let rawEntries = try await coreClient.fetchDeviceLogs()
        let resolved = resolveAndPersistDeviceLogs(rawEntries, now: now)
        deviceLogs = resolved
        return resolved
    }

    private func resolveAndPersistDeviceLogs(_ entries: [DeviceLogEntry], now: Date) -> [DeviceLogEntry] {
        var persisted = loadPersistedCrashTimestamps()
        let nowEpoch = now.timeIntervalSince1970
        var didMutate = false

        var resolved: [DeviceLogEntry] = []
        resolved.reserveCapacity(entries.count)

        for var entry in entries {
            if entry.category == .crash {
                let fp = entry.resolvedCrashFingerprint
                let seenEpoch: TimeInterval
                if let existing = persisted[fp] {
                    seenEpoch = existing
                } else {
                    seenEpoch = nowEpoch
                    persisted[fp] = nowEpoch
                    didMutate = true
                }
                let seenDate = Date(timeIntervalSince1970: seenEpoch)
                entry.firstSeenAt = seenDate
                entry.capturedAt = seenDate
            } else {
                entry.firstSeenAt = nil
            }
            resolved.append(entry)
        }

        if persisted.count > Self.maxPersistedCrashTimestamps {
            let pruned = persisted
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value {
                        return lhs.value > rhs.value
                    }
                    return lhs.key < rhs.key
                }
                .prefix(Self.maxPersistedCrashTimestamps)
            persisted = Dictionary(uniqueKeysWithValues: pruned.map { ($0.key, $0.value) })
            didMutate = true
        }

        if didMutate {
            appDefaults.set(persisted, forKey: Self.crashFirstSeenTimestampsKey)
        }

        return resolved.sorted { lhs, rhs in
            let lhsDate = lhs.firstSeenAt ?? lhs.capturedAt
            let rhsDate = rhs.firstSeenAt ?? rhs.capturedAt
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            let lhsSlot = lhs.slotIndex ?? Int.max
            let rhsSlot = rhs.slotIndex ?? Int.max
            if lhsSlot != rhsSlot {
                return lhsSlot > rhsSlot
            }
            return lhs.id < rhs.id
        }
    }

    private func loadPersistedCrashTimestamps() -> [String: TimeInterval] {
        guard let raw = appDefaults.dictionary(forKey: Self.crashFirstSeenTimestampsKey) else {
            return [:]
        }
        var result: [String: TimeInterval] = [:]
        result.reserveCapacity(raw.count)
        for (key, value) in raw {
            if let ts = value as? TimeInterval {
                result[key] = ts
            } else if let num = value as? NSNumber {
                result[key] = num.doubleValue
            }
        }
        return result
    }

    public var shouldShowUpdateBanner: Bool {
        guard let summary = availableUpdates, summary.hasAnyUpdate, !isUpdateBannerDismissed else {
            return false
        }
        return !releaseUpdater.isUpdateSkipped(summary)
    }

    public var connectedPhonBoardSlug: String? {
        guard firmwareFlavor == .phon, connectionState == .connected else { return nil }
        let modelId: UInt16?
        if let caps = phonCapabilities, !caps.synthesizedFallback {
            modelId = caps.modelId
        } else {
            modelId = activeDevice?.modelId
        }
        let modelName: String?
        if let biName = phonBuildInfo?.modelName, !biName.isEmpty {
            modelName = biName
        } else if !identity.modelDisplayName.isEmpty, identity.modelDisplayName != "Phon Device" {
            modelName = identity.modelDisplayName
        } else if let devName = activeDevice?.name, !devName.isEmpty, devName != "Phon Device" {
            modelName = devName
        } else {
            modelName = nil
        }
        return GitHubReleaseUpdater.resolvePhonOtaBoardSlug(modelId: modelId, modelName: modelName)
    }

    public func checkForUpdates(manual: Bool = false) async {
        if isCheckingUpdates { return }
        if !manual && !releaseUpdater.shouldRunAutomaticCheck() {
            return
        }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }
        let currentAppVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.2"
        let isPhon = firmwareFlavor == .phon && connectionState == .connected
        let boardSlug = connectedPhonBoardSlug
        do {
            let summary = try await releaseUpdater.checkForUpdates(
                currentAppVersion: currentAppVersion,
                isPhonConnected: isPhon,
                boardSlug: boardSlug,
                currentFirmwareBuildInfo: isPhon ? phonBuildInfo : nil,
                currentFirmwareVersionString: isPhon ? identity.firmwareVersion : nil,
                manual: manual
            )
            if let summary {
                availableUpdates = summary
                if summary.hasAnyUpdate && !releaseUpdater.isUpdateSkipped(summary) {
                    isUpdateBannerDismissed = false
                }
            }
        } catch {
            if manual {
                lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
            }
        }
    }

    public func skipAvailableUpdates() {
        if let summary = availableUpdates {
            releaseUpdater.markSkipped(
                appTag: summary.appRelease?.tagName,
                firmwareTag: summary.firmwareRelease?.tagName
            )
        }
        isUpdateBannerDismissed = true
    }

    public func dismissUpdateBannerForSession() {
        isUpdateBannerDismissed = true
    }

    @discardableResult
    public func downloadAndInstallLatestFirmwareUpdate() async -> Bool {
        guard let fwRelease = availableUpdates?.firmwareRelease else { return false }
        guard !otaPhase.isRunning, !isDownloadingFirmwareUpdate else { return false }
        guard battery.meetsOtaSafetyThreshold else {
            lastBannerMessage = "Charge your headphones to at least 50% before updating."
            return false
        }
        isDownloadingFirmwareUpdate = true
        defer { isDownloadingFirmwareUpdate = false }
        do {
            let verified = try await releaseUpdater.downloadAndVerifyFirmware(
                from: fwRelease,
                boardSlug: connectedPhonBoardSlug
            )
            inspectUfwData(verified.data, fileName: verified.fileName)
            guard ufwReport?.isValid == true else {
                lastBannerMessage = ufwReport?.summaryMessage ?? "Downloaded firmware failed package validation."
                return false
            }
            await startOtaUpdate()
            return otaPhase == .completed
        } catch {
            lastBannerMessage = PiiRedactor.redact(error.localizedDescription)
            return false
        }
    }

    private func prepareProPeqCache(forDeviceId deviceId: String) {
        cancelAutoSaveProPeq()
        let cached = perDeviceStudioCache[deviceId]
            ?? loadPersistedPeqStudio(deviceId: deviceId)
            ?? PeqStudioState.makeDefault()
        peqStudio = cached
    }

    private func setPeqStudioForActiveDevice(_ next: PeqStudioState) {
        peqStudio = next
        guard let devId = activeDevice?.id, !devId.isEmpty else { return }
        perDeviceStudioCache[devId] = next
        persistPeqStudio(deviceId: devId, state: next)
    }

    private func persistPeqStudio(deviceId: String, state: PeqStudioState) {
        let payload = PersistedPeqStudioSnapshot(
            bands: state.bands,
            enabledLayers: Array(state.enabledLayers),
            activeEditLayer: state.activeEditLayer,
            autoPreampEnabled: state.autoPreampEnabled,
            manualPreampDb: state.manualPreampDb,
            activeAutoEqName: state.activeAutoEqName,
            activeEmulationName: state.activeEmulationName
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        proEqDefaults.set(data, forKey: "peq_\(deviceId)")
    }

    private func loadPersistedPeqStudio(deviceId: String) -> PeqStudioState? {
        guard let data = proEqDefaults.data(forKey: "peq_\(deviceId)"),
              let decoded = try? JSONDecoder().decode(PersistedPeqStudioSnapshot.self, from: data) else {
            return nil
        }
        let layers = decoded.enabledLayers.isEmpty
            ? Set(PeqLayerKind.allCases)
            : Set(decoded.enabledLayers)
        return PeqStudioState(
            bands: decoded.bands,
            savedFlashBands: decoded.bands,
            enabledLayers: layers,
            activeEditLayer: decoded.activeEditLayer,
            autoPreampEnabled: decoded.autoPreampEnabled,
            manualPreampDb: decoded.manualPreampDb,
            activeAutoEqName: decoded.activeAutoEqName,
            activeEmulationName: decoded.activeEmulationName,
            ramDirty: false
        )
    }

    private func cancelAutoSaveProPeq() {
        autoSaveProPeqTask?.cancel()
        autoSaveProPeqTask = nil
    }

    private func scheduleAutoSaveProPeqToFlash() {
        cancelAutoSaveProPeq()
        autoSaveProPeqTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.autoSaveDelay)
            guard !Task.isCancelled else { return }
            if self.connectionState == .connected,
               self.firmwareFlavor == .phon,
               self.peqStudio.ramDirty,
               !self.otaPhase.isRunning {
                self.saveProPeqToFlash(silent: true)
            }
        }
    }

    /// Latest-Wins conflated PEQ transmitter (~28 ms pacing):
    /// 50 rapid 60/120 fps drag ticks overwrite 1 pending slot and collapse into <= 2 BLE transactions.
    private func scheduleProPeqSync(persistFlash: Bool) {
        guard !otaPhase.isRunning else { return }
        setPeqStudioForActiveDevice(peqStudio)
        if !persistFlash && peqStudio.ramDirty {
            scheduleAutoSaveProPeqToFlash()
        }
        pendingProPeqRevert = false
        let mergedPersist = (pendingProPeqRequest?.persistFlash ?? false) || persistFlash
        let txBands = peqStudio.txBands
        let soloIndex = peqStudio.soloBandId.flatMap { soloId in
            txBands.firstIndex(where: { $0.id == soloId })
        }
        pendingProPeqRequest = PendingProPeqRequest(
            bands: txBands,
            preampDb: peqStudio.effectivePreampDb,
            globalBypass: peqStudio.globalBypass,
            autoPreamp: peqStudio.autoPreampEnabled,
            soloActive: soloIndex != nil,
            soloSlot: UInt8(soloIndex ?? 0),
            persistFlash: mergedPersist
        )
        ensureProPeqWorker()
    }

    private func ensureProPeqWorker() {
        guard proPeqConflationTask == nil else { return }
        isSyncingStudio = true
        proPeqConflationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.proPeqConflationTask = nil
                self.isSyncingStudio = false
            }
            while self.pendingProPeqRevert || self.pendingProPeqRequest != nil {
                if self.pendingProPeqRevert {
                    self.pendingProPeqRevert = false
                    self.pendingProPeqRequest = nil
                    do {
                        try await self.coreClient.revertProPeqStudio()
                        await self.checkSilentCrashDump()
                    } catch {
                        self.lastBannerMessage = "Could not revert PEQ profile"
                    }
                    continue
                }
                if let req = self.pendingProPeqRequest {
                    self.pendingProPeqRequest = nil
                    do {
                        try await self.coreClient.applyProPeqDelta(
                            bands: req.bands,
                            preampDb: req.preampDb,
                            globalBypass: req.globalBypass,
                            autoPreamp: req.autoPreamp,
                            soloActive: req.soloActive,
                            soloSlot: req.soloSlot,
                            persistFlash: req.persistFlash
                        )
                        self.proPeqTxCount &+= 1
                    } catch {
                        self.lastBannerMessage = "Could not sync PEQ to device"
                    }
                    if self.pendingProPeqRequest != nil && !self.pendingProPeqRevert {
                        try? await Task.sleep(for: .milliseconds(28))
                    }
                }
            }
        }
    }
}

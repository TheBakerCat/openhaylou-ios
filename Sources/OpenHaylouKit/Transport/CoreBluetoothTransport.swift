// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import CPhon
#if canImport(CoreBluetooth)
@preconcurrency import CoreBluetooth
#endif

/// Native Apple `CoreBluetooth` scanner and GATT transport adapter (`CBCentralManager` / `CBPeripheral`).
/// - Parses Haylou BLE manufacturer advertisements (`0x534C`, `pType == 0x01`, `pId` lookup) and ranks by RSSI.
/// - Bridges GATT write/notify characteristics (`AE00`/`AE01`/`AE02` and `FD3D`) as a raw byte stream into `CPhon` (`libphon`).
/// - Strictly redacts identifiers (`XX:XX:XX:XX:XX:XX`).
public final class CoreBluetoothTransport: NSObject, OpenHaylouPlatformTransport, @unchecked Sendable {
    public enum PassiveWakeOutcome: Sendable, Equatable {
        case ready
        case transientFailure
        case unavailable
    }

    public let kind: ConnectionTransportKind = .coreBluetooth

    private let lock = NSLock()
    private var inboundHandler: (@Sendable (Data) -> Void)?
    private var stateHandler: (@Sendable (ConnectionState, String?) -> Void)?
    private var discoveryHandler: (@Sendable ([DiscoveredHaylouDevice]) -> Void)?
    private var adapterStateHandler: (@Sendable (Bool) -> Void)?
    private var _isAdapterPoweredOn: Bool = false
    private let modelResolver: @Sendable (UInt8) -> (name: String, formFactor: DeviceFormFactor)

    #if canImport(CoreBluetooth)
    private let cbQueue = DispatchQueue(label: "org.openhaylou.ios.corebluetooth", qos: .userInitiated)
    private var centralManager: CBCentralManager?
    private var peripheralsById: [String: CBPeripheral] = [:]
    private var discoveredById: [String: DiscoveredHaylouDevice] = [:]
    private var activePeripheral: CBPeripheral?
    private var activeFlavor: FirmwareFlavor = .stockHaylou
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var phonCmdCharacteristic: CBCharacteristic?
    private var phonTelemetryCharacteristic: CBCharacteristic?
    private var phonOtaCharacteristic: CBCharacteristic?
    private var phonPendingNotifyChars: Set<String> = []
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var connectTimeoutItem: DispatchWorkItem?
    private var passiveWakePeripheral: CBPeripheral?
    private var passiveWakeContinuation: CheckedContinuation<PassiveWakeOutcome, Never>?
    private var passiveWakeToken: UUID?
    private var pendingServiceDiscoveryCount: Int = 0
    private var pendingScan = false
    private var pendingScanBackgroundPhonOnly = false
    private let phonServiceCBUUID = CBUUID(string: HaylouTransportConstants.phonServiceUUID)
    private let phonCmdCBUUID = CBUUID(string: HaylouTransportConstants.phonCommandUUID)
    private let phonTelemetryCBUUID = CBUUID(string: HaylouTransportConstants.phonTelemetryUUID)
    private let phonOtaCBUUID = CBUUID(string: HaylouTransportConstants.phonOtaUUID)
    private let stockBleServiceCBUUIDs: [CBUUID] = [
        CBUUID(string: HaylouTransportConstants.jieliBleServiceUUID),
        CBUUID(string: HaylouTransportConstants.vendorBleControlServiceUUID),
        CBUUID(string: HaylouTransportConstants.haylouControlServiceUUID),
        CBUUID(string: HaylouTransportConstants.t021FallbackServiceUUID),
        CBUUID(string: "C010"),
        CBUUID(string: PHON_UUID_LEGACY_BLE_SERVICE)
    ]
    #endif

    public init(
        modelResolver: @escaping @Sendable (UInt8) -> (name: String, formFactor: DeviceFormFactor)
    ) {
        self.modelResolver = modelResolver
        super.init()
    }

    public func setInboundHandler(_ handler: (@Sendable (Data) -> Void)?) {
        lock.lock()
        inboundHandler = handler
        lock.unlock()
    }

    public func setStateHandler(_ handler: (@Sendable (ConnectionState, String?) -> Void)?) {
        lock.lock()
        stateHandler = handler
        lock.unlock()
    }

    public func setDiscoveryHandler(_ handler: (@Sendable ([DiscoveredHaylouDevice]) -> Void)?) {
        lock.lock()
        discoveryHandler = handler
        lock.unlock()
    }

    public func setAdapterStateHandler(_ handler: (@Sendable (Bool) -> Void)?) {
        lock.lock()
        adapterStateHandler = handler
        lock.unlock()
    }

    public var isAdapterPoweredOn: Bool {
        lock.lock()
        let val = _isAdapterPoweredOn
        lock.unlock()
        return val
    }

    public func startScanning() {
        startScanning(backgroundPhonOnly: false)
    }

    public func startScanning(backgroundPhonOnly: Bool) {
        #if canImport(CoreBluetooth)
        cbQueue.async { [weak self] in
            guard let self else { return }
            self.ensureCentralInitialized()
            guard let central = self.centralManager else { return }
            self.pendingScanBackgroundPhonOnly = backgroundPhonOnly
            if central.state == .poweredOn {
                self.pendingScan = false
                self.emitState(.scanning, nil)
                self.collectConnectedPeripherals(central)
                let services: [CBUUID]? = backgroundPhonOnly ? [self.phonServiceCBUUID] : nil
                let opts: [String: Any]? = backgroundPhonOnly
                    ? nil
                    : [CBCentralManagerScanOptionAllowDuplicatesKey: true]
                central.scanForPeripherals(
                    withServices: services,
                    options: opts
                )
            } else {
                self.pendingScan = true
            }
        }
        #endif
    }

    public func retrieveKnownAndConnectedPeripherals(
        savedDeviceId: String?,
        savedDisplayName: String?,
        savedFlavor: FirmwareFlavor?
    ) {
        #if canImport(CoreBluetooth)
        cbQueue.async { [weak self] in
            guard let self else { return }
            self.ensureCentralInitialized()
            guard let central = self.centralManager, central.state == .poweredOn else { return }
            self.collectConnectedPeripherals(
                central,
                savedDeviceId: savedDeviceId,
                savedDisplayName: savedDisplayName,
                savedFlavor: savedFlavor
            )
        }
        #endif
    }

    public func stopScanning() {
        #if canImport(CoreBluetooth)
        cbQueue.async { [weak self] in
            guard let self else { return }
            self.pendingScan = false
            self.centralManager?.stopScan()
        }
        #endif
    }

    public func connect(deviceId: String) async throws {
        try await connect(deviceId: deviceId, timeoutSeconds: 10.0)
    }

    public func connect(deviceId: String, timeoutSeconds: TimeInterval?) async throws {
        #if canImport(CoreBluetooth)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            cbQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: OpenHaylouTransportError.notConnected)
                    return
                }
                self.ensureCentralInitialized()
                guard let central = self.centralManager else {
                    continuation.resume(throwing: OpenHaylouTransportError.bluetoothUnavailable("Central unavailable"))
                    return
                }
                guard central.state == .poweredOn else {
                    if central.state == .unauthorized {
                        continuation.resume(throwing: OpenHaylouTransportError.bluetoothUnauthorized)
                    } else {
                        continuation.resume(throwing: OpenHaylouTransportError.bluetoothUnavailable("Bluetooth off"))
                    }
                    return
                }
                let resolvedPeripheral: CBPeripheral? = self.peripheralsById[deviceId] ?? {
                    guard let uuid = UUID(uuidString: deviceId) else { return nil }
                    return central.retrievePeripherals(withIdentifiers: [uuid]).first
                }()
                guard let peripheral = resolvedPeripheral else {
                    continuation.resume(throwing: OpenHaylouTransportError.deviceNotFound(deviceId))
                    return
                }
                self.peripheralsById[deviceId] = peripheral
                if timeoutSeconds != nil {
                    central.stopScan()
                }
                if let oldPassive = self.passiveWakePeripheral, oldPassive.identifier != peripheral.identifier {
                    central.cancelPeripheralConnection(oldPassive)
                }
                self.passiveWakePeripheral = nil
                self.passiveWakeToken = nil
                if let passiveCont = self.passiveWakeContinuation {
                    self.passiveWakeContinuation = nil
                    passiveCont.resume(returning: .transientFailure)
                }
                self.connectTimeoutItem?.cancel()
                self.connectTimeoutItem = nil
                self.connectContinuation?.resume(throwing: CancellationError())
                self.connectContinuation = continuation
                self.activeFlavor = self.discoveredById[deviceId]?.firmwareFlavor ?? .stockHaylou
                self.writeCharacteristic = nil
                self.notifyCharacteristic = nil
                self.phonCmdCharacteristic = nil
                self.phonTelemetryCharacteristic = nil
                self.phonOtaCharacteristic = nil
                self.phonPendingNotifyChars.removeAll()
                self.pendingServiceDiscoveryCount = 0
                self.activePeripheral = peripheral
                peripheral.delegate = self
                self.emitState(.connecting, nil)

                if let timeoutSeconds {
                    let timeoutWork = DispatchWorkItem { [weak self] in
                        guard let self, let cont = self.connectContinuation else { return }
                        self.connectContinuation = nil
                        if let active = self.activePeripheral {
                            self.centralManager?.cancelPeripheralConnection(active)
                        }
                        let err = OpenHaylouTransportError.sessionOpenFailed("Connection timed out")
                        self.emitState(.failed, err.localizedDescription)
                        cont.resume(throwing: err)
                    }
                    self.connectTimeoutItem = timeoutWork
                    self.cbQueue.asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutWork)
                }

                if peripheral.state == .connected {
                    self.centralManager(central, didConnect: peripheral)
                } else {
                    central.connect(peripheral, options: nil)
                }
            }
        }
        #else
        throw OpenHaylouTransportError.unsupportedPlatform("CoreBluetooth is not available on this host")
        #endif
    }

    public func disconnect() async {
        #if canImport(CoreBluetooth)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            cbQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                self.connectTimeoutItem?.cancel()
                self.connectTimeoutItem = nil
                if let passiveCont = self.passiveWakeContinuation {
                    self.passiveWakeContinuation = nil
                    passiveCont.resume(returning: .transientFailure)
                }
                if let passiveP = self.passiveWakePeripheral, let central = self.centralManager {
                    central.cancelPeripheralConnection(passiveP)
                }
                self.passiveWakePeripheral = nil
                self.passiveWakeToken = nil
                if let cont = self.connectContinuation {
                    self.connectContinuation = nil
                    cont.resume(throwing: CancellationError())
                }
                if let peripheral = self.activePeripheral, let central = self.centralManager {
                    central.cancelPeripheralConnection(peripheral)
                }
                self.activePeripheral = nil
                self.activeFlavor = .stockHaylou
                self.writeCharacteristic = nil
                self.notifyCharacteristic = nil
                self.phonCmdCharacteristic = nil
                self.phonTelemetryCharacteristic = nil
                self.phonOtaCharacteristic = nil
                self.phonPendingNotifyChars.removeAll()
                self.pendingServiceDiscoveryCount = 0
                self.emitState(.disconnected, nil)
                continuation.resume()
            }
        }
        #endif
    }

    public func write(_ bytes: Data) throws {
        try write(bytes, channel: UInt8(PHON_CHANNEL_OPENHAYLOU_RFCOMM.rawValue))
    }

    public func write(_ bytes: Data, channel: UInt8) throws {
        #if canImport(CoreBluetooth)
        var writeError: OpenHaylouTransportError?
        var needsResetPacing = false
        cbQueue.sync {
            guard let peripheral = self.activePeripheral else {
                writeError = .notConnected
                return
            }
            if channel == UInt8(PHON_CHANNEL_PHON_GATT.rawValue) {
                guard let characteristic = self.phonCmdCharacteristic else {
                    writeError = .characteristicMissing
                    return
                }
                peripheral.writeValue(bytes, for: characteristic, type: .withResponse)
                return
            }
            if channel == UInt8(PHON_CHANNEL_PHON_OTA.rawValue) {
                guard let characteristic = self.phonOtaCharacteristic else {
                    writeError = .characteristicMissing
                    return
                }
                peripheral.writeValue(bytes, for: characteristic, type: .withoutResponse)
                return
            }

            guard let characteristic = self.writeCharacteristic else {
                writeError = .characteristicMissing
                return
            }
            let writeType: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse)
                ? .withoutResponse
                : .withResponse
            let mtu = max(peripheral.maximumWriteValueLength(for: writeType), 20)
            var offset = 0
            while offset < bytes.count {
                let end = min(offset + mtu, bytes.count)
                let slice = bytes.subdata(in: offset..<end)
                peripheral.writeValue(slice, for: characteristic, type: writeType)
                offset = end
            }
            if bytes.count == 10
                && bytes[0] == 0xFE
                && bytes[1] == 0xDC
                && bytes[2] == 0xBA
                && bytes[3] == 0xC0
                && bytes[4] == 0x06 {
                needsResetPacing = true
            }
        }
        if needsResetPacing {
            Thread.sleep(forTimeInterval: 0.085)
        }
        if let writeError {
            throw writeError
        }
        #else
        throw OpenHaylouTransportError.unsupportedPlatform("CoreBluetooth is not available on this host")
        #endif
    }

    public func cancelPassiveWake(cancelConnection: Bool = true) {
        #if canImport(CoreBluetooth)
        cbQueue.async { [weak self] in
            guard let self else { return }
            self.passiveWakeToken = nil
            if let cont = self.passiveWakeContinuation {
                self.passiveWakeContinuation = nil
                cont.resume(returning: .transientFailure)
            }
            if let p = self.passiveWakePeripheral {
                self.passiveWakePeripheral = nil
                if cancelConnection, p.identifier != self.activePeripheral?.identifier {
                    self.centralManager?.cancelPeripheralConnection(p)
                }
            }
        }
        #endif
    }

    /// Waits for CoreBluetooth to connect a known peripheral in the background without emitting `.connecting`
    /// (keeping UI and discovery responsive in `.disconnected` until the headset actually wakes).
    public func awaitPeripheralWake(id deviceId: String) async -> PassiveWakeOutcome {
        #if canImport(CoreBluetooth)
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<PassiveWakeOutcome, Never>) in
                cbQueue.async { [weak self] in
                    guard let self else {
                        continuation.resume(returning: .unavailable)
                        return
                    }
                    if Task.isCancelled {
                        continuation.resume(returning: .transientFailure)
                        return
                    }
                    self.ensureCentralInitialized()
                    guard let central = self.centralManager, central.state == .poweredOn else {
                        continuation.resume(returning: .unavailable)
                        return
                    }
                    let resolvedPeripheral: CBPeripheral? = self.peripheralsById[deviceId] ?? {
                        guard let uuid = UUID(uuidString: deviceId) else { return nil }
                        return central.retrievePeripherals(withIdentifiers: [uuid]).first
                    }()
                    guard let peripheral = resolvedPeripheral else {
                        continuation.resume(returning: .unavailable)
                        return
                    }
                    self.peripheralsById[deviceId] = peripheral
                    if let prevCont = self.passiveWakeContinuation {
                        self.passiveWakeContinuation = nil
                        prevCont.resume(returning: .transientFailure)
                    }
                    if let prevP = self.passiveWakePeripheral, prevP.identifier != peripheral.identifier {
                        central.cancelPeripheralConnection(prevP)
                    }
                    if peripheral.state == .connected {
                        self.passiveWakePeripheral = peripheral
                        self.passiveWakeToken = nil
                        continuation.resume(returning: .ready)
                        return
                    }
                    self.passiveWakePeripheral = peripheral
                    self.passiveWakeToken = token
                    self.passiveWakeContinuation = continuation
                    peripheral.delegate = self
                    central.connect(peripheral, options: nil)
                }
            }
        } onCancel: { [weak self] in
            self?.cancelPassiveWake(cancelConnection: true)
        }
        #else
        return .unavailable
        #endif
    }

    public func readCachedCommandResponse() {
        #if canImport(CoreBluetooth)
        cbQueue.async { [weak self] in
            guard let self, let peripheral = self.activePeripheral, let cmd = self.phonCmdCharacteristic else { return }
            peripheral.readValue(for: cmd)
        }
        #endif
    }

    public func maxPhonAttWriteLimit() -> Int {
        #if canImport(CoreBluetooth)
        return cbQueue.sync {
            guard let peripheral = self.activePeripheral else { return 512 }
            let withoutRsp = peripheral.maximumWriteValueLength(for: .withoutResponse)
            let withRsp = peripheral.maximumWriteValueLength(for: .withResponse)
            return max(20, min(withoutRsp, withRsp))
        }
        #else
        return 512
        #endif
    }

    private func emitState(_ state: ConnectionState, _ detail: String?) {
        lock.lock()
        let cb = stateHandler
        lock.unlock()
        cb?(state, detail)
    }

    private func emitInbound(_ data: Data) {
        lock.lock()
        let cb = inboundHandler
        lock.unlock()
        cb?(data)
    }

    private func emitDiscovered(_ list: [DiscoveredHaylouDevice]) {
        lock.lock()
        let cb = discoveryHandler
        lock.unlock()
        cb?(list)
    }

    private func emitAdapterState(_ available: Bool) {
        lock.lock()
        _isAdapterPoweredOn = available
        let cb = adapterStateHandler
        lock.unlock()
        cb?(available)
    }

    #if canImport(CoreBluetooth)
    private func ensureCentralInitialized() {
        if centralManager == nil {
            centralManager = CBCentralManager(delegate: self, queue: cbQueue)
        }
    }

    private func clearActiveBluetoothSessionOnQueue() {
        connectTimeoutItem?.cancel()
        connectTimeoutItem = nil
        activePeripheral = nil
        activeFlavor = .stockHaylou
        writeCharacteristic = nil
        notifyCharacteristic = nil
        phonCmdCharacteristic = nil
        phonTelemetryCharacteristic = nil
        phonOtaCharacteristic = nil
        phonPendingNotifyChars.removeAll()
        pendingServiceDiscoveryCount = 0
    }

    private func registerConnectedStockPeripheral(
        _ peripheral: CBPeripheral,
        savedDeviceId: String?,
        savedDisplayName: String?,
        savedFlavor: FirmwareFlavor?
    ) -> Bool {
        let id = peripheral.identifier.uuidString
        guard discoveredById[id] == nil else { return false }
        let trimmedName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedPid = BleAdvertisementParser.matchKnownAdvertisedName(trimmedName)
        let isSavedMatch = (savedDeviceId == id)
        guard matchedPid != nil || isSavedMatch else { return false }

        peripheralsById[id] = peripheral
        let effectiveName: String
        if let trimmedName, !trimmedName.isEmpty {
            effectiveName = trimmedName
        } else if isSavedMatch, let savedDisplayName, !savedDisplayName.isEmpty {
            effectiveName = savedDisplayName
        } else {
            effectiveName = "Haylou Headphones"
        }
        let fallbackPid = matchedPid
            ?? BleAdvertisementParser.matchKnownAdvertisedName(effectiveName)
            ?? HaylouTransportConstants.s40ProductId
        let resolved = modelResolver(fallbackPid)
        let flavor: FirmwareFlavor = isSavedMatch ? (savedFlavor ?? .stockHaylou) : .stockHaylou
        var profile = phon_device_profile_t()
        let modelId: UInt16? = (phon_registry_find_by_pid(UInt16(fallbackPid), &profile) == Int32(PHON_OK.rawValue))
            ? profile.model_id
            : nil
        discoveredById[id] = DiscoveredHaylouDevice(
            id: id,
            name: effectiveName,
            pid: UInt16(fallbackPid),
            modelId: modelId,
            modelName: resolved.name,
            formFactor: resolved.formFactor,
            transportKind: .coreBluetooth,
            firmwareFlavor: flavor,
            rssi: -40,
            redactedAddress: PiiRedactor.redactedMac
        )
        return true
    }

    private func collectConnectedPeripherals(
        _ central: CBCentralManager,
        savedDeviceId: String? = nil,
        savedDisplayName: String? = nil,
        savedFlavor: FirmwareFlavor? = nil
    ) {
        var didChange = false
        let connectedPhon = central.retrieveConnectedPeripherals(withServices: [phonServiceCBUUID])
        for peripheral in connectedPhon {
            let id = peripheral.identifier.uuidString
            peripheralsById[id] = peripheral
            let parsed = BleAdvertisementParser.parsePhon(
                manufacturerPayload0x464F: [],
                hasPhonServiceUuid: true,
                localName: peripheral.name
            )
            let trimmedName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (trimmedName?.isEmpty == false) ? trimmedName! : "Phon Device"
            let parsedPid = parsed?.productId ?? 0
            let modelId = parsed?.matchedModelId ?? UInt16(PHON_MODEL_UNKNOWN.rawValue)
            let resolvedName: String
            let resolvedFormFactor: DeviceFormFactor
            if parsedPid != 0 {
                let resolved = modelResolver(parsedPid)
                resolvedName = resolved.name
                resolvedFormFactor = resolved.formFactor
            } else {
                resolvedName = name
                resolvedFormFactor = .headset
            }
            discoveredById[id] = DiscoveredHaylouDevice(
                id: id,
                name: name,
                pid: UInt16(parsedPid),
                modelId: modelId,
                modelName: resolvedName,
                formFactor: resolvedFormFactor,
                transportKind: .coreBluetooth,
                firmwareFlavor: .phon,
                phonBeacon: parsed?.phonBeacon ?? PhonBeaconMetadata(
                    modelId: modelId,
                    hasServiceUuid: true,
                    hasManufacturerBeacon: false
                ),
                rssi: -40,
                redactedAddress: PiiRedactor.redactedMac
            )
            didChange = true
        }

        let connectedStock = central.retrieveConnectedPeripherals(withServices: stockBleServiceCBUUIDs)
        for peripheral in connectedStock {
            if registerConnectedStockPeripheral(
                peripheral,
                savedDeviceId: savedDeviceId,
                savedDisplayName: savedDisplayName,
                savedFlavor: savedFlavor
            ) {
                didChange = true
            }
        }

        if let savedDeviceId, let uuid = UUID(uuidString: savedDeviceId) {
            let retrieved = central.retrievePeripherals(withIdentifiers: [uuid])
            for peripheral in retrieved {
                let id = peripheral.identifier.uuidString
                peripheralsById[id] = peripheral
                if peripheral.state == .connected,
                   registerConnectedStockPeripheral(
                       peripheral,
                       savedDeviceId: savedDeviceId,
                       savedDisplayName: savedDisplayName,
                       savedFlavor: savedFlavor
                   ) {
                    didChange = true
                }
            }
        }

        if didChange {
            emitSortedDiscovered()
        }
    }

    private func emitSortedDiscovered() {
        let sorted = discoveredById.values.sorted { lhs, rhs in
            if lhs.firmwareFlavor != rhs.firmwareFlavor {
                return lhs.firmwareFlavor == .phon
            }
            return (lhs.rssi ?? -120) > (rhs.rssi ?? -120)
        }
        emitDiscovered(sorted)
    }
    #endif
}

#if canImport(CoreBluetooth)
extension CoreBluetoothTransport: CBCentralManagerDelegate, CBPeripheralDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            emitAdapterState(true)
            if pendingScan {
                pendingScan = false
                let bgOnly = pendingScanBackgroundPhonOnly
                emitState(.scanning, nil)
                collectConnectedPeripherals(central)
                let services: [CBUUID]? = bgOnly ? [phonServiceCBUUID] : nil
                let opts: [String: Any]? = bgOnly
                    ? nil
                    : [CBCentralManagerScanOptionAllowDuplicatesKey: true]
                central.scanForPeripherals(
                    withServices: services,
                    options: opts
                )
            }
        case .unauthorized:
            clearActiveBluetoothSessionOnQueue()
            discoveredById.removeAll()
            peripheralsById.removeAll()
            emitDiscovered([])
            if let cont = passiveWakeContinuation {
                passiveWakeContinuation = nil
                passiveWakePeripheral = nil
                passiveWakeToken = nil
                cont.resume(returning: .unavailable)
            }
            if let cont = connectContinuation {
                connectContinuation = nil
                cont.resume(throwing: OpenHaylouTransportError.bluetoothUnauthorized)
            }
            emitAdapterState(false)
            emitState(.failed, OpenHaylouTransportError.bluetoothUnauthorized.localizedDescription)
        case .unsupported:
            clearActiveBluetoothSessionOnQueue()
            discoveredById.removeAll()
            peripheralsById.removeAll()
            emitDiscovered([])
            if let cont = passiveWakeContinuation {
                passiveWakeContinuation = nil
                passiveWakePeripheral = nil
                passiveWakeToken = nil
                cont.resume(returning: .unavailable)
            }
            let err = OpenHaylouTransportError.unsupportedPlatform("Bluetooth LE is not supported on this device.")
            if let cont = connectContinuation {
                connectContinuation = nil
                cont.resume(throwing: err)
            }
            emitAdapterState(false)
            emitState(.failed, err.localizedDescription)
        case .poweredOff, .resetting:
            let detail = central.state == .resetting ? "Bluetooth is resetting" : "Bluetooth is turned off"
            clearActiveBluetoothSessionOnQueue()
            discoveredById.removeAll()
            peripheralsById.removeAll()
            emitDiscovered([])
            if let cont = passiveWakeContinuation {
                passiveWakeContinuation = nil
                passiveWakePeripheral = nil
                passiveWakeToken = nil
                cont.resume(returning: .unavailable)
            }
            if let cont = connectContinuation {
                connectContinuation = nil
                cont.resume(throwing: OpenHaylouTransportError.bluetoothUnavailable(detail))
            }
            emitAdapterState(false)
            emitState(.disconnected, detail)
        default:
            break
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let localName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let advServices = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let overflowServices = (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let allServices = advServices + overflowServices

        guard let parsed = BleAdvertisementParser.parse(
            manufacturerData: mfgData,
            serviceUUIDStrings: allServices,
            localName: localName
        ) else {
            return
        }

        if parsed.firmwareFlavor == .phon {
            let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue
            if connectable == false {
                return
            }
        }

        let rssiValue = RSSI.intValue
        guard rssiValue != 127 else { return } // 127 = CoreBluetooth RSSI unavailable sentinel

        let id = peripheral.identifier.uuidString
        peripheralsById[id] = peripheral
        let trimmedLocal = localName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName: String
        let modelName: String
        let formFactor: DeviceFormFactor
        if parsed.firmwareFlavor == .phon, parsed.productId == 0 {
            let fallbackName = (trimmedLocal?.isEmpty == false) ? trimmedLocal! : "Phon Device"
            displayName = fallbackName
            modelName = fallbackName
            formFactor = .headset
        } else {
            let resolved = modelResolver(parsed.productId)
            displayName = (trimmedLocal?.isEmpty == false) ? trimmedLocal! : resolved.name
            modelName = resolved.name
            formFactor = resolved.formFactor
        }

        discoveredById[id] = DiscoveredHaylouDevice(
            id: id,
            name: displayName,
            pid: UInt16(parsed.productId),
            modelId: parsed.matchedModelId,
            modelName: modelName,
            formFactor: formFactor,
            transportKind: .coreBluetooth,
            firmwareFlavor: parsed.firmwareFlavor,
            phonBeacon: parsed.phonBeacon,
            rssi: rssiValue,
            redactedAddress: PiiRedactor.redactedMac
        )

        emitSortedDiscovered()
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if activePeripheral?.identifier != peripheral.identifier,
           passiveWakePeripheral?.identifier == peripheral.identifier {
            passiveWakeToken = nil
            if let cont = passiveWakeContinuation {
                passiveWakeContinuation = nil
                cont.resume(returning: .ready)
            }
            return
        }
        if activeFlavor == .phon {
            peripheral.discoverServices([phonServiceCBUUID])
            return
        }
        let targetServices = [
            phonServiceCBUUID,
            CBUUID(string: HaylouTransportConstants.jieliBleServiceUUID),
            CBUUID(string: HaylouTransportConstants.vendorBleControlServiceUUID),
            CBUUID(string: "C010"),
            CBUUID(string: PHON_UUID_LEGACY_BLE_SERVICE),
            CBUUID(string: HaylouTransportConstants.haylouControlServiceUUID)
        ]
        peripheral.discoverServices(targetServices)
    }

    public func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        if activePeripheral?.identifier != peripheral.identifier,
           passiveWakePeripheral?.identifier == peripheral.identifier {
            passiveWakePeripheral = nil
            passiveWakeToken = nil
            if let cont = passiveWakeContinuation {
                passiveWakeContinuation = nil
                cont.resume(returning: .transientFailure)
            }
            return
        }
        connectTimeoutItem?.cancel()
        connectTimeoutItem = nil
        let err = OpenHaylouTransportError.sessionOpenFailed(error?.localizedDescription ?? "Connect failed")
        emitState(.failed, err.localizedDescription)
        connectContinuation?.resume(throwing: err)
        connectContinuation = nil
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        if passiveWakePeripheral?.identifier == peripheral.identifier,
           activePeripheral?.identifier != peripheral.identifier {
            passiveWakePeripheral = nil
            passiveWakeToken = nil
            if let cont = passiveWakeContinuation {
                passiveWakeContinuation = nil
                cont.resume(returning: .transientFailure)
            }
            return
        }
        if activePeripheral?.identifier == peripheral.identifier {
            connectTimeoutItem?.cancel()
            connectTimeoutItem = nil
            activePeripheral = nil
            writeCharacteristic = nil
            notifyCharacteristic = nil
            phonCmdCharacteristic = nil
            phonTelemetryCharacteristic = nil
            phonOtaCharacteristic = nil
            phonPendingNotifyChars.removeAll()
            pendingServiceDiscoveryCount = 0
            if let cont = connectContinuation {
                connectContinuation = nil
                let err = OpenHaylouTransportError.sessionOpenFailed("Disconnected")
                emitState(.failed, err.localizedDescription)
                cont.resume(throwing: err)
            } else {
                emitState(.disconnected, error.map { PiiRedactor.redact($0.localizedDescription) })
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            connectTimeoutItem?.cancel()
            connectTimeoutItem = nil
            centralManager?.cancelPeripheralConnection(peripheral)
            let err = OpenHaylouTransportError.sessionOpenFailed(error.localizedDescription)
            emitState(.failed, err.localizedDescription)
            connectContinuation?.resume(throwing: err)
            connectContinuation = nil
            return
        }
        guard let services = peripheral.services, !services.isEmpty else {
            connectTimeoutItem?.cancel()
            connectTimeoutItem = nil
            centralManager?.cancelPeripheralConnection(peripheral)
            let err = OpenHaylouTransportError.characteristicMissing
            emitState(.failed, err.localizedDescription)
            connectContinuation?.resume(throwing: err)
            connectContinuation = nil
            return
        }
        pendingServiceDiscoveryCount = services.count
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        if pendingServiceDiscoveryCount > 0 {
            pendingServiceDiscoveryCount -= 1
        }
        if service.uuid == phonServiceCBUUID, let characteristics = service.characteristics {
            for char in characteristics {
                if char.uuid == phonCmdCBUUID {
                    phonCmdCharacteristic = char
                } else if char.uuid == phonTelemetryCBUUID {
                    phonTelemetryCharacteristic = char
                } else if char.uuid == phonOtaCBUUID {
                    phonOtaCharacteristic = char
                }
            }
            if let cmd = phonCmdCharacteristic {
                activeFlavor = .phon
                phonPendingNotifyChars.insert(cmd.uuid.uuidString.uppercased())
                if let telem = phonTelemetryCharacteristic {
                    phonPendingNotifyChars.insert(telem.uuid.uuidString.uppercased())
                }
                peripheral.setNotifyValue(true, for: cmd)
                return
            }
        }
        if phonCmdCharacteristic == nil, let characteristics = service.characteristics {
            for char in characteristics {
                let uuid = char.uuid.uuidString.uppercased()
                if uuid == HaylouTransportConstants.jieliBleWriteCharacteristicUUID
                    || char.properties.contains(.write)
                    || char.properties.contains(.writeWithoutResponse) {
                    if writeCharacteristic == nil || uuid == HaylouTransportConstants.jieliBleWriteCharacteristicUUID {
                        writeCharacteristic = char
                    }
                }
                if uuid == HaylouTransportConstants.jieliBleNotifyCharacteristicUUID
                    || char.properties.contains(.notify)
                    || char.properties.contains(.indicate) {
                    notifyCharacteristic = char
                    peripheral.setNotifyValue(true, for: char)
                }
            }
        }

        if pendingServiceDiscoveryCount == 0 && phonPendingNotifyChars.isEmpty {
            if writeCharacteristic != nil && phonCmdCharacteristic == nil, let cont = connectContinuation {
                connectTimeoutItem?.cancel()
                connectTimeoutItem = nil
                connectContinuation = nil
                emitState(.connected, nil)
                cont.resume()
            } else if writeCharacteristic == nil && phonCmdCharacteristic == nil, let cont = connectContinuation {
                connectTimeoutItem?.cancel()
                connectTimeoutItem = nil
                connectContinuation = nil
                centralManager?.cancelPeripheralConnection(peripheral)
                let err = OpenHaylouTransportError.characteristicMissing
                emitState(.failed, err.localizedDescription)
                cont.resume(throwing: err)
            }
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let key = characteristic.uuid.uuidString.uppercased()
        guard phonPendingNotifyChars.contains(key) else { return }
        if error != nil || !characteristic.isNotifying {
            if let cont = connectContinuation {
                connectTimeoutItem?.cancel()
                connectTimeoutItem = nil
                connectContinuation = nil
                centralManager?.cancelPeripheralConnection(peripheral)
                let err = OpenHaylouTransportError.characteristicMissing
                emitState(.failed, err.localizedDescription)
                cont.resume(throwing: err)
            }
            return
        }
        phonPendingNotifyChars.remove(key)
        if characteristic.uuid == phonCmdCBUUID, let telem = phonTelemetryCharacteristic, !telem.isNotifying {
            peripheral.setNotifyValue(true, for: telem)
            return
        }
        if phonPendingNotifyChars.isEmpty, let cont = connectContinuation {
            connectTimeoutItem?.cancel()
            connectTimeoutItem = nil
            connectContinuation = nil
            emitState(.connected, nil)
            cont.resume()
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, let value = characteristic.value, !value.isEmpty else { return }
        emitInbound(value)
    }
}
#endif

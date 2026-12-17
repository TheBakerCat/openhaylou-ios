// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
#if canImport(ExternalAccessory)
@preconcurrency import ExternalAccessory
#endif

/// Native iOS / iPadOS `ExternalAccessory` (`EAAccessoryManager` / `EASession`) Classic Bluetooth stream adapter.
/// Preserves discrete packet boundaries across outbound `write(_:)` calls so separate RCSP reset and authentication
/// packets are never coalesced before transmission.
public final class ExternalAccessoryTransport: NSObject, OpenHaylouPlatformTransport, @unchecked Sendable {
    public let kind: ConnectionTransportKind = .externalAccessory

    private let lock = NSLock()
    private var inboundHandler: (@Sendable (Data) -> Void)?
    private var stateHandler: (@Sendable (ConnectionState, String?) -> Void)?
    private var accessoriesChangedHandler: (@Sendable ([DiscoveredHaylouDevice]) -> Void)?
    private let modelResolver: @Sendable (String) -> (pid: UInt16, modelName: String, formFactor: DeviceFormFactor)

    #if canImport(ExternalAccessory)
    private let streamQueue = DispatchQueue(label: "org.openhaylou.ios.externalaccessory", qos: .userInitiated)
    private var activeSession: EASession?
    private var outboundPackets: [Data] = []
    #endif
    #if os(iOS) && canImport(ExternalAccessory)
    private var didConnectObserver: NSObjectProtocol?
    private var didDisconnectObserver: NSObjectProtocol?
    private var registeredLocalNotifications = false
    #endif

    public init(
        modelResolver: @escaping @Sendable (String) -> (pid: UInt16, modelName: String, formFactor: DeviceFormFactor)
    ) {
        self.modelResolver = modelResolver
        super.init()
    }

    deinit {
        #if os(iOS) && canImport(ExternalAccessory)
        if let obs = didConnectObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = didDisconnectObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if registeredLocalNotifications {
            EAAccessoryManager.shared().unregisterForLocalNotifications()
        }
        #endif
    }

    public static var isAvailableOnCurrentPlatform: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    public func connectedAccessories() -> [DiscoveredHaylouDevice] {
        #if os(iOS) && canImport(ExternalAccessory)
        let accessories = EAAccessoryManager.shared().connectedAccessories
        return accessories.compactMap { accessory in
            let matchedProtocol = accessory.protocolStrings.first { proto in
                HaylouTransportConstants.externalAccessoryProtocols.contains(proto)
                    || proto.lowercased().contains("haylou")
                    || proto.lowercased().contains("jieli")
                    || proto.lowercased().contains("liesheng")
            }
            let resolved = modelResolver(accessory.name)
            guard matchedProtocol != nil || resolved.pid != 0 else { return nil }
            return DiscoveredHaylouDevice(
                id: "ea-\(accessory.connectionID)",
                name: accessory.name.isEmpty ? resolved.modelName : accessory.name,
                pid: resolved.pid == 0 ? UInt16(HaylouTransportConstants.s40ProductId) : resolved.pid,
                modelName: resolved.modelName,
                formFactor: resolved.formFactor,
                transportKind: .externalAccessory,
                rssi: nil,
                redactedAddress: PiiRedactor.redactedMac
            )
        }
        #else
        return []
        #endif
    }

    public func setInboundHandler(_ handler: (@Sendable (Data) -> Void)?) {
        lock.withLock {
            inboundHandler = handler
        }
    }

    public func setStateHandler(_ handler: (@Sendable (ConnectionState, String?) -> Void)?) {
        lock.withLock {
            stateHandler = handler
        }
    }

    public func setAccessoriesChangedHandler(_ handler: (@Sendable ([DiscoveredHaylouDevice]) -> Void)?) {
        lock.withLock {
            accessoriesChangedHandler = handler
        }
    }

    public func startMonitoring() {
        #if os(iOS) && canImport(ExternalAccessory)
        let shouldRegister: Bool = lock.withLock {
            guard !registeredLocalNotifications else { return false }
            registeredLocalNotifications = true
            return true
        }
        guard shouldRegister else { return }
        EAAccessoryManager.shared().registerForLocalNotifications()
        didConnectObserver = NotificationCenter.default.addObserver(
            forName: .EAAccessoryDidConnect,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            let cb = self.lock.withLock { self.accessoriesChangedHandler }
            cb?(self.connectedAccessories())
        }
        didDisconnectObserver = NotificationCenter.default.addObserver(
            forName: .EAAccessoryDidDisconnect,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            if let disconnectedAccessory = notification.userInfo?[EAAccessoryKey] as? EAAccessory {
                let activeConnId = self.lock.withLock { self.activeSession?.accessory?.connectionID }
                if activeConnId == disconnectedAccessory.connectionID {
                    self.closeAccessorySessionSync()
                }
            }
            let cb = self.lock.withLock { self.accessoriesChangedHandler }
            cb?(self.connectedAccessories())
        }
        #endif
    }

    public func connect(deviceId: String) async throws {
        #if os(iOS) && canImport(ExternalAccessory)
        try openAccessorySessionSync(deviceId: deviceId)
        #else
        throw OpenHaylouTransportError.unsupportedPlatform(
            "ExternalAccessory requires iOS or iPadOS hardware"
        )
        #endif
    }

    public func disconnect() async {
        #if canImport(ExternalAccessory)
        closeAccessorySessionSync()
        #endif
    }

    public func write(_ bytes: Data) throws {
        #if canImport(ExternalAccessory)
        guard !bytes.isEmpty else { return }
        let hasSession: Bool = lock.withLock {
            guard activeSession?.outputStream != nil else { return false }
            outboundPackets.append(bytes)
            return true
        }
        guard hasSession else {
            throw OpenHaylouTransportError.notConnected
        }
        scheduleFlushOutbound()
        #else
        throw OpenHaylouTransportError.unsupportedPlatform("ExternalAccessory requires iOS or iPadOS")
        #endif
    }

    private func emitState(_ state: ConnectionState, _ detail: String?) {
        let cb = lock.withLock { stateHandler }
        cb?(state, detail)
    }

    private func emitInbound(_ data: Data) {
        let cb = lock.withLock { inboundHandler }
        cb?(data)
    }

    #if os(iOS) && canImport(ExternalAccessory)
    private func openAccessorySessionSync(deviceId: String) throws {
        let accessories = EAAccessoryManager.shared().connectedAccessories
        guard let accessory = accessories.first(where: { "ea-\($0.connectionID)" == deviceId }) else {
            throw OpenHaylouTransportError.deviceNotFound(deviceId)
        }
        let chosenProtocol = accessory.protocolStrings.first { proto in
            HaylouTransportConstants.externalAccessoryProtocols.contains(proto)
        } ?? accessory.protocolStrings.first

        guard let protocolString = chosenProtocol else {
            throw OpenHaylouTransportError.sessionOpenFailed("Accessory connection unavailable")
        }

        guard let session = EASession(accessory: accessory, forProtocol: protocolString) else {
            throw OpenHaylouTransportError.sessionOpenFailed("Bluetooth stream unavailable")
        }

        lock.withLock {
            activeSession = session
            outboundPackets.removeAll(keepingCapacity: false)
        }

        if let input = session.inputStream {
            input.delegate = self
            CFReadStreamSetDispatchQueue(input, streamQueue)
            input.open()
        }
        if let output = session.outputStream {
            output.delegate = self
            CFWriteStreamSetDispatchQueue(output, streamQueue)
            output.open()
        }
        emitState(.connected, nil)
    }
    #endif

    #if canImport(ExternalAccessory)
    private func closeAccessorySessionSync() {
        let session: EASession? = lock.withLock {
            let current = activeSession
            activeSession = nil
            outboundPackets.removeAll(keepingCapacity: false)
            return current
        }

        if let input = session?.inputStream {
            input.delegate = nil
            input.close()
        }
        if let output = session?.outputStream {
            output.delegate = nil
            output.close()
        }
        emitState(.disconnected, nil)
    }

    private func scheduleFlushOutbound() {
        streamQueue.async { [weak self] in
            self?.drainNextOutboundPacketSync()
        }
    }

    private func drainNextOutboundPacketSync() {
        var hasRemaining = false
        var interPacketDelay: TimeInterval = 0.015
        lock.withLock {
            guard let output = activeSession?.outputStream,
                  !outboundPackets.isEmpty,
                  output.hasSpaceAvailable else { return }

            // Write strictly one discrete packet per stream step so separate protocol frames never coalesce
            let packet = outboundPackets[0]
            let isAuthResetFrame = packet.count == 10
                && packet[0] == 0xFE
                && packet[1] == 0xDC
                && packet[2] == 0xBA
                && packet[3] == 0xC0
                && packet[4] == 0x06
            let count = packet.count
            let written = packet.withUnsafeBytes { rawBuf -> Int in
                guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return output.write(base, maxLength: count)
            }
            if written >= count {
                outboundPackets.removeFirst()
                if isAuthResetFrame {
                    // Guarantee >= 85 ms air gap after reset frame so trailing [0x00, rand_A] is never coalesced
                    interPacketDelay = 0.085
                }
            } else if written > 0 {
                outboundPackets[0] = packet.subdata(in: written..<count)
            }
            hasRemaining = !outboundPackets.isEmpty
        }

        if hasRemaining {
            streamQueue.asyncAfter(deadline: .now() + interPacketDelay) { [weak self] in
                self?.drainNextOutboundPacketSync()
            }
        }
    }
    #endif
}

#if canImport(ExternalAccessory)
extension ExternalAccessoryTransport: StreamDelegate {
    public func stream(_ aStream: Stream, handle eventCode: Stream.Event) {
        switch eventCode {
        case .hasBytesAvailable:
            guard let input = aStream as? InputStream else { return }
            var buffer = [UInt8](repeating: 0, count: 1024)
            var aggregated = Data()
            while input.hasBytesAvailable {
                let readCount = input.read(&buffer, maxLength: buffer.count)
                if readCount > 0 {
                    aggregated.append(buffer, count: readCount)
                } else {
                    break
                }
            }
            if !aggregated.isEmpty {
                emitInbound(aggregated)
            }
        case .hasSpaceAvailable:
            scheduleFlushOutbound()
        case .errorOccurred:
            emitState(.failed, aStream.streamError.map { PiiRedactor.redact($0.localizedDescription) })
        case .endEncountered:
            closeAccessorySessionSync()
        default:
            break
        }
    }
}
#endif

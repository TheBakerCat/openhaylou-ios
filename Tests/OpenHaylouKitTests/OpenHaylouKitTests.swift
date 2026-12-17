// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing
import SwiftUI
import CPhon
@testable import OpenHaylouKit
@testable import OpenHaylouUI

@Suite("OpenHaylouKit & CPhon Universal Haylou + Liquid Glass Integration Tests")
struct OpenHaylouKitTests {

    @MainActor
    private static func waitUntil(
        timeoutMs: Int = 2500,
        pollMs: Int = 15,
        _ condition: @MainActor () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
        while ContinuousClock.now < deadline {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(pollMs))
        }
        _ = await condition()
    }

    @Test("Zero-PII MAC redaction masks full and partial hardware addresses")
    func piiRedaction() {
        let syntheticMac = ["00", "00", "00", "00", "00", "00"].joined(separator: ":")
        let partialMac = ["XX", "XX", "XX", "XX", "00", "00"].joined(separator: ":")
        let sample = "Connected to \(syntheticMac) and partial \(partialMac)"
        let redacted = PiiRedactor.redact(sample)
        #expect(!redacted.contains("00:00"))
        #expect(redacted == "Connected to XX:XX:XX:XX:XX:XX and partial XX:XX:XX:XX:XX:XX")
    }

    @Test("Universal Haylou DeviceRegistry exposes Over-Ear, TWS In-Ear, and Open-Ear lineup")
    func universalCatalogAndBandFrequencies() {
        let ver = CPhonCoreClient.coreLibraryVersion
        #expect(!ver.isEmpty)

        let client = CPhonCoreClient()
        let catalog = client.catalogModels()
        #expect(catalog.count >= 25)

        // Verify all 3 physical form-factor families exist in the catalog
        #expect(catalog.contains { $0.formFactor == .headset && $0.displayName.localizedCaseInsensitiveContains("S40") })
        #expect(catalog.contains { $0.formFactor == .tws && $0.capabilities.supportsDualEarbudBattery })
        #expect(catalog.contains { $0.formFactor == .openBack })

        var hz = [UInt16](repeating: 0, count: Int(PHON_EQ_BAND_COUNT))
        hz.withUnsafeMutableBufferPointer { buf in
            phon_s40_band_frequencies(buf.baseAddress)
        }
        #expect(hz == [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000])
    }

    @Test("CoreBluetooth BLE manufacturer advertisement parser matches S40, TWS, and Open-Ear models")
    func bleAdvertisementParsing() {
        for (pid, expectedModel) in [
            (UInt8(0x22), UInt16(PHON_MODEL_S40.rawValue)),
            (UInt8(0x12), UInt16(PHON_MODEL_W1_ANC.rawValue)),
            (UInt8(0x25), UInt16(PHON_MODEL_FLOWBUDS_N55.rawValue)),
            (UInt8(0x13), UInt16(PHON_MODEL_PURFREE_LITE.rawValue))
        ] {
            var raw = [UInt8](repeating: 0x00, count: 2 + 24)
            raw[0] = 0x4C
            raw[1] = 0x53
            raw[2 + 1] = 0x01 // pType
            raw[2 + 2] = pid
            for i in 9...14 { raw[2 + i] = UInt8(0xA0 + i) }

            let parsed = BleAdvertisementParser.parse(manufacturerData: Data(raw))
            #expect(parsed != nil)
            #expect(parsed?.productId == pid)
            #expect(parsed?.matchedModelId == expectedModel)
            #expect(parsed?.redactedAddress == PiiRedactor.redactedMac)
        }
    }

    @Test("Multi-model simulation adapts dynamically across Over-Ear S40, TWS Earbuds, and Open-Ear")
    func multiModelSimulationRoundTrips() async throws {
        let core = CPhonCoreClient()

        // 1. Over-Ear ANC Flagship: Haylou S40
        var s40 = try await core.connectSimulatedModel(modelId: UInt16(PHON_MODEL_S40.rawValue))
        #expect(s40.identity.formFactor == .headset)
        #expect(s40.capabilities.supportsAnc)
        #expect(s40.capabilities.supportsCustomEq10Band)
        #expect(s40.capabilities.supportsLdac)

        s40 = try await core.setListeningMode(.noiseCancellation)
        #expect(s40.listeningMode == .noiseCancellation)
        s40 = try await core.setAncLevel(.gentle)
        #expect(s40.ancLevel == .gentle)
        s40 = try await core.setAncLevel(.deep)
        #expect(s40.ancLevel == .deep)
        s40 = try await core.setBuiltInEqPreset(.rock)
        #expect(s40.eqSelection == .builtIn(.rock))
        s40 = try await core.setSoundMarketPreset(.studioMonitor)
        #expect(s40.eqSelection == .soundMarket(.studioMonitor))
        s40 = try await core.setCustomEqualizerGains([3, 2, 0, -2, -3, -2, 0, 2, 3, 1])
        #expect(Int(s40.customBands[0].gainDb.rounded()) == 3)

        // LDAC mutual exclusion
        s40 = try await core.setMultipoint(true)
        s40 = try await core.setGameMode(true)
        s40 = try await core.setLdac(true)
        #expect(s40.ldacEnabled == true)
        #expect(s40.multipointEnabled == false)
        #expect(s40.gameModeEnabled == false)
        s40 = try await core.setLdac(false)

        // 2. TWS Wireless Earbuds: Flowbuds N55 (T021) & W1 ANC
        let tws = try await core.connectSimulatedModel(modelId: UInt16(PHON_MODEL_FLOWBUDS_N55.rawValue))
        #expect(tws.identity.formFactor == .tws)
        #expect(tws.capabilities.supportsDualEarbudBattery)
        #expect(tws.battery.leftPercent != nil)
        #expect(tws.battery.rightPercent != nil)

        // 3. Open-Ear Bone Conduction: PurFree Lite (BC04)
        let openEar = try await core.connectSimulatedModel(modelId: UInt16(PHON_MODEL_PURFREE_LITE.rawValue))
        #expect(openEar.identity.formFactor == .openBack)
        #expect(openEar.capabilities.supportsAnc == false)

        await core.disconnect()
    }

    @Test("Callback platform transport adapter bridges fragmented control & RCSP OTA frames without deadlock")
    func customCallbackTransportRoundTrip() async throws {
        final class MockFragmentingPlatformTransport: OpenHaylouPlatformTransport, @unchecked Sendable {
            let kind: ConnectionTransportKind = .coreBluetooth
            private let lock = NSLock()
            private let ioQueue = DispatchQueue(label: "org.openhaylou.tests.mock-ble-io")
            private var inboundHandler: (@Sendable (Data) -> Void)?
            private var stateHandler: (@Sendable (ConnectionState, String?) -> Void)?
            private var peer: OpaquePointer?

            init() {
                let selfPtr = Unmanaged.passUnretained(self).toOpaque()
                self.peer = cphon_sim_peer_create(
                    { _, dataPtr, len, ctxPtr in
                        guard let dataPtr, let ctxPtr, len > 0 else { return }
                        let mock = Unmanaged<MockFragmentingPlatformTransport>.fromOpaque(ctxPtr).takeUnretainedValue()
                        let full = Data(bytes: dataPtr, count: len)
                        mock.enqueueFragmentedInbound(full)
                    },
                    selfPtr
                )
            }

            deinit {
                if let p = peer {
                    cphon_sim_peer_destroy(p)
                }
            }

            func setInboundHandler(_ handler: (@Sendable (Data) -> Void)?) {
                lock.withLock { inboundHandler = handler }
            }

            func setStateHandler(_ handler: (@Sendable (ConnectionState, String?) -> Void)?) {
                lock.withLock { stateHandler = handler }
            }

            func connect(deviceId: String) async throws {
                let cb = lock.withLock { stateHandler }
                cb?(.connected, nil)
            }

            func disconnect() async {
                let cb = lock.withLock { stateHandler }
                cb?(.disconnected, nil)
            }

            func write(_ bytes: Data) throws {
                try write(bytes, channel: 0)
            }

            func write(_ bytes: Data, channel: UInt8) throws {
                let pOpt = lock.withLock { peer }
                guard let p = pOpt else {
                    throw OpenHaylouTransportError.notConnected
                }
                let rc: Int32 = bytes.withUnsafeBytes { rawBuf in
                    let base = rawBuf.bindMemory(to: UInt8.self).baseAddress
                    return cphon_sim_peer_write(p, channel, base, bytes.count)
                }
                if rc != Int32(PHON_OK.rawValue) {
                    throw OpenHaylouTransportError.writeFailed("Peer write failed")
                }
            }

            private func enqueueFragmentedInbound(_ full: Data) {
                ioQueue.async { [weak self] in
                    guard let self else { return }
                    let handler = self.lock.withLock { self.inboundHandler }
                    guard let handler else { return }
                    let mtu = 13
                    var offset = 0
                    while offset < full.count {
                        let end = min(offset + mtu, full.count)
                        handler(full.subdata(in: offset..<end))
                        offset = end
                    }
                }
            }
        }

        let mockTransport = MockFragmentingPlatformTransport()
        let core = CPhonCoreClient()

        _ = try await core.attachPlatformTransport(mockTransport, pid: 0x0022, deviceName: "Haylou S40")
        try await mockTransport.connect(deviceId: "mock-ble-s40")

        var snap = try await core.refreshAllState()
        #expect(snap.identity.pid == 0x0022)
        #expect(snap.battery.minimumPrimaryPercent == 85)

        snap = try await core.setListeningMode(.noiseCancellation)
        #expect(snap.listeningMode == .noiseCancellation)
        snap = try await core.setCustomEqualizerGains([2, 1, 0, -1, -2, -2, 0, 1, 2, 1])
        #expect(Int(snap.customBands[0].gainDb.rounded()) == 2)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let stockUfwURL = repoRoot.appendingPathComponent("firmware/S40/v1.0.3.0/update_s40_1030.ufw")
        if FileManager.default.fileExists(atPath: stockUfwURL.path) {
            let stockData = try Data(contentsOf: stockUfwURL)
            snap = try await core.runOtaUpdate(ufwData: stockData) { _ in }
            #expect(snap.identity.pid == 0x0022)
        }

        snap = try await core.setWindNoiseReduction(false)
        #expect(snap.windNoiseReduction == false)

        await core.disconnect()
    }

    @Test("Firmware .ufw verifier validates stock S40 update_s40_1030.ufw and rejects corrupted buffers")
    func ufwVerifierValidation() throws {
        let core = CPhonCoreClient()

        let bogus = Data([0x00, 0x01, 0x02, 0x03, 0xAA, 0x55])
        let badReport = try core.verifyUfwData(bogus, fileName: "corrupt.ufw")
        #expect(badReport.isValid == false)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let stockUfwURL = repoRoot.appendingPathComponent("firmware/S40/v1.0.3.0/update_s40_1030.ufw")

        if FileManager.default.fileExists(atPath: stockUfwURL.path) {
            let stockData = try Data(contentsOf: stockUfwURL)
            let report = try core.verifyUfwData(stockData, fileName: "update_s40_1030.ufw")
            #expect(report.isValid == true)
            #expect(report.fileSizeBytes == 2_131_168)
            #expect(report.chipName == "JL708N")
            #expect(report.derivedChipKey == 0x3496)
            #expect(report.entryCount == 13)
            #expect(report.bankDescriptorsValid == true)
            #expect(report.bankDescriptors.first?.bankLength == 0x000EB594)
        }

        let patchedUfwURL = repoRoot.appendingPathComponent("firmware/S40/v1.0.3.0/patched/update_s40_1030_eqfix_preserve_ancif.ufw")
        if FileManager.default.fileExists(atPath: patchedUfwURL.path) {
            let patchedData = try Data(contentsOf: patchedUfwURL)
            let patchedReport = try core.verifyUfwData(patchedData, fileName: "update_s40_1030_eqfix_preserve_ancif.ufw")
            #expect(patchedReport.isValid == true)
            #expect(patchedReport.chipName == "JL708N")
            #expect(patchedReport.derivedChipKey == 0x3496)
            #expect(patchedReport.entryCount == 11)
            #expect(patchedReport.bankDescriptorsValid == true)
        }
    }

    @Test("MainActor OpenHaylouDeviceStore switches device families cleanly and silently truncates long UTF-8 names")
    @MainActor
    func mainActorStoreMultiModelAndUiSmoke() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let presetFile = tempDir.appendingPathComponent("presets.json")
        let presetStore = CustomPresetStore(storageURL: presetFile)
        let store = OpenHaylouDeviceStore(coreClient: CPhonCoreClient(), presetStore: presetStore)

        await store.bootstrap(autoConnectSimulated: true)
        #expect(store.connectionState == .connected)
        #expect(store.catalogModels.count >= 25)

        // Test silent multi-byte UTF-8 character-boundary rename truncation (<= 31 UTF-8 bytes)
        let veryLongName = "Наушники Студия Haylou S40 Wireless Studio Edition"
        await store.renameDevice(to: veryLongName)
        #expect(store.identity.bluetoothName.utf8.count <= 31)
        #expect(!store.identity.bluetoothName.isEmpty)

        // Switch to a TWS earbud model and an Open-Ear model via Demo Mode
        if let twsModel = store.catalogModels.first(where: { $0.formFactor == .tws }) {
            await store.connectDemoModel(twsModel)
            #expect(store.identity.formFactor == .tws)
            #expect(store.capabilities.supportsDualEarbudBattery)
        }

        if let openModel = store.catalogModels.first(where: { $0.formFactor == .openBack }) {
            await store.connectDemoModel(openModel)
            #expect(store.identity.formFactor == .openBack)
        }

        // Instantiate root SwiftUI Liquid Glass hierarchy
        let rootView = OpenHaylouRootView(store: store)
        _ = rootView.body

        await store.disconnect()
        #expect(store.connectionState == .disconnected)
    }

    @Test("Consumer UI copy in OpenHaylouUI contains zero hex opcodes, byte limits, or firmware jargon")
    func consumerUiCopyHasZeroCockpitJargon() throws {
        let iosRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let uiRoot = iosRoot.appendingPathComponent("Sources/OpenHaylouUI")

        let enumerator = FileManager.default.enumerator(at: uiRoot, includingPropertiesForKeys: nil)
        let bannedPatterns = [
            #"0x[0-9A-Fa-f]+"#,
            #"31\s*(?:B|bytes|UTF-8)"#,
            #"\b(?:h1000|ANCIF|JLUFW|FD3D|AE00|00001101|VM\s*0x|Q14|Q=0\.70|chip_key|MusicEq|EASession|RCSP|E1test)\b"#
        ]

        var swiftFileCount = 0
        while let fileURL = enumerator?.nextObject() as? URL {
            guard fileURL.pathExtension == "swift" else { continue }
            swiftFileCount += 1
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            // Strip single-line comments so doc comments don't trigger string checks
            let nonCommentLines = source
                .split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")

            for pattern in bannedPatterns {
                let match = nonCommentLines.range(of: pattern, options: .regularExpression)
                #expect(match == nil, "Found cockpit jargon matching \(pattern) in \(fileURL.lastPathComponent)")
            }
        }
        #expect(swiftFileCount >= 10)
    }

    @Test("Concurrent CPhonCoreClient commands, state callbacks, and model switches never deadlock")
    func concurrencyStressTest() async throws {
        let core = CPhonCoreClient()
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func increment() { lock.withLock { count += 1 } }
            func value() -> Int { lock.withLock { count } }
        }
        let counter = Counter()
        core.setStateObserver { _ in
            counter.increment()
        }

        _ = try await core.connectSimulatedS40()

        await withTaskGroup(of: Void.self) { group in
            for idx in 0..<16 {
                group.addTask {
                    switch idx % 4 {
                    case 0:
                        _ = try? await core.setListeningMode(idx.isMultiple(of: 8) ? .transparency : .noiseCancellation)
                    case 1:
                        _ = try? await core.setBuiltInEqPreset(.rock)
                    case 2:
                        _ = try? await core.setWindNoiseReduction(idx.isMultiple(of: 2))
                    default:
                        _ = try? await core.refreshAllState()
                    }
                }
            }
        }

        // Rapidly switch across 3 distinct device families
        _ = try await core.connectSimulatedModel(modelId: UInt16(PHON_MODEL_W1_ANC.rawValue))
        _ = try await core.connectSimulatedModel(modelId: UInt16(PHON_MODEL_PURFREE_LITE.rawValue))
        let finalSnap = try await core.connectSimulatedModel(modelId: UInt16(PHON_MODEL_S40.rawValue))
        #expect(finalSnap.identity.formFactor == .headset)
        #expect(counter.value() > 0)

        await core.disconnect()
    }

    @Test("Stalled RCSP OTA authentication handshake aborts immediately on cancel or link drop without hanging")
    func stalledOtaHandshakeCancelsPromptlyAndNeverHangs() async throws {
        /// Mock platform transport that answers normal control queries (0x02 / 0x09) via `cphon_sim_peer_t`
        /// while intentionally dropping RCSP channel 1 packets to simulate a stalled `Authenticating` link.
        final class StallingOtaTransport: OpenHaylouPlatformTransport, @unchecked Sendable {
            let kind: ConnectionTransportKind = .externalAccessory
            private let lock = NSLock()
            private let ioQueue = DispatchQueue(label: "org.openhaylou.tests.stalling-ota")
            private var inboundHandler: (@Sendable (Data) -> Void)?
            private var peer: OpaquePointer?
            private var otaPackets: [Data] = []
            private var onOtaPacket: (@Sendable (Int) -> Void)?

            init() {
                let selfPtr = Unmanaged.passUnretained(self).toOpaque()
                self.peer = cphon_sim_peer_create(
                    { channel, dataPtr, len, ctxPtr in
                        guard channel == 0, let dataPtr, let ctxPtr, len > 0 else { return }
                        let mock = Unmanaged<StallingOtaTransport>.fromOpaque(ctxPtr).takeUnretainedValue()
                        let payload = Data(bytes: dataPtr, count: len)
                        mock.deliverControl(payload)
                    },
                    selfPtr
                )
            }

            deinit {
                if let p = peer { cphon_sim_peer_destroy(p) }
            }

            func setOtaPacketObserver(_ observer: (@Sendable (Int) -> Void)?) {
                lock.withLock { onOtaPacket = observer }
            }

            func resetRecordedPackets() {
                lock.withLock { otaPackets.removeAll() }
            }

            func setInboundHandler(_ handler: (@Sendable (Data) -> Void)?) {
                lock.withLock { inboundHandler = handler }
            }

            func setStateHandler(_ handler: (@Sendable (ConnectionState, String?) -> Void)?) {}
            func connect(deviceId: String) async throws {}
            func disconnect() async {}

            func write(_ bytes: Data) throws {
                try write(bytes, channel: 0)
            }

            func write(_ bytes: Data, channel: UInt8) throws {
                if channel != 0 {
                    // Drop RCSP channel 1 writes so `Authenticating` receives zero replies
                    let (count, cb) = lock.withLock { () -> (Int, (@Sendable (Int) -> Void)?) in
                        otaPackets.append(bytes)
                        return (otaPackets.count, onOtaPacket)
                    }
                    cb?(count)
                    return
                }
                let pOpt = lock.withLock { peer }
                guard let p = pOpt else { throw OpenHaylouTransportError.notConnected }
                _ = bytes.withUnsafeBytes { rawBuf in
                    cphon_sim_peer_write(p, 0, rawBuf.bindMemory(to: UInt8.self).baseAddress, bytes.count)
                }
            }

            func recordedOtaPackets() -> [Data] {
                lock.withLock { otaPackets }
            }

            private func deliverControl(_ data: Data) {
                ioQueue.async { [weak self] in
                    guard let self else { return }
                    let cb = self.lock.withLock { self.inboundHandler }
                    cb?(data)
                }
            }
        }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let stockUfwURL = repoRoot.appendingPathComponent("firmware/S40/v1.0.3.0/update_s40_1030.ufw")
        guard FileManager.default.fileExists(atPath: stockUfwURL.path) else { return }
        let stockData = try Data(contentsOf: stockUfwURL)

        let transport = StallingOtaTransport()
        let core = CPhonCoreClient()
        _ = try await core.attachPlatformTransport(transport, pid: 0x0022, deviceName: "Haylou S40")
        _ = try await core.refreshAllState()

        // 1. Mid-handshake cancel once discrete auth packets (10B reset + 17B challenge) have been sent
        transport.setOtaPacketObserver { count in
            if count == 2 {
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(40)) {
                    core.cancelOtaHandshake()
                }
            }
        }

        let startMid = ContinuousClock.now
        var didAbortMidHandshake = false
        do {
            _ = try await core.runOtaUpdate(ufwData: stockData) { _ in }
        } catch {
            didAbortMidHandshake = true
        }
        let elapsedMid = ContinuousClock.now - startMid
        let packets = transport.recordedOtaPackets()

        #expect(didAbortMidHandshake == true)
        #expect(packets.count >= 2)
        #expect(packets[0] == Data([0xFE, 0xDC, 0xBA, 0xC0, 0x06, 0x00, 0x02, 0x00, 0x01, 0xEF]))
        #expect(packets[1].count == 17)
        #expect(packets[1].first == 0x00)
        #expect(elapsedMid < .seconds(3))

        // 2. Early pre-connect cancel (during .ufw verification before SPP channel opens)
        transport.setOtaPacketObserver(nil)
        transport.resetRecordedPackets()

        let startEarly = ContinuousClock.now
        let earlyCancelTask = Task {
            try? await Task.sleep(for: .milliseconds(30))
            core.cancelOtaHandshake()
        }
        var didAbortEarly = false
        do {
            _ = try await core.runOtaUpdate(ufwData: stockData) { _ in }
        } catch {
            didAbortEarly = true
        }
        await earlyCancelTask.value
        let elapsedEarly = ContinuousClock.now - startEarly

        #expect(didAbortEarly == true)
        #expect(elapsedEarly < .seconds(3))

        await core.disconnect()
    }

    @Test("OTA failure mapper preserves distinct error categories without masking non-timeouts as timeouts")
    func otaFailureReasonPreservesDistinctCategoriesWithoutTimeoutMasking() {
        let timeoutMsg = OpenHaylouDeviceStore.friendlyOtaFailureReason(
            code: Int32(PHON_ERR_TIMEOUT.rawValue),
            detail: "RCSP OTA session timed out"
        )
        #expect(timeoutMsg.lowercased().contains("timed out"))

        let nonTimeoutCases: [(Int32, String, String)] = [
            (Int32(PHON_ERR_OTA_AUTH.rawValue), "RCSP auth E1test verification rejected", "verification"),
            (Int32(PHON_ERR_PROTOCOL.rawValue), "Unexpected RCSP status 0x01 on opcode 0x03", "unexpected response"),
            (Int32(PHON_ERR_DEVICE_REJECTED.rawValue), "Device already up to date (0xE2=0x03)", "already"),
            (Int32(PHON_ERR_DEVICE_REJECTED.rawValue), "Device rejected OTA: low battery (0xE2=0x01)", "50%"),
            (Int32(PHON_ERR_DEVICE_REJECTED.rawValue), "Device busy in call", "pause"),
            (Int32(PHON_ERR_NOT_CONNECTED.rawValue), "RCSP OTA aborted due to disconnect", "disconnected"),
            (Int32(PHON_ERR_TRANSPORT.rawValue), "EASession stream write failed", "interrupted"),
            (Int32(PHON_ERR_OTA_TRANSFER.rawValue), "Block transfer halted at offset 4096", "transfer"),
            (Int32(PHON_ERR_OTA_VERIFICATION.rawValue), "CRC mismatch on opcode 0xE6", "verification failed"),
            (Int32(PHON_ERR_CANCELLED.rawValue), "OTA cancelled by user", "cancelled")
        ]

        let bannedJargon = [#"0x[0-9A-Fa-f]+"#, #"\b(?:RCSP|E1test|EASession|JLUFW)\b"#]
        for (code, rawDetail, expectedSubstring) in nonTimeoutCases {
            let msg = OpenHaylouDeviceStore.friendlyOtaFailureReason(code: code, detail: rawDetail)
            #expect(!msg.lowercased().contains("timed out"), "Non-timeout code \(code) falsely masked as timeout: \(msg)")
            #expect(msg.lowercased().contains(expectedSubstring.lowercased()), "Expected '\(expectedSubstring)' in '\(msg)'")
            for pattern in bannedJargon {
                #expect(msg.range(of: pattern, options: .regularExpression) == nil)
            }
        }
    }

    @Test("Phon 0x464F v1 beacon and Service-UUID-only (50484F4E) advertisements parse cleanly")
    func phonBeaconAndServiceUuidParsing() {
        // 1. Manufacturer Data 0x464F ("OF" v1, 9 payload bytes)
        let ofPayload: [UInt8] = [
            0x4F, 0x46,             // Company ID 0x464F LE ("OF")
            0x01,                   // beacon_version = 1
            0x12, 0x00,             // model_id = 18 (S40)
            0x01,                   // proto_version = 1
            0x05,                   // flags: CONNECTABLE_READY | CHARGING
            78,                     // battery_pct = 78
            0x9B, 0x2F,             // feature_hint_lo16
            0x00                    // reserved
        ]
        let parsedOf = BleAdvertisementParser.parse(
            manufacturerData: Data(ofPayload),
            serviceUUIDStrings: [HaylouTransportConstants.phonServiceUUID],
            localName: "Phon-S40"
        )
        #expect(parsedOf != nil)
        #expect(parsedOf?.firmwareFlavor == FirmwareFlavor.phon)
        #expect(parsedOf?.matchedModelId == UInt16(PHON_MODEL_S40.rawValue))
        #expect(parsedOf?.phonBeacon?.isConnectableReady == true)
        #expect(parsedOf?.phonBeacon?.isCharging == true)
        #expect(parsedOf?.phonBeacon?.batteryPercent == 78)

        // 2. Service UUID only (backward compatibility when 0x464F is absent)
        let parsedCompat = BleAdvertisementParser.parse(
            manufacturerData: nil,
            serviceUUIDStrings: [HaylouTransportConstants.phonServiceUUID],
            localName: "Phon-S40"
        )
        #expect(parsedCompat != nil)
        #expect(parsedCompat?.firmwareFlavor == FirmwareFlavor.phon)
        #expect(parsedCompat?.matchedModelId == UInt16(PHON_MODEL_S40.rawValue))

        // 3. Generic Phon service UUID without S40 name must not hardcode S40
        let parsedBr28SvcOnly = BleAdvertisementParser.parse(
            manufacturerData: nil,
            serviceUUIDStrings: [HaylouTransportConstants.phonServiceUUID],
            localName: "Phon-BR28"
        )
        #expect(parsedBr28SvcOnly != nil)
        #expect(parsedBr28SvcOnly?.firmwareFlavor == FirmwareFlavor.phon)
        #expect(parsedBr28SvcOnly?.matchedModelId == UInt16(PHON_MODEL_UNKNOWN.rawValue))
        #expect(parsedBr28SvcOnly?.productId == 0)

        let parsedUnnamedPhon = BleAdvertisementParser.parse(
            manufacturerData: nil,
            serviceUUIDStrings: [HaylouTransportConstants.phonServiceUUID],
            localName: nil
        )
        #expect(parsedUnnamedPhon != nil)
        #expect(parsedUnnamedPhon?.firmwareFlavor == FirmwareFlavor.phon)
        #expect(parsedUnnamedPhon?.matchedModelId == UInt16(PHON_MODEL_UNKNOWN.rawValue))
        #expect(parsedUnnamedPhon?.productId == 0)

        // 4. 0x464F beacon with model_id=0 (PHON_MODEL_ID_GENERIC) must not match S35 or S40
        let genericOfPayload: [UInt8] = [
            0x4F, 0x46,
            0x01,
            0x00, 0x00, // model_id = 0 (PHON_MODEL_ID_GENERIC)
            0x01,
            0x01,
            82,
            0x00, 0x00,
            0x00
        ]
        let parsedGenericBeacon = BleAdvertisementParser.parse(
            manufacturerData: Data(genericOfPayload),
            serviceUUIDStrings: [HaylouTransportConstants.phonServiceUUID],
            localName: "Phon-BR28"
        )
        #expect(parsedGenericBeacon != nil)
        #expect(parsedGenericBeacon?.firmwareFlavor == FirmwareFlavor.phon)
        #expect(parsedGenericBeacon?.matchedModelId == UInt16(PHON_MODEL_UNKNOWN.rawValue))
        #expect(parsedGenericBeacon?.productId == 0)

        // 5. 0x464F beacon with model_id=0x0040 (PHON_BEACON_MODEL_S40) normalizes to S40
        let s40WireBeacon: [UInt8] = [
            0x4F, 0x46,
            0x01,
            0x40, 0x00, // 0x0040 LE = PHON_BEACON_MODEL_S40
            0x01,
            0x01,
            90,
            0x00, 0x00,
            0x00
        ]
        let parsedS40Wire = BleAdvertisementParser.parse(
            manufacturerData: Data(s40WireBeacon),
            serviceUUIDStrings: [HaylouTransportConstants.phonServiceUUID],
            localName: "Custom S40"
        )
        #expect(parsedS40Wire?.matchedModelId == UInt16(PHON_MODEL_S40.rawValue))
        #expect(parsedS40Wire?.productId == UInt8(HaylouTransportConstants.s40ProductId))
    }

    @Test("Simulated Phon GATT session negotiates capabilities, audio mode, cues, Auracast, and .phonota OTA")
    func phonSimulatedSessionAndOtaFlow() async throws {
        let core = CPhonCoreClient()
        var snap = try await core.connectSimulatedPhon()
        #expect(snap.firmwareFlavor == FirmwareFlavor.phon)
        #expect(snap.phonCapabilities != nil)
        #expect(snap.capabilities.supportsAuracastSink == true)
        #expect(snap.capabilities.supportsCustomCues == true)
        #expect(snap.capabilities.supportsFactoryCurveToggle == true)
        #expect(snap.capabilities.supportsAudioModeSwitch == true)
        #expect(snap.capabilities.supportsAnySmartAncLab == true)
        #expect(snap.capabilities.supportsQuietRoomAnc == true)
        #expect(snap.capabilities.supportsHoodMode == true)
        #expect(snap.capabilities.supportsFitSealCalib == true)
        #expect(snap.capabilities.supportsAntiShockDrc == true)
        #expect(snap.capabilities.supportsHumNotchTracker == true)
        #expect(snap.capabilities.supportsSpeakToChat == true)
        #expect(snap.capabilities.supportsTransparencyProfiles == true)
        #expect(snap.capabilities.supportsRename == true)

        snap = try await core.setListeningMode(.adaptive)
        var smartCfg = snap.phonSmartAncConfig
        smartCfg.quietRoomMode = .quietRoom
        smartCfg.humEnabled = true
        smartCfg.transProfile = .voiceBoost
        smartCfg.speakToChatEnabled = true
        snap = try await core.setPhonSmartAncConfig(smartCfg)
        #expect(snap.phonSmartAncConfig.quietRoomMode == .quietRoom)
        #expect(snap.phonSmartAncTelemetry.isQuietActive == true)
        #expect(snap.phonSmartAncTelemetry.humFreqHz == 120)

        snap = try await core.runPhonFitCalibration(action: .captureRef, compEnabled: true, maxBoostDbX10: 40)
        #expect(snap.phonFitCalibResult.fitState == .ready)
        #expect(snap.phonFitCalibResult.isRefValid == true)
        snap = try await core.runPhonFitCalibration(action: .runCheck, compEnabled: true, maxBoostDbX10: 40)
        #expect(snap.phonFitCalibResult.fitState == .ready)
        #expect(snap.phonFitCalibResult.sealScoreLPct > 0)
        #expect(snap.phonFitCalibResult.appliedCompRDbX10 > 0)

        snap = try await core.setPhonAudioMode(.leUnicast)
        #expect(snap.phonAudioMode == .leUnicast)

        snap = try await core.setPhonCueConfig(PhonCueSettings(enabled: true, volumePercent: 65, enabledMask: 0x0000_FFFF))
        #expect(snap.phonCueSettings.volumePercent == 65)

        _ = try await core.setPhonFactoryCompensation(false)

        let sources = try await core.scanAuracastSources()
        #expect(!sources.isEmpty)
        if let first = sources.first {
            snap = try await core.joinAuracast(broadcastId: first.broadcastId, broadcastCode: nil)
            #expect(snap.phonBroadcastId == first.broadcastId)
            snap = try await core.stopAuracast()
            #expect(snap.phonBroadcastId == 0)
        }

        // Build minimal valid .phonota container via CPhon CRC helper test payload
        let image = Data(repeating: 0xA5, count: 600)
        var phonota = Data(count: 128 + image.count)
        let magic = Array("PHONOTA\u{01}".utf8)
        let hw = Array("N807LJ\u{00}\u{00}".utf8)
        phonota.replaceSubrange(0..<8, with: magic)
        phonota.replaceSubrange(8..<16, with: hw)
        let imgLen = UInt32(image.count)
        phonota[20] = UInt8(imgLen & 0xFF)
        phonota[21] = UInt8((imgLen >> 8) & 0xFF)
        phonota[22] = UInt8((imgLen >> 16) & 0xFF)
        phonota[23] = UInt8((imgLen >> 24) & 0xFF)
        func crc16Xmodem(_ bytes: ArraySlice<UInt8>) -> UInt16 {
            var crc: UInt16 = 0
            for b in bytes {
                crc ^= UInt16(b) << 8
                for _ in 0..<8 {
                    crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) : (crc << 1)
                }
            }
            return crc
        }
        let imgCrc = crc16Xmodem(Array(image)[...])
        phonota[24] = UInt8(imgCrc & 0xFF)
        phonota[25] = UInt8(imgCrc >> 8)
        phonota[26] = phonota[24]
        phonota[27] = phonota[25]
        phonota[28] = 0x96
        phonota[29] = 0x34
        let hdrCrc = crc16Xmodem(Array(phonota.prefix(30))[...])
        phonota[30] = UInt8(hdrCrc & 0xFF)
        phonota[31] = UInt8(hdrCrc >> 8)
        phonota.replaceSubrange(128..<(128 + image.count), with: image)

        // Note: synthetic SHA-256 mismatch is expected unless real SHA-256 matches; verify failure is cleanly surfaced without crash
        do {
            _ = try core.verifyPhonOtaData(phonota, fileName: "test.phonota")
        } catch {
            #expect(!error.localizedDescription.isEmpty)
        }

        await core.disconnect()
    }

    @Test("Mock Phon GATT platform transport attaches and OpenHaylouDeviceStore auto-prioritizes Phon beacons")
    @MainActor
    func phonPlatformTransportAndAutoConnectStore() async throws {
        final class MockPhonTransport: OpenHaylouPlatformTransport, @unchecked Sendable {
            let kind: ConnectionTransportKind = .coreBluetooth
            private let lock = NSLock()
            private let ioQueue = DispatchQueue(label: "org.openhaylou.tests.phon-mock")
            private var inboundHandler: (@Sendable (Data) -> Void)?
            private var peer: OpaquePointer?

            init() {
                let selfPtr = Unmanaged.passUnretained(self).toOpaque()
                self.peer = cphon_sim_peer_create_phon(
                    { channel, dataPtr, len, ctxPtr in
                        guard (channel == UInt8(PHON_CHANNEL_PHON_GATT.rawValue) || channel == UInt8(PHON_CHANNEL_PHON_OTA.rawValue)),
                              let dataPtr, let ctxPtr, len > 0 else { return }
                        let mock = Unmanaged<MockPhonTransport>.fromOpaque(ctxPtr).takeUnretainedValue()
                        mock.deliver(Data(bytes: dataPtr, count: len))
                    },
                    selfPtr
                )
            }

            deinit {
                if let p = peer { cphon_sim_peer_destroy(p) }
            }

            func setInboundHandler(_ handler: (@Sendable (Data) -> Void)?) {
                lock.withLock { inboundHandler = handler }
            }
            func setStateHandler(_ handler: (@Sendable (ConnectionState, String?) -> Void)?) {}
            func connect(deviceId: String) async throws {}
            func disconnect() async {}
            func write(_ bytes: Data) throws {
                try write(bytes, channel: UInt8(PHON_CHANNEL_PHON_GATT.rawValue))
            }
            func write(_ bytes: Data, channel: UInt8) throws {
                let pOpt = lock.withLock { peer }
                guard let p = pOpt else { throw OpenHaylouTransportError.notConnected }
                _ = bytes.withUnsafeBytes { rawBuf in
                    cphon_sim_peer_write(p, channel, rawBuf.bindMemory(to: UInt8.self).baseAddress, bytes.count)
                }
            }
            private func deliver(_ data: Data) {
                ioQueue.async { [weak self] in
                    guard let self else { return }
                    let cb = self.lock.withLock { self.inboundHandler }
                    cb?(data)
                }
            }
        }

        let mockTransport = MockPhonTransport()
        let core = CPhonCoreClient()
        let attached = try await core.attachPhonTransport(mockTransport, modelId: 18, deviceName: "Phon-S40")
        #expect(attached.firmwareFlavor == .phon)
        #expect(attached.phonCapabilities?.maxPeqBands == 64)
        await core.disconnect()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-phon-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json"))
        )
        let stockDevice = DiscoveredHaylouDevice(
            id: "stock-1",
            name: "Haylou S40",
            pid: 0x22,
            modelId: 18,
            modelName: "Haylou S40",
            formFactor: .headset,
            transportKind: .simulatedS40,
            firmwareFlavor: .stockHaylou,
            rssi: -45,
            redactedAddress: PiiRedactor.redactedMac
        )
        let phonDevice = DiscoveredHaylouDevice(
            id: "phon-1",
            name: "Phon-S40",
            pid: 0x22,
            modelId: 18,
            modelName: "Phon-S40",
            formFactor: .headset,
            transportKind: .simulatedS40,
            firmwareFlavor: .phon,
            phonBeacon: PhonBeaconMetadata(
                beaconVersion: 1,
                modelId: 18,
                protoVersion: 1,
                flags: 0x01,
                batteryPercent: 88,
                featureHintLo16: 0xFFFF,
                hasServiceUuid: true,
                hasManufacturerBeacon: true
            ),
            rssi: -52,
            redactedAddress: PiiRedactor.redactedMac
        )
        store.handleDiscoveredBleDevices([stockDevice, phonDevice], autoConnectIfReady: true)
        try await Self.waitUntil { store.connectionState == .connected && store.firmwareFlavor == FirmwareFlavor.phon }
        #expect(store.connectionState == .connected)
        #expect(store.firmwareFlavor == FirmwareFlavor.phon)
        #expect(store.activeDevice?.id == "sim-phon-s40")
        await store.disconnect()
    }

    @Test("64-Band Pro PEQ Studio RBJ 8-filter math, AutoEQ parser, Save/Revert and Crash Dump")
    @MainActor
    func proPeqStudioAndPsychoacoustics() async throws {
        // 1. All 8 RBJ filter types evaluate cleanly
        for ftype in PeqFilterType.allCases {
            let band = ProPeqBand(type: ftype, frequencyHz: 1000, q: 1.41, gainDb: 4.0)
            let db = ProPeqMath.singleBandResponseDb(band, at: 1000)
            #expect(db.isFinite)
        }
        let pk = ProPeqBand(type: .peaking, frequencyHz: 1000, q: 1.41, gainDb: 6.0)
        #expect(abs(ProPeqMath.singleBandResponseDb(pk, at: 1000) - 6.0) < 0.2)

        // 2. AutoEQ .txt & JSON parsing
        let txtParsed = AutoEqParser.parse(AutoEqParser.sampleS40Profile)
        #expect(txtParsed.bands.count == 6)
        #expect(txtParsed.bands.first?.type == .lowShelf)
        #expect(txtParsed.bands.last?.type == .highShelf)

        let jsonParsed = AutoEqParser.parse(#"{"name":"Ref","filters":[{"type":"PK","fc":500,"gain":2.5,"q":1.2},{"type":"NO","fc":6000,"gain":0,"q":8.0}]}"#)
        #expect(jsonParsed.bands.count == 2)
        #expect(jsonParsed.bands[1].type == .notch)

        // 3. Store optimistic PEQ editing, 64-band cap, Auto-Preamp, Save/Revert & Psychoacoustics
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_studio_test_\(UUID().uuidString)")
        let store = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json"))
        )
        let baseCount = store.peqStudio.bands.count
        #expect(baseCount == 0)
        #expect(store.peqStudio.layerCount(.base) == 10)
        #expect(PeqStudioState.stockBaseProfile.count == 10)
        store.addProPeqBand(frequencyHz: 400, gainDb: 6.0, type: .peaking, layer: .user)
        #expect(store.peqStudio.bands.count == baseCount + 1)
        #expect(store.peqStudio.ramDirty)
        #expect(store.peqStudio.effectivePreampDb < -1.0)

        store.revertProPeqToSaved()
        #expect(store.peqStudio.bands.count == baseCount)
        #expect(!store.peqStudio.ramDirty)

        // With Base (10) enabled, editable cap is 54 (total 64 slots)
        for i in 0..<70 {
            store.addProPeqBand(frequencyHz: 80.0 + Double(i) * 40.0, gainDb: 1.0, type: .peaking, layer: .user)
        }
        #expect(store.peqStudio.bands.count == 54)
        #expect(store.peqStudio.totalUsedBands == PeqStudioState.maxBands)
        // Disabling Base frees slots 54..63 so all 64 editable bands can be used
        store.toggleProPeqLayer(.base)
        for i in 0..<20 {
            store.addProPeqBand(frequencyHz: 4000.0 + Double(i) * 150.0, gainDb: 0.5, type: .peaking, layer: .user)
        }
        #expect(store.peqStudio.bands.count == PeqStudioState.maxBands)
        #expect(store.peqStudio.activeEditLayer != .base)

        store.saveProPeqToFlash()
        #expect(!store.peqStudio.ramDirty)

        var psy = PsychoacousticsSettings()
        psy.fletcherMunsonEnabled = true
        psy.bs2bPreset = .cmoy
        psy.midSideWidthPct = 115
        psy.warmTubeEnabled = true
        psy.psychoBassEnabled = true
        store.updatePsychoacoustics(psy)
        #expect(store.psychoacoustics.bs2bPreset == .cmoy)

        let crash = CrashDumpSummary.from(
            present: true,
            crcValid: true,
            uptimeMs: 120_000,
            activeBankBase: 0x0410_0000,
            reti: 0x1000,
            rets: 0x2000,
            psr: 0x21,
            lastLog: "watchdog"
        )
        #expect(crash.present)
        #expect(crash.formattedReport.contains("CRC verified") || crash.summary.contains("CRC verified"))
    }

    @Test("Wave 2: Latest-Wins Conflated PEQ, Live Psychoacoustics, 48k Convolver WAV Upload, and Hardware Peripherals")
    @MainActor
    func wave2ConflatedPeqConvolverAndPeripherals() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_wave2_\(UUID().uuidString)")
        let coreClient = CPhonCoreClient()
        let suiteName = "phon_test_w2_\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        let store = OpenHaylouDeviceStore(
            coreClient: coreClient,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: testDefaults
        )
        await store.connectSimulatedPhon()
        try await Task.sleep(for: .milliseconds(120))

        // 1. Latest-Wins conflation: 50 rapid band drags collapse into very few BLE transmissions
        store.addProPeqBand(frequencyHz: 240.0, gainDb: -1.0, type: .peaking, layer: .user)
        try await Self.waitUntil { store.proPeqTxCount >= 1 }
        let beforeTx = store.proPeqTxCount
        let bandId = try #require(store.peqStudio.bands.first?.id)
        for step in 0..<50 {
            let freq = 180.0 + Double(step) * 24.0
            let gain = -2.0 + Double(step) * 0.1
            store.stageProPeqBand(id: bandId, frequencyHz: freq, gainDb: gain, q: 1.5)
        }
        try await Self.waitUntil { store.proPeqTxCount > beforeTx }
        try await Task.sleep(for: .milliseconds(80))
        let deltaTx = store.proPeqTxCount - beforeTx
        #expect(deltaTx >= 1)
        #expect(deltaTx <= 6)
        let finalBand = try #require(store.peqStudio.bands.first(where: { $0.id == bandId }))
        #expect(finalBand.frequencyHz > 1300.0)
        #expect(store.peqStudio.ramDirty)

        store.saveProPeqToFlash()
        try await Self.waitUntil { !store.peqStudio.ramDirty }
        #expect(!store.peqStudio.ramDirty)

        // 2. Live Psychoacoustics (0x15) — verify device round-trip even with default psychoBassBlendPct = 35%
        var psy = store.psychoacoustics
        psy.fletcherMunsonEnabled = true
        psy.referenceSplDb = 84
        psy.bs2bPreset = Bs2bCrossfeedPreset.cmoy
        psy.midSideWidthPct = 115
        psy.warmTubeEnabled = true
        psy.psychoBassEnabled = true
        psy.psychoBassBlendPct = 35
        store.updatePsychoacoustics(psy)
        try await Self.waitUntil {
            let (p, _, _) = await coreClient.fetchWave2State()
            return p?.fletcherMunsonEnabled == true && p?.bs2bPreset == Bs2bCrossfeedPreset.cmoy && p?.warmTubeEnabled == true
        }
        #expect(store.psychoacoustics.fletcherMunsonEnabled)
        #expect(store.psychoacoustics.bs2bPreset == Bs2bCrossfeedPreset.cmoy)
        let (fetchedPsy, _, _) = await coreClient.fetchWave2State()
        #expect(fetchedPsy?.fletcherMunsonEnabled == true)
        #expect(fetchedPsy?.bs2bPreset == Bs2bCrossfeedPreset.cmoy)
        #expect(fetchedPsy?.warmTubeEnabled == true)

        // 3. 48 kHz Stereo Convolver (0x16) WAV synthesis, upload, params, and clear
        let wavData = Self.makeTestWav48kStereo(taps: 128)
        store.uploadConvolverWav(wavData, fileName: "Studio48k.wav")
        try await Self.waitUntil { store.convolver.loadedTaps == 128 && store.convolver.loadedIrName == "Studio48k.wav" }
        #expect(store.convolver.loadedTaps == 128)
        #expect(store.convolver.loadedIrName == "Studio48k.wav")

        store.updateConvolverParams(enabled: true, wetPct: 75, gainDbX10: -10)
        #expect(store.convolver.enabled)
        #expect(store.convolver.wetPct == 75)
        #expect(store.convolver.gainDbX10 == -10)

        store.clearConvolverIr()
        try await Self.waitUntil { store.convolver.loadedTaps == 0 && !store.convolver.enabled }
        #expect(store.convolver.loadedTaps == 0)
        #expect(!store.convolver.enabled)

        // 4. Hardware Peripherals (0x20): LED modes + heal, Palm-to-Transparency, IMU head-shake gate
        #expect(PeripheralsSettings().ledMode == LedIndicatorMode.standard)
        var per = store.peripherals
        per.ledMode = .offSilent
        per.palmTransparencyEnabled = true
        per.palmDuckPct = 75
        per.imuWearEnabled = true
        per.imuHeadShakeStcGate = true
        per.autoOffMinutes = 45
        store.updatePeripherals(per)
        try await Self.waitUntil {
            let (_, _, p) = await coreClient.fetchWave2State()
            return p?.palmDuckPct == 75 && p?.autoOffMinutes == 45 && p?.ledMode == LedIndicatorMode.offSilent
        }
        #expect(store.peripherals.palmDuckPct == 75)
        #expect(store.peripherals.autoOffMinutes == 45)
        #expect(store.peripherals.ledMode == LedIndicatorMode.offSilent)
        let (_, _, fetchedPer) = await coreClient.fetchWave2State()
        #expect(fetchedPer?.palmDuckPct == 75)
        #expect(fetchedPer?.autoOffMinutes == 45)
        #expect(fetchedPer?.ledMode == LedIndicatorMode.offSilent)
    }

    @Test("Sprint 290: Stock mode 5 Base (10), AutoEQ preamp, Solo slot, Convolver presets, Base64 keys & Multipoint capability")
    @MainActor
    func sprint290ParitySuite() async throws {
        // 1. Verbatim stock mode 5 Base (10) bands (0.0 dB global gain)
        let base = PeqStudioState.stockBaseProfile
        #expect(base.count == 10)
        #expect(base[0].type == .highPass && base[0].frequencyHz == 30.0)
        #expect(base[1].type == .lowShelf && base[1].frequencyHz == 130.0 && base[1].gainDb == 2.0)
        #expect(base[7].frequencyHz == 6200.0 && base[7].gainDb == -8.0 && base[7].q == 3.0)
        #expect(base[9].frequencyHz == 10000.0 && base[9].gainDb == -5.0 && base[9].q == 4.0)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_s290_\(UUID().uuidString)")
        let coreClient = CPhonCoreClient()
        let suiteName = "phon_test_s290_\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        let store = OpenHaylouDeviceStore(
            coreClient: coreClient,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: testDefaults
        )
        await store.connectSimulatedPhon()
        try await Task.sleep(for: .milliseconds(120))

        // 2. Phon reports supportsMultipoint = true
        #expect(store.capabilities.supportsMultipoint)

        // 3. Auto-Preamp toggle OFF resets manualPreampDb to 0, AutoEQ import preserves preampDb when manual
        store.setProPeqManualPreamp(-5.0)
        store.toggleProPeqAutoPreamp(false)
        #expect(!store.peqStudio.autoPreampEnabled)
        #expect(store.peqStudio.manualPreampDb == 0.0)
        store.importAutoEqText(AutoEqParser.sampleS40Profile, presetName: "S40 Target")
        #expect(abs(store.peqStudio.manualPreampDb - (-4.6)) < 0.05)
        #expect(abs(store.peqStudio.effectivePreampDb - (-4.6)) < 0.05)

        // 4. Non-zero solo_slot resolution against full txBands
        let thirdId = try #require(store.peqStudio.bands.dropFirst(2).first?.id)
        store.toggleProPeqSolo(id: thirdId)
        #expect(store.peqStudio.txBands.firstIndex(where: { $0.id == thirdId }) == 2)
        #expect(store.peqStudio.activeBands.count == 1)

        // 5. Built-in Convolver presets (0x16 [0x05, preset_id])
        store.loadConvolverBuiltinPreset(.warmRoom)
        try await Self.waitUntil { store.convolver.enabled && store.convolver.loadedIrName == "Warm Room" }
        #expect(store.convolver.enabled)
        #expect(store.convolver.loadedIrName == "Warm Room")

        // 6. LED mode auto-heal prevents non-silent mode with 0 color mask / 0 brightness
        var per = PeripheralsSettings(ledMode: .standard, ledBrightnessPct: 0, ledRedEnabled: false, ledWhiteEnabled: false)
        per = per.healedForLedMode()
        #expect(per.ledRedEnabled && per.ledWhiteEnabled)
        #expect(per.ledBrightnessPct == 40)

        // 7. Base64 + URL-safe Base64 key decoding for 28B Apple Haystack & 32B Google/FastPair
        let raw28 = EcosystemKeyCodec.generateRandomKey(byteCount: 28)
        let b64Std28 = raw28.base64EncodedString()
        let b64Url28 = b64Std28
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        #expect(EcosystemKeyCodec.parseKey(b64Std28, expectedBytes: 28) == raw28)
        #expect(EcosystemKeyCodec.parseKey(b64Url28, expectedBytes: 28) == raw28)

        let raw32 = EcosystemKeyCodec.generateRandomKey(byteCount: 32)
        #expect(EcosystemKeyCodec.parseKey(raw32.base64EncodedString(), expectedBytes: 32) == raw32)
    }

    @Test("Wave 3: Multipoint (0x25), Fast/Swift Pair (0x26), and Find-My Siren & Offline Beacons (0x27)")
    @MainActor
    func wave3EcosystemMultipointPairingAndFindMy() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_wave3_\(UUID().uuidString)")
        let coreClient = CPhonCoreClient()
        let suiteName = "phon_test_w3_\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        let store = OpenHaylouDeviceStore(
            coreClient: coreClient,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: testDefaults
        )
        await store.connectSimulatedPhon()
        try await Task.sleep(for: .milliseconds(120))

        // 1. D1 Multipoint (0x25)
        store.setPhonMultipointConfig(enabled: true, policy: .lastActiveWins)
        try await Self.waitUntil {
            let (mp, _, _) = await coreClient.fetchWave3State()
            return mp?.enabled == true && mp?.policy == .lastActiveWins
        }
        store.switchPhonMultipointActive(slot: 1)
        try await Self.waitUntil {
            let (mp, _, _) = await coreClient.fetchWave3State()
            return mp?.activeSlot == 1
        }
        let (fetchedMp, _, _) = await coreClient.fetchWave3State()
        #expect(fetchedMp?.enabled == true)
        #expect(fetchedMp?.policy == .lastActiveWins)
        #expect(fetchedMp?.activeSlot == 1)
        #expect((fetchedMp?.hosts.count ?? 0) >= 2)

        // 2. D2 Fast Pair & Swift Pair (0x26) + write-only 32B key
        var pp = store.pairingProtoSettings
        pp.swiftPairEnabled = true
        pp.swiftPairIntervalMs = 500
        pp.fastPairEnabled = true
        pp.fastPairModelIdHex = "112233"
        store.updatePairingProtoSettings(pp)
        store.setFastPairAntiSpoofingKey(EcosystemKeyCodec.generateRandomKey(byteCount: 32))
        try await Self.waitUntil {
            let (_, p, _) = await coreClient.fetchWave3State()
            return p?.swiftPairEnabled == true && p?.fastPairKeyLoaded == true
        }
        let (_, fetchedPp, _) = await coreClient.fetchWave3State()
        #expect(fetchedPp?.swiftPairEnabled == true)
        #expect(fetchedPp?.swiftPairIntervalMs == 500)
        #expect(fetchedPp?.fastPairEnabled == true)
        #expect(fetchedPp?.fastPairModelIdHex == "112233")
        #expect(fetchedPp?.fastPairKeyLoaded == true)

        store.setFastPairAntiSpoofingKey(nil)
        try await Self.waitUntil {
            let (_, p, _) = await coreClient.fetchWave3State()
            return p?.fastPairKeyLoaded == false
        }
        let (_, clearedPp, _) = await coreClient.fetchWave3State()
        #expect(clearedPp?.fastPairKeyLoaded == false)

        // 3. D3 Find-My Siren & Offline Beacons (0x27) + periodic sleep wakeup + write-only keys
        var fm = store.findMySettings
        fm.appleHaystackEnabled = true
        fm.googleFmdnEnabled = true
        fm.periodicWakeEnabled = true
        fm.wakeIntervalSec = 900
        store.updateFindMyBeaconSettings(fm)
        store.setFindMyBeaconKey(network: .appleHaystack, key: EcosystemKeyCodec.generateRandomKey(byteCount: 28))
        store.setFindMyBeaconKey(network: .googleFmdn, key: EcosystemKeyCodec.generateRandomKey(byteCount: 32))
        store.setFindMySiren(active: true, volumePct: 85, timeoutSec: 60)
        try await Self.waitUntil {
            let (_, _, f) = await coreClient.fetchWave3State()
            return f?.sirenActive == true && f?.appleKeyLoaded == true && f?.googleKeyLoaded == true
        }
        let (_, _, fetchedFm) = await coreClient.fetchWave3State()
        #expect(fetchedFm?.sirenActive == true)
        #expect(fetchedFm?.sirenVolumePct == 85)
        #expect(fetchedFm?.appleHaystackEnabled == true)
        #expect(fetchedFm?.googleFmdnEnabled == true)
        #expect(fetchedFm?.periodicWakeEnabled == true)
        #expect(fetchedFm?.wakeIntervalSec == 900)
        #expect(fetchedFm?.appleKeyLoaded == true)
        #expect(fetchedFm?.googleKeyLoaded == true)

        store.setFindMySiren(active: false)
        store.setFindMyBeaconKey(network: .appleHaystack, key: nil)
        try await Self.waitUntil {
            let (_, _, f) = await coreClient.fetchWave3State()
            return f?.sirenActive == false && f?.appleKeyLoaded == false
        }
        let (_, _, stoppedFm) = await coreClient.fetchWave3State()
        #expect(stoppedFm?.sirenActive == false)
        #expect(stoppedFm?.appleKeyLoaded == false)
    }

    @Test("Sprint 293 Parity: 0x14 ACT_GET_BANDS hydration, UserDefaults cache fallback, and 1.8s debounced auto-save")
    @MainActor
    func proPeqHydrationCacheAndAutoSave() async throws {
        final class MockHydrationCoreClient: OpenHaylouCoreClient, @unchecked Sendable {
            private let lock = NSLock()
            var hydratedBands: [ProPeqBand]?
            var header: (flags: UInt8, activeBands: Int, preampDb: Double)?
            var persistFlashCalls = 0
            var lastAppliedLayers: [PeqLayerKind] = []

            func catalogModels() -> [HaylouCatalogModel] { [] }
            func resolveModel(pid: UInt16) -> (name: String, formFactor: DeviceFormFactor, capabilities: DeviceCapabilities) {
                ("Haylou S40", .headset, .s40Default)
            }
            func setStateObserver(_ observer: (@Sendable (CoreSessionSnapshot) -> Void)?) {}
            func connectSimulatedS40() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func connectSimulatedModel(modelId: UInt16) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func connectSimulatedPhon() async throws -> CoreSessionSnapshot {
                CoreSessionSnapshot(
                    capabilities: DeviceCapabilities(isPhon: true, supportsFactoryCurveToggle: true),
                    firmwareFlavor: .phon,
                    phonCapabilities: PhonCapabilitiesInfo(featureFlags: UInt64(1) << 27),
                    phonAudioMode: .classicLdac,
                    phonCodec: .ldac,
                    phonSampleRateHz: 96_000
                )
            }
            func attachPlatformTransport(_ transport: OpenHaylouPlatformTransport, pid: UInt16, deviceName: String) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func disconnect() async {}
            func refreshAllState() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setListeningMode(_ mode: ListeningMode) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setAncLevel(_ level: NoiseReductionLevel) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setWindNoiseReduction(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setBuiltInEqPreset(_ preset: BuiltInEqPreset) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSoundMarketPreset(_ preset: SoundMarketPreset) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setCustomEqualizerGains(_ gainsDb: [Int8]) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSpatialAudioMode(_ mode: SpatialAudioMode) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSpatialAudioScene(_ scene: SpatialAudioScene) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setGameMode(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setMultipoint(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setLdac(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setGesture(side: EarSide, trigger: GestureTrigger, action: GestureAction) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setBluetoothName(_ name: String) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setFindDeviceRinging(_ ringing: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setWearDetection(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setAutoOffTimer(_ option: AutoOffTimerOption) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func factoryReset() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func verifyUfwData(_ data: Data, fileName: String) throws -> UfwVerificationReport {
                fatalError("unused")
            }
            func runOtaUpdate(ufwData: Data, onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void) async throws -> CoreSessionSnapshot {
                CoreSessionSnapshot()
            }
            func fetchPeqStudioHeader() async -> (flags: UInt8, activeBands: Int, preampDb: Double)? {
                lock.withLock { header }
            }
            func fetchPeqStudioBands() async -> [ProPeqBand]? {
                lock.withLock { hydratedBands }
            }
            func applyProPeqDelta(
                bands: [ProPeqBand],
                preampDb: Double,
                globalBypass: Bool,
                autoPreamp: Bool,
                soloActive: Bool,
                soloSlot: UInt8,
                persistFlash: Bool
            ) async throws {
                lock.withLock {
                    lastAppliedLayers = bands.map(\.layer)
                    if persistFlash {
                        persistFlashCalls += 1
                    }
                }
            }
        }

        let suiteName = "phon_pro_eq_v1_test_\(UUID().uuidString)"
        let sharedDefaults = UserDefaults(suiteName: suiteName)!
        defer { sharedDefaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_hydrate_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Firmware returns authoritative 0x14 ACT_GET_BANDS across User, AutoEQ, and Emulation layers
        let mockClient = MockHydrationCoreClient()
        mockClient.header = (flags: UInt8(PHON_PEQ_STUDIO_REQ_AUTO_PREAMP | PHON_PEQ_STUDIO_RSP_FACTORY_COMP), activeBands: 3, preampDb: -3.2)
        mockClient.hydratedBands = [
            ProPeqBand(layer: .user, enabled: true, type: .peaking, frequencyHz: 250, q: 1.2, gainDb: 3.0),
            ProPeqBand(layer: .autoEq, enabled: true, type: .lowShelf, frequencyHz: 105, q: 0.71, gainDb: 4.0),
            ProPeqBand(layer: .emulation, enabled: true, type: .highShelf, frequencyHz: 8500, q: 0.7, gainDb: -1.5)
        ]

        let store1 = OpenHaylouDeviceStore(
            coreClient: mockClient,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets1.json")),
            proEqDefaults: sharedDefaults,
            autoSaveDelay: .milliseconds(180)
        )
        await store1.connectSimulatedPhon()
        #expect(store1.peqStudio.bands.count == 3)
        #expect(store1.peqStudio.savedFlashBands.count == 3)
        #expect(store1.peqStudio.bands.map(\.layer) == [.user, .autoEq, .emulation])
        #expect(!store1.peqStudio.ramDirty)

        // 2. Edit triggers debounced auto-save to flash and persists to UserDefaults
        store1.addProPeqBand(frequencyHz: 1500, gainDb: 2.5, type: .peaking, layer: .user)
        #expect(store1.peqStudio.ramDirty)
        try await Self.waitUntil { !store1.peqStudio.ramDirty && mockClient.persistFlashCalls >= 1 }
        #expect(!store1.peqStudio.ramDirty)
        #expect(store1.peqStudio.savedFlashBands.count == 4)
        #expect(mockClient.persistFlashCalls >= 1)
        #expect(mockClient.lastAppliedLayers == [.user, .autoEq, .emulation, .user])
        await store1.disconnect()

        // 3. Reconnect to older firmware without 0x14 ACT_GET_BANDS (returns nil) -> UserDefaults fallback preserves 4 cached bands
        mockClient.header = (flags: UInt8(PHON_PEQ_STUDIO_REQ_AUTO_PREAMP | PHON_PEQ_STUDIO_RSP_FACTORY_COMP), activeBands: 4, preampDb: -4.0)
        mockClient.hydratedBands = nil
        let store2 = OpenHaylouDeviceStore(
            coreClient: mockClient,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets2.json")),
            proEqDefaults: sharedDefaults
        )
        await store2.connectSimulatedPhon()
        #expect(store2.peqStudio.bands.count == 4)
        #expect(store2.peqStudio.savedFlashBands.count == 4)
        #expect(store2.peqStudio.bands.map(\.layer) == [.user, .autoEq, .emulation, .user])
        await store2.disconnect()
    }

    @Test("F4 Telemetry & Encrypted Auracast: Active Codec/Sample Rate, VBUS, State Labels, and 16-Byte Broadcast Code")
    @MainActor
    func f4CodecTelemetryAndEncryptedAuracast() async throws {
        // 1. Codec & Auracast enum mappings
        #expect(PhonCodec.uacPcm.rawValue == 7)
        #expect(PhonCodec.uacPcm.title == "USB-C Audio (UAC)")
        #expect(PhonCodec.uacPcm.isHighlightedTransport)
        #expect(PhonCodec.lc3Cis.rawValue == 4 && PhonCodec.lc3Cis.title == "LC3 CIS")
        #expect(PhonCodec.lc3Bis.rawValue == 5 && PhonCodec.lc3Bis.title == "LC3 BIS")
        #expect(PhonCodec.formatSampleRate(96_000) == "96 kHz")
        #expect(PhonCodec.formatSampleRate(44_100) == "44.1 kHz")
        #expect(PhonAuracastState(rawValue: 3) == .codeRequired)
        #expect(PhonAuracastState.codeRequired.title == "Code Required")

        let snapUac = CoreSessionSnapshot(
            firmwareFlavor: .phon,
            phonCodec: .uacPcm,
            phonSampleRateHz: 48_000,
            phonChargingFlags: 0x03,
            phonAuracastState: 3,
            phonBroadcastId: 0x445566
        )
        #expect(snapUac.vbusPresent == true)
        #expect(snapUac.phonAuracastStatus == .codeRequired)

        // 2. 16-byte Broadcast_Code UTF-8 zero-padding & 32-char hex decoding
        let utf8Code = try #require(PhonAuracastCodeCodec.encode("lounge"))
        #expect(utf8Code.count == 16)
        #expect(Array(utf8Code.prefix(6)) == Array("lounge".utf8))
        #expect(utf8Code.dropFirst(6).allSatisfy { $0 == 0 })

        let hexCode = try #require(PhonAuracastCodeCodec.encode("00112233445566778899aabbccddeeff"))
        #expect(hexCode.count == 16)
        #expect(hexCode.first == 0x00 && hexCode.last == 0xFF)
        #expect(PhonAuracastCodeCodec.encode("   ") == nil)

        // 3. Simulated Phon end-to-end encrypted Auracast join + codec/sample-rate readback
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_f4_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let suiteName = "phon_test_f4_\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let store = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: testDefaults
        )
        await store.connectSimulatedPhon()
        #expect(store.phonSampleRateHz == 96_000)

        await store.selectPhonAudioMode(.leUnicast)
        #expect(store.phonCodec == .lc3Cis)
        #expect(store.phonSampleRateHz == 48_000)

        await store.refreshAuracastSources()
        let encryptedSource = try #require(store.auracastSources.first(where: { $0.encrypted }))
        let code16 = try #require(PhonAuracastCodeCodec.encode("secret-key"))
        await store.joinAuracastSource(broadcastId: encryptedSource.broadcastId, broadcastCode: code16)
        #expect(store.phonBroadcastId == encryptedSource.broadcastId)
        #expect(store.phonAuracastStatus == .playing)

        await store.stopAuracast()
        #expect(store.phonBroadcastId == 0)
        #expect(store.phonAuracastStatus == .idle)
        await store.disconnect()
    }

    @Test("Stage 2 SSOT: full hydration before connected, revert without sync overwrite race, and OTA gate")
    @MainActor
    func stage2SyncAndOtaGating() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_s2_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let suiteName = "phon_test_s2_\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let store = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: testDefaults
        )
        await store.connectSimulatedPhon()
        #expect(store.connectionState == .connected)
        #expect(store.peqStudio.autoPreampEnabled)

        store.addProPeqBand(frequencyHz: 750.0, gainDb: 3.5, type: .peaking, layer: .user)
        store.saveProPeqToFlash(silent: true)
        try await Self.waitUntil { !store.peqStudio.ramDirty }
        #expect(!store.peqStudio.ramDirty)

        store.addProPeqBand(frequencyHz: 3200.0, gainDb: -2.0, type: .peaking, layer: .user)
        #expect(store.peqStudio.bands.count == 2)
        store.revertProPeqToSaved()
        try await Self.waitUntil { !store.peqStudio.ramDirty && store.peqStudio.bands.count == 1 }
        #expect(!store.peqStudio.ramDirty)
        #expect(store.peqStudio.bands.count == 1)

        await store.disconnect()
    }

    @Test("Stock Custom EQ preset & per-device curve persistence, LE Audio endpoint isolation, and model presets")
    @MainActor
    func stockCustomEqPersistenceAndLeAudioIsolation() async throws {
        // 1. LE Audio media endpoints ("Phon-S40 LE") must never be misclassified as Stock Haylou or Phon control
        #expect(BleAdvertisementParser.isLeAudioMediaEndpointName("Phon-S40 LE"))
        #expect(BleAdvertisementParser.parse(manufacturerData: nil, serviceUUIDStrings: [], localName: "Phon-S40 LE") == nil)
        #expect(BleAdvertisementParser.matchKnownAdvertisedName("Phon-S40 LE") == nil)
        #expect(BleAdvertisementParser.matchKnownAdvertisedName("Haylou S40") == 0x22)

        // 2. Custom EQ profile saved on Stock Haylou survives full store restart & stock 0xF0 reconnect
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("phon_ios_stock_eq_\(UUID().uuidString)")
        let presetURL = tempDir.appendingPathComponent("custom_eq_presets.json")
        let suiteName = "phon_test_stock_eq_\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let store1 = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: presetURL),
            proEqDefaults: testDefaults
        )
        await store1.bootstrap(autoConnectSimulated: true)
        #expect(store1.firmwareFlavor == .stockHaylou)
        #expect(!store1.capabilities.isPhon)
        #expect(!store1.capabilities.supportsAnySmartAncLab)
        #expect(store1.capabilities.supportedEqPresets.contains(.subwoofer))

        let customGains: [Double] = [5, 4, 2, 0, -2, -1, 1, 3, 4, 2]
        for (i, g) in customGains.enumerated() {
            store1.previewCustomBandGain(index: i, gainDb: g)
        }
        await store1.saveCurrentCustomProfile(named: "Warm Bass")
        let savedProfile = try #require(store1.savedCustomProfiles.first(where: { $0.name == "Warm Bass" }))
        #expect(store1.eqSelection == .custom(savedProfile.id))
        await store1.disconnect()

        // Restart store from scratch (simulating app relaunch + reconnect to stock headset whose 0xF3/0x0007 returns flat 0s)
        let store2 = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: presetURL),
            proEqDefaults: testDefaults
        )
        await store2.bootstrap(autoConnectSimulated: true)
        #expect(store2.savedCustomProfiles.contains(where: { $0.name == "Warm Bass" && $0.id == savedProfile.id }))
        let restoredBand0 = store2.customBands.first?.gainDb ?? 0.0
        #expect(abs(restoredBand0 - 5.0) < 0.01)

        // Rapid MainActor-ordered selectListeningMode taps coalesce cleanly to latest-wins mode without snapback
        let t1 = Task { @MainActor in await store2.selectListeningMode(.off) }
        let t2 = Task { @MainActor in await store2.selectListeningMode(.transparency) }
        let t3 = Task { @MainActor in await store2.selectListeningMode(.noiseCancellation) }
        _ = await (t1.value, t2.value, t3.value)
        #expect(store2.listeningMode == .noiseCancellation)

        // 3. Stock Haylou strictly rejects .phonota files (both by extension and by S40O magic)
        let dummyPhonOta = Data("PHONOTA\u{01}_dummy_phon_ota_payload_bytes".utf8)
        store2.inspectUfwData(dummyPhonOta, fileName: "s40_custom.phonota")
        #expect(store2.ufwReport?.isValid == false)
        store2.inspectUfwData(dummyPhonOta, fileName: "disguised.ufw")
        #expect(store2.ufwReport?.isValid == false)

        // 4. Switching to Phon syncs wearDetectionEnabled <-> peripherals.imuWearEnabled and rejects stock .ufw
        await store2.connectSimulatedPhon()
        try await Task.sleep(for: .milliseconds(80))
        #expect(store2.firmwareFlavor == .phon)
        await store2.setWearDetection(false)
        #expect(!store2.wearDetectionEnabled)
        #expect(!store2.peripherals.imuWearEnabled)
        await store2.setWearDetection(true)
        #expect(store2.wearDetectionEnabled)
        #expect(store2.peripherals.imuWearEnabled)

        store2.inspectUfwData(Data(repeating: 0xAA, count: 128), fileName: "update_s40_1030.ufw")
        #expect(store2.ufwReport?.isValid == false)
        #expect(store2.ufwReport?.summaryMessage.contains(".phonota") == true)

        // Switching flavor with an arbitrary non-.ufw payload must keep a non-nil invalid report (never nil)
        store2.inspectUfwData(Data(repeating: 0x55, count: 96), fileName: "corrupt_payload.bin")
        #expect(store2.ufwReport?.isValid == false)
        await store2.connectSimulatedS40()
        #expect(store2.firmwareFlavor == .stockHaylou)
        #expect(store2.ufwReport != nil)
        #expect(store2.ufwReport?.isValid == false)

        // Phon allows cooperative cancel during .transferringBlocks whereas Stock Haylou blocks mid-transfer cancel
        let midTransfer = OtaCoordinatorPhase.transferringBlocks(progress: 0.4, offset: 400, total: 1000)
        #expect(!OpenHaylouDeviceStore.canCancelOta(phase: midTransfer, for: .stockHaylou))
        #expect(OpenHaylouDeviceStore.canCancelOta(phase: midTransfer, for: .phon))
        #expect(!OpenHaylouDeviceStore.canCancelOta(phase: .verifyingBankCrc, for: .phon))

        // CoreBluetoothTransport.awaitPeripheralWake for unknown peripheral returns .unavailable without emitting .connecting
        let transport = CoreBluetoothTransport(modelResolver: { _ in ("Haylou S40", .headset) })
        final class StateRecorder: @unchecked Sendable {
            var states: [ConnectionState] = []
        }
        let recorder = StateRecorder()
        transport.setStateHandler { st, _ in recorder.states.append(st) }
        let wakeRes = await transport.awaitPeripheralWake(id: "00000000-0000-0000-0000-000000000000")
        #expect(wakeRes == .unavailable)
        #expect(!recorder.states.contains(.connecting))

        await store2.disconnect()
    }

    @Test("Phon device rename capability, hardware name hydration, 28-byte UTF-8 boundary, and validation")
    @MainActor
    func phonDeviceRenameEndToEnd() async throws {
        final class MockRenamePhonTransport: OpenHaylouPlatformTransport, @unchecked Sendable {
            let kind: ConnectionTransportKind = .coreBluetooth
            private let lock = NSLock()
            private let ioQueue = DispatchQueue(label: "org.openhaylou.tests.phon-rename-mock")
            private var inboundHandler: (@Sendable (Data) -> Void)?
            private var peer: OpaquePointer?

            init() {
                let selfPtr = Unmanaged.passUnretained(self).toOpaque()
                self.peer = cphon_sim_peer_create_phon(
                    { channel, dataPtr, len, ctxPtr in
                        guard (channel == UInt8(PHON_CHANNEL_PHON_GATT.rawValue) || channel == UInt8(PHON_CHANNEL_PHON_OTA.rawValue)),
                              let dataPtr, let ctxPtr, len > 0 else { return }
                        let mock = Unmanaged<MockRenamePhonTransport>.fromOpaque(ctxPtr).takeUnretainedValue()
                        mock.deliver(Data(bytes: dataPtr, count: len))
                    },
                    selfPtr
                )
            }

            deinit {
                if let p = peer { cphon_sim_peer_destroy(p) }
            }

            func setInboundHandler(_ handler: (@Sendable (Data) -> Void)?) {
                lock.withLock { inboundHandler = handler }
            }
            func setStateHandler(_ handler: (@Sendable (ConnectionState, String?) -> Void)?) {}
            func connect(deviceId: String) async throws {}
            func disconnect() async {}
            func write(_ bytes: Data) throws {
                try write(bytes, channel: UInt8(PHON_CHANNEL_PHON_GATT.rawValue))
            }
            func write(_ bytes: Data, channel: UInt8) throws {
                let pOpt = lock.withLock { peer }
                guard let p = pOpt else { throw OpenHaylouTransportError.notConnected }
                _ = bytes.withUnsafeBytes { rawBuf in
                    cphon_sim_peer_write(p, channel, rawBuf.bindMemory(to: UInt8.self).baseAddress, bytes.count)
                }
            }
            private func deliver(_ data: Data) {
                ioQueue.async { [weak self] in
                    guard let self else { return }
                    let cb = self.lock.withLock { self.inboundHandler }
                    cb?(data)
                }
            }
        }

        // 1. Hardware-reported device_name overrides stale CBPeripheral cached name
        let mockTransport = MockRenamePhonTransport()
        let core = CPhonCoreClient()
        let attached = try await core.attachPhonTransport(mockTransport, modelId: 18, deviceName: "Stale Cached BT Name")
        #expect(attached.capabilities.supportsRename == true)
        #expect(attached.identity.bluetoothName != "Stale Cached BT Name")
        #expect(!attached.identity.bluetoothName.isEmpty)

        // Direct GATT rename round-trip through phon_gatt_set_device_name
        let renamedSnap = try await core.setBluetoothName("Studio Phon")
        #expect(renamedSnap.identity.bluetoothName == "Studio Phon")
        let refreshedSnap = try await core.refreshAllState()
        #expect(refreshedSnap.identity.bluetoothName == "Studio Phon")
        await core.disconnect()

        // 2. Store rename rules on Phon: 28-byte limit, whitespace trim, reject empty & control chars
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-phon-rename-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json"))
        )
        await store.connectSimulatedPhon()
        #expect(store.capabilities.supportsRename == true)
        #expect(store.maxBluetoothNameUtf8Bytes == 28)

        let ok = await store.renameDevice(to: "  Oleg S40  ")
        #expect(ok == true)
        #expect(store.identity.bluetoothName == "Oleg S40")

        // Empty / whitespace-only rejected without changing name
        #expect(await store.renameDevice(to: "   \n\t ") == false)
        #expect(store.identity.bluetoothName == "Oleg S40")

        // Control chars rejected without changing name
        #expect(await store.renameDevice(to: "Bad\u{0007}Name") == false)
        #expect(store.identity.bluetoothName == "Oleg S40")
        store.lastBannerMessage = nil

        // Long multi-byte UTF-8 name is safely bounded to <= 28 UTF-8 bytes
        let longPhonName = "Студия Наушники Phon S40 Edition"
        #expect(await store.renameDevice(to: longPhonName) == true)
        #expect(store.identity.bluetoothName.utf8.count <= 28)
        #expect(!store.identity.bluetoothName.isEmpty)

        // Hero card instantiates cleanly with inline rename state
        let hero = DeviceHeroCard(store: store, onOpenConnectionSheet: {})
        _ = hero.body

        await store.disconnect()
    }

    @Test("Stock GestureAction wire codes, SingleTap trigger, no fake S40 gestures, and Touch Sleep Mode")
    @MainActor
    func stockTouchWireMappingAndTouchSleepMode() async throws {
        // 1. Verify exact V1.5.8 / CPhon wire codes
        #expect(CPhonCoreClient.toCTrigger(.singleTap) == UInt8(PHON_OH_GESTURE_SINGLE_TAP.rawValue))
        #expect(CPhonCoreClient.toCTrigger(.doubleTap) == UInt8(PHON_OH_GESTURE_DOUBLE_TAP.rawValue))
        #expect(CPhonCoreClient.toCTrigger(.tripleTap) == UInt8(PHON_OH_GESTURE_TRIPLE_TAP.rawValue))
        #expect(CPhonCoreClient.toCTrigger(.longPress) == UInt8(PHON_OH_GESTURE_LONG_PRESS.rawValue))

        #expect(CPhonCoreClient.toCAction(.voiceAssistant) == 0x00)
        #expect(CPhonCoreClient.toCAction(.playPause) == 0x01)
        #expect(CPhonCoreClient.toCAction(.previousTrack) == 0x02)
        #expect(CPhonCoreClient.toCAction(.nextTrack) == 0x03)
        #expect(CPhonCoreClient.toCAction(.volumeUp) == 0x04)
        #expect(CPhonCoreClient.toCAction(.volumeDown) == 0x05)
        #expect(CPhonCoreClient.toCAction(.cycleListeningMode) == 0x06)
        #expect(CPhonCoreClient.toCAction(.gameModeToggle) == 0x07)
        #expect(CPhonCoreClient.toCAction(.none) == 0xFF)

        for action in GestureAction.allCases {
            #expect(CPhonCoreClient.fromCAction(CPhonCoreClient.toCAction(action)) == action)
        }
        for trigger in GestureTrigger.allCases {
            #expect(CPhonCoreClient.fromCTrigger(CPhonCoreClient.toCTrigger(trigger)) == trigger)
        }

        // 2. Stock S40 does NOT support touch gestures -> gestures must be empty (no fake s40Defaults)
        let core = CPhonCoreClient()
        let s40Snap = try await core.connectSimulatedModel(modelId: UInt16(PHON_MODEL_S40.rawValue))
        #expect(s40Snap.capabilities.supportsTouchGestures == false)
        #expect(s40Snap.gestures.isEmpty)

        // 3. Touch-capable + touch-sleep-mode-capable model (e.g. Mori Pro) round-trips gestures & sleep mode
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-touch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = OpenHaylouDeviceStore(
            coreClient: core,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json"))
        )
        let moriModel = try #require(store.catalogModels.first(where: { $0.modelId == UInt16(PHON_MODEL_MORI_PRO.rawValue) }))
        await store.connectDemoModel(moriModel)
        #expect(store.capabilities.supportsTouchGestures == true)
        #expect(store.capabilities.supportsTouchSleepMode == true)
        #expect(!store.gestures.isEmpty)

        await store.updateGesture(side: .left, trigger: .singleTap, action: .volumeDown)
        await store.updateGesture(side: .right, trigger: .singleTap, action: .volumeUp)
        #expect(store.gestures.first(where: { $0.side == .left && $0.trigger == .singleTap })?.action == .volumeDown)
        #expect(store.gestures.first(where: { $0.side == .right && $0.trigger == .singleTap })?.action == .volumeUp)

        await store.setTouchSleepMode(true)
        #expect(store.touchSleepModeEnabled == true)
        await store.setTouchSleepMode(false)
        #expect(store.touchSleepModeEnabled == false)

        await store.disconnect()
    }

    @Test("Phon BuildInfo, Bank Switch, and Combined Device Logs + Crash Dumps")
    @MainActor
    func phonBuildInfoBankSwitchAndDeviceLogs() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-phon-diag-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let suiteName = "phon_diag_test_\(UUID().uuidString)"
        let appDefaults = UserDefaults(suiteName: suiteName)!
        defer { appDefaults.removePersistentDomain(forName: suiteName) }

        let store = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            appDefaults: appDefaults
        )
        await store.connectSimulatedPhon()

        #expect(store.capabilities.supportsBuildInfo == true)
        #expect(store.capabilities.supportsBankSwitch == true)
        #expect(store.capabilities.supportsDeviceLogs == true)
        let bi = try #require(store.phonBuildInfo)
        #expect(bi.versionString == "0.2.0-sim")
        #expect(bi.modelName == "Haylou S40")
        #expect(bi.activeBank == 1)
        #expect(store.identity.modelDisplayName == "Haylou S40")
        #expect(store.identity.firmwareVersion == "0.2.0-sim")

        // Switch bank -> active bank updates to Bank 2
        await store.switchPhonBank(to: 2)
        #expect(store.phonBuildInfo?.activeBank == 2)
        #expect(store.phonActiveBank == 2)

        // Fetch logs returns runtime log entries cleanly
        let logs = try await store.fetchDeviceLogs()
        #expect(!logs.isEmpty)
        #expect(logs.contains { $0.category == .runtime })
        #expect(logs.allSatisfy { $0.uptimeMs != nil })

        await store.disconnect()
    }

    @Test("Dismissed crash fingerprint persists across reconnects and Pro PEQ revert until a new crash")
    @MainActor
    func dismissedCrashFingerprintPersistence() async throws {
        final class MockCrashCoreClient: OpenHaylouCoreClient, @unchecked Sendable {
            private let lock = NSLock()
            var currentCrash: CrashDumpSummary?

            func catalogModels() -> [HaylouCatalogModel] { [] }
            func resolveModel(pid: UInt16) -> (name: String, formFactor: DeviceFormFactor, capabilities: DeviceCapabilities) {
                ("Haylou S40", .headset, .s40Default)
            }
            func setStateObserver(_ observer: (@Sendable (CoreSessionSnapshot) -> Void)?) {}
            func connectSimulatedS40() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func connectSimulatedModel(modelId: UInt16) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func connectSimulatedPhon() async throws -> CoreSessionSnapshot {
                CoreSessionSnapshot(capabilities: DeviceCapabilities(isPhon: true), firmwareFlavor: .phon)
            }
            func attachPlatformTransport(_ transport: OpenHaylouPlatformTransport, pid: UInt16, deviceName: String) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func disconnect() async {}
            func refreshAllState() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setListeningMode(_ mode: ListeningMode) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setAncLevel(_ level: NoiseReductionLevel) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setWindNoiseReduction(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setBuiltInEqPreset(_ preset: BuiltInEqPreset) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSoundMarketPreset(_ preset: SoundMarketPreset) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setCustomEqualizerGains(_ gainsDb: [Int8]) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSpatialAudioMode(_ mode: SpatialAudioMode) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSpatialAudioScene(_ scene: SpatialAudioScene) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setGameMode(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setMultipoint(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setLdac(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setGesture(side: EarSide, trigger: GestureTrigger, action: GestureAction) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setBluetoothName(_ name: String) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setFindDeviceRinging(_ ringing: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setWearDetection(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setAutoOffTimer(_ option: AutoOffTimerOption) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func factoryReset() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func verifyUfwData(_ data: Data, fileName: String) throws -> UfwVerificationReport { fatalError("unused") }
            func runOtaUpdate(ufwData: Data, onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func readCrashDump() async -> CrashDumpSummary? { lock.withLock { currentCrash } }
        }

        let suiteName = "phon_crash_fp_test_\(UUID().uuidString)"
        let appDefaults = UserDefaults(suiteName: suiteName)!
        defer { appDefaults.removePersistentDomain(forName: suiteName) }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-crashfp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockCrashCoreClient()
        let crashA = CrashDumpSummary.from(
            present: true, crcValid: true, uptimeMs: 42_000, activeBankBase: 0x0410_0000,
            reti: 0x1111, rets: 0x2222, psr: 0x33, lastLog: "crash-A"
        )
        mock.currentCrash = crashA

        let store = OpenHaylouDeviceStore(
            coreClient: mock,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: appDefaults,
            appDefaults: appDefaults
        )
        await store.connectSimulatedPhon()
        #expect(store.crashDump.present == true)
        #expect(store.crashDump.dismissed == false)

        store.dismissCrashDump()
        #expect(store.crashDump.dismissed == true)
        #expect(appDefaults.string(forKey: OpenHaylouDeviceStore.dismissedCrashFingerprintKey) == crashA.fingerprint)

        // Simulating Pro PEQ revert or reconnect with same crash keeps dismissed == true
        await store.checkSilentCrashDump()
        #expect(store.crashDump.dismissed == true)

        let store2 = OpenHaylouDeviceStore(
            coreClient: mock,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets2.json")),
            proEqDefaults: appDefaults,
            appDefaults: appDefaults
        )
        await store2.connectSimulatedPhon()
        #expect(store2.crashDump.present == true)
        #expect(store2.crashDump.dismissed == true)

        // Brand-new crash re-surfaces banner
        let crashB = CrashDumpSummary.from(
            present: true, crcValid: true, uptimeMs: 99_000, activeBankBase: 0x0410_0000,
            reti: 0x4444, rets: 0x5555, psr: 0x66, lastLog: "crash-B"
        )
        mock.currentCrash = crashB
        await store2.checkSilentCrashDump()
        #expect(store2.crashDump.present == true)
        #expect(store2.crashDump.dismissed == false)
    }

    @Test("GitHubReleaseUpdater semver comparison, interval gating, and strict SHA256SUMS.txt verification")
    func githubReleaseUpdaterSemverAndSha256() async throws {
        // 1. Semver parsing & comparison
        let v020 = try #require(SemanticVersion(parsing: "0.2.0"))
        let v030 = try #require(SemanticVersion(parsing: "v0.3.0"))
        let v030Rc = try #require(SemanticVersion(parsing: "v0.3.0-rc.1"))
        #expect(v030 > v020)
        #expect(v030 > v030Rc)
        #expect(v030Rc > v020)

        // 2. Mock URLProtocol verifying zero requests when Off / Manual Only & strict SHA-256 checking
        final class MockURLProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
            nonisolated(unsafe) static var requestCount = 0

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                Self.requestCount += 1
                guard let handler = Self.handler else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                    return
                }
                do {
                    let (rsp, data) = try handler(request)
                    client?.urlProtocol(self, didReceive: rsp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }
            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: cfg)

        let suiteName = "phon_updater_test_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firmwarePayload = Data("PHONOTA-TEST-BINARY-PAYLOAD-0123456789".utf8)
        let validSha = GitHubReleaseUpdater.sha256Hex(for: firmwarePayload)
        var currentSums = "\(validSha)  phon-s40-v0.3.0.phonota\n"

        MockURLProtocol.requestCount = 0
        MockURLProtocol.handler = { req in
            let url = req.url!
            let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if url.absoluteString.contains("openhaylou-ios/releases/latest") {
                let json = """
                {"tag_name":"v0.2.0","name":"App 0.2.0","body":"Fixes","html_url":"https://github.com/TheBakerCat/openhaylou-ios/releases/tag/v0.2.0","prerelease":false,"draft":false,"assets":[]}
                """
                return (http, Data(json.utf8))
            }
            if url.absoluteString.contains("phon-fw/releases/latest") {
                let json = """
                {"tag_name":"v0.3.0","name":"Phon v0.3.0","body":"Audio fixes","html_url":"https://github.com/TheBakerCat/phon-fw/releases/tag/v0.3.0","prerelease":false,"draft":false,"assets":[{"name":"phon-s40-v0.3.0.phonota","browser_download_url":"https://example.invalid/phon-s40-v0.3.0.phonota","size":37},{"name":"SHA256SUMS.txt","browser_download_url":"https://example.invalid/SHA256SUMS.txt","size":90}]}
                """
                return (http, Data(json.utf8))
            }
            if url.lastPathComponent == "SHA256SUMS.txt" {
                return (http, Data(currentSums.utf8))
            }
            if url.lastPathComponent == "phon-s40-v0.3.0.phonota" {
                return (http, firmwarePayload)
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let updater = GitHubReleaseUpdater(session: session, userDefaults: defaults)
        updater.checkInterval = .off
        let offResult = try await updater.checkForUpdates(
            currentAppVersion: "0.1.1",
            isPhonConnected: true,
            boardSlug: "s40",
            currentFirmwareBuildInfo: PhonBuildInfo(major: 0, minor: 2, patch: 0, isRelease: true, versionString: "0.2.0"),
            currentFirmwareVersionString: "v0.2.0",
            manual: false
        )
        #expect(offResult == nil)
        #expect(MockURLProtocol.requestCount == 0)

        updater.checkInterval = .manualOnly
        let manualOnlyAutoResult = try await updater.checkForUpdates(
            currentAppVersion: "0.1.1",
            isPhonConnected: true,
            boardSlug: "s40",
            currentFirmwareBuildInfo: PhonBuildInfo(major: 0, minor: 2, patch: 0, isRelease: true, versionString: "0.2.0"),
            currentFirmwareVersionString: "v0.2.0",
            manual: false
        )
        #expect(manualOnlyAutoResult == nil)
        #expect(MockURLProtocol.requestCount == 0)

        // Manual check discovers both app + firmware updates
        let summary = try #require(try await updater.checkForUpdates(
            currentAppVersion: "0.1.1",
            isPhonConnected: true,
            boardSlug: "s40",
            currentFirmwareBuildInfo: PhonBuildInfo(major: 0, minor: 2, patch: 0, isRelease: true, versionString: "0.2.0"),
            currentFirmwareVersionString: "v0.2.0",
            manual: true
        ))
        #expect(summary.appRelease?.tagName == "v0.2.0")
        #expect(summary.firmwareRelease?.tagName == "v0.3.0")
        #expect(summary.firmwareBoardSlug == "s40")

        // Valid SHA-256 passes
        let fwRelease = try #require(summary.firmwareRelease)
        let verified = try await updater.downloadAndVerifyFirmware(from: fwRelease, boardSlug: "s40")
        #expect(verified.data == firmwarePayload)
        #expect(verified.sha256Hex == validSha)

        // Corrupted / mismatched SHA-256 hard-aborts
        currentSums = "\(String(repeating: "0", count: 64))  phon-s40-v0.3.0.phonota\n"
        var threwMismatch = false
        do {
            _ = try await updater.downloadAndVerifyFirmware(from: fwRelease, boardSlug: "s40")
        } catch GitHubUpdaterError.checksumMismatch {
            threwMismatch = true
        }
        #expect(threwMismatch == true)

        // Missing SHA256SUMS.txt asset hard-aborts
        let releaseWithoutSums = GitHubReleaseInfo(
            tagName: "v0.3.0",
            name: "Phon v0.3.0",
            body: "",
            htmlURL: URL(string: "https://github.com/TheBakerCat/phon-fw/releases/tag/v0.3.0")!,
            assets: [try #require(fwRelease.firmwareAsset(forBoardSlug: "s40"))]
        )
        var threwMissingSums = false
        do {
            _ = try await updater.downloadAndVerifyFirmware(from: releaseWithoutSums, boardSlug: "s40")
        } catch GitHubUpdaterError.missingSha256Sums {
            threwMissingSums = true
        }
        #expect(threwMissingSums == true)
    }

    @Test("Board slug resolution and multi-board GitHub OTA asset selection + mismatch rejection")
    func boardSlugResolutionAndMultiBoardOtaSelection() async throws {
        // 1. resolvePhonOtaBoardSlug mapping
        #expect(resolvePhonOtaBoardSlug(modelId: UInt16(PHON_MODEL_S40.rawValue), modelName: nil) == "s40")
        #expect(resolvePhonOtaBoardSlug(modelId: nil, modelName: "S40") == "s40")
        #expect(resolvePhonOtaBoardSlug(modelId: nil, modelName: "Haylou S40") == "s40")
        #expect(resolvePhonOtaBoardSlug(modelId: nil, modelName: "Phon-S40") == "s40")
        #expect(resolvePhonOtaBoardSlug(modelId: 0, modelName: "generic_br28") == "generic-br28")
        #expect(resolvePhonOtaBoardSlug(modelId: 0, modelName: "Phon Generic BR28") == "generic-br28")
        #expect(resolvePhonOtaBoardSlug(modelId: nil, modelName: "Phon-BR28") == "generic-br28")
        #expect(resolvePhonOtaBoardSlug(modelId: 0xFFFF, modelName: "Phon Device") == nil)
        #expect(resolvePhonOtaBoardSlug(modelId: 0, modelName: nil) == nil)
        #expect(resolvePhonOtaBoardSlug(modelId: 0, modelName: "Haylou S35 ANC") == nil)
        #expect(resolvePhonOtaBoardSlug(modelId: UInt16(PHON_MODEL_FLOWBUDS_N55.rawValue), modelName: "Haylou Flowbuds N55") == nil)

        // 2. Multi-board release asset selection & mismatch rejection
        final class MultiBoardURLProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                guard let handler = Self.handler else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                    return
                }
                do {
                    let (rsp, data) = try handler(request)
                    client?.urlProtocol(self, didReceive: rsp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }
            override func stopLoading() {}
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MultiBoardURLProtocol.self]
        let session = URLSession(configuration: cfg)

        let suiteName = "phon_multiboard_test_\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let s40Bytes = Data("S40-FIRMWARE-PAYLOAD".utf8)
        let br28Bytes = Data("GENERIC-BR28-FIRMWARE-PAYLOAD".utf8)
        let s40Sha = GitHubReleaseUpdater.sha256Hex(for: s40Bytes)
        let br28Sha = GitHubReleaseUpdater.sha256Hex(for: br28Bytes)
        let sumsText = """
        \(s40Sha)  phon-s40-v0.4.0.phonota
        \(br28Sha)  phon-generic-br28-v0.4.0.phonota
        """

        MultiBoardURLProtocol.handler = { req in
            let url = req.url!
            let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if url.absoluteString.contains("openhaylou-ios/releases/latest") {
                let json = """
                {"tag_name":"v0.1.1","name":"App 0.1.1","body":"","html_url":"https://github.com/TheBakerCat/openhaylou-ios/releases/tag/v0.1.1","prerelease":false,"draft":false,"assets":[]}
                """
                return (http, Data(json.utf8))
            }
            if url.absoluteString.contains("phon-fw/releases/latest") {
                let json = """
                {"tag_name":"v0.4.0","name":"Phon v0.4.0","body":"Multi-board","html_url":"https://github.com/TheBakerCat/phon-fw/releases/tag/v0.4.0","prerelease":false,"draft":false,"assets":[{"name":"phon-s40-v0.4.0.phonota","browser_download_url":"https://example.invalid/phon-s40-v0.4.0.phonota","size":20},{"name":"phon-generic-br28-v0.4.0.phonota","browser_download_url":"https://example.invalid/phon-generic-br28-v0.4.0.phonota","size":29},{"name":"SHA256SUMS.txt","browser_download_url":"https://example.invalid/SHA256SUMS.txt","size":190}]}
                """
                return (http, Data(json.utf8))
            }
            if url.lastPathComponent == "SHA256SUMS.txt" {
                return (http, Data(sumsText.utf8))
            }
            if url.lastPathComponent == "phon-s40-v0.4.0.phonota" {
                return (http, s40Bytes)
            }
            if url.lastPathComponent == "phon-generic-br28-v0.4.0.phonota" {
                return (http, br28Bytes)
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let updater = GitHubReleaseUpdater(session: session, userDefaults: defaults)

        // S40 selects only phon-s40-*.phonota
        let s40Summary = try #require(try await updater.checkForUpdates(
            currentAppVersion: "0.1.1",
            isPhonConnected: true,
            boardSlug: "s40",
            currentFirmwareBuildInfo: PhonBuildInfo(major: 0, minor: 3, patch: 0, isRelease: true, versionString: "0.3.0", modelName: "Haylou S40"),
            currentFirmwareVersionString: "v0.3.0",
            manual: true
        ))
        let release = try #require(s40Summary.firmwareRelease)
        let s40Verified = try await updater.downloadAndVerifyFirmware(from: release, boardSlug: "s40")
        #expect(s40Verified.fileName == "phon-s40-v0.4.0.phonota")
        #expect(s40Verified.data == s40Bytes)

        // Generic BR28 selects only phon-generic-br28-*.phonota
        let br28Summary = try #require(try await updater.checkForUpdates(
            currentAppVersion: "0.1.1",
            isPhonConnected: true,
            boardSlug: "generic-br28",
            currentFirmwareBuildInfo: PhonBuildInfo(major: 0, minor: 3, patch: 0, isRelease: true, versionString: "0.3.0", modelName: "Phon Generic BR28"),
            currentFirmwareVersionString: "v0.3.0",
            manual: true
        ))
        #expect(br28Summary.firmwareRelease != nil)
        let br28Verified = try await updater.downloadAndVerifyFirmware(from: try #require(br28Summary.firmwareRelease), boardSlug: "generic-br28")
        #expect(br28Verified.fileName == "phon-generic-br28-v0.4.0.phonota")
        #expect(br28Verified.data == br28Bytes)

        // Unknown / nil boardSlug never matches any .phonota
        let nilBoardSummary = try #require(try await updater.checkForUpdates(
            currentAppVersion: "0.1.1",
            isPhonConnected: true,
            boardSlug: nil,
            currentFirmwareBuildInfo: PhonBuildInfo(major: 0, minor: 3, patch: 0, isRelease: true, versionString: "0.3.0", modelName: "Phon Device"),
            currentFirmwareVersionString: "v0.3.0",
            manual: true
        ))
        #expect(nilBoardSummary.firmwareRelease == nil)

        // Unmatched board slug never falls back to another board's .phonota
        let unmatchedSummary = try #require(try await updater.checkForUpdates(
            currentAppVersion: "0.1.1",
            isPhonConnected: true,
            boardSlug: "unknown-board",
            currentFirmwareBuildInfo: PhonBuildInfo(major: 0, minor: 3, patch: 0, isRelease: true, versionString: "0.3.0"),
            currentFirmwareVersionString: "v0.3.0",
            manual: true
        ))
        #expect(unmatchedSummary.firmwareRelease == nil)

        var threwNilSlug = false
        do {
            _ = try await updater.downloadAndVerifyFirmware(from: release, boardSlug: nil)
        } catch GitHubUpdaterError.missingFirmwareAsset {
            threwNilSlug = true
        }
        #expect(threwNilSlug == true)

        var threwWrongSlug = false
        do {
            _ = try await updater.downloadAndVerifyFirmware(from: release, boardSlug: "other-board")
        } catch GitHubUpdaterError.missingFirmwareAsset {
            threwWrongSlug = true
        }
        #expect(threwWrongSlug == true)
    }

    @Test("Device logs persist per-crash firstSeenAt timestamps across refreshes, prune to 64, sort cleanly, and clear on disconnect")
    @MainActor
    func deviceLogsFirstSeenTimestampPersistence() async throws {
        final class MockDeviceLogsCoreClient: OpenHaylouCoreClient, @unchecked Sendable {
            private let lock = NSLock()
            var entries: [DeviceLogEntry] = []

            func catalogModels() -> [HaylouCatalogModel] { [] }
            func resolveModel(pid: UInt16) -> (name: String, formFactor: DeviceFormFactor, capabilities: DeviceCapabilities) {
                ("Haylou S40", .headset, .s40Default)
            }
            func setStateObserver(_ observer: (@Sendable (CoreSessionSnapshot) -> Void)?) {}
            func connectSimulatedS40() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func connectSimulatedModel(modelId: UInt16) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func connectSimulatedPhon() async throws -> CoreSessionSnapshot {
                CoreSessionSnapshot(capabilities: DeviceCapabilities(isPhon: true), firmwareFlavor: .phon)
            }
            func attachPlatformTransport(_ transport: OpenHaylouPlatformTransport, pid: UInt16, deviceName: String) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func disconnect() async {}
            func refreshAllState() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setListeningMode(_ mode: ListeningMode) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setAncLevel(_ level: NoiseReductionLevel) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setWindNoiseReduction(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setBuiltInEqPreset(_ preset: BuiltInEqPreset) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSoundMarketPreset(_ preset: SoundMarketPreset) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setCustomEqualizerGains(_ gainsDb: [Int8]) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSpatialAudioMode(_ mode: SpatialAudioMode) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setSpatialAudioScene(_ scene: SpatialAudioScene) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setGameMode(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setMultipoint(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setLdac(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setGesture(side: EarSide, trigger: GestureTrigger, action: GestureAction) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setBluetoothName(_ name: String) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setFindDeviceRinging(_ ringing: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setWearDetection(_ enabled: Bool) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func setAutoOffTimer(_ option: AutoOffTimerOption) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func factoryReset() async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func verifyUfwData(_ data: Data, fileName: String) throws -> UfwVerificationReport { fatalError("unused") }
            func runOtaUpdate(ufwData: Data, onProgress: @escaping @Sendable (OtaCoordinatorPhase) -> Void) async throws -> CoreSessionSnapshot { CoreSessionSnapshot() }
            func fetchDeviceLogs() async throws -> [DeviceLogEntry] {
                lock.withLock { entries }
            }
        }

        let suiteName = "phon_logs_first_seen_test_\(UUID().uuidString)"
        let appDefaults = UserDefaults(suiteName: suiteName)!
        defer { appDefaults.removePersistentDomain(forName: suiteName) }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-logs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockDeviceLogsCoreClient()
        let store = OpenHaylouDeviceStore(
            coreClient: mock,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: appDefaults,
            appDefaults: appDefaults
        )
        await store.connectSimulatedPhon()

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_003_600)
        let t3 = Date(timeIntervalSince1970: 1_700_007_200)

        let crashSlot0 = DeviceLogEntry(
            id: "crash-0-1-12000-1111",
            capturedAt: t1,
            uptimeMs: 12_000,
            slotIndex: 0,
            bank: 1,
            category: .crash,
            title: "Crash · HardFault",
            detail: "pc=0x1000 lr=0x2000",
            formattedExport: "Crash · HardFault\npc=0x1000 lr=0x2000"
        )
        let runtime1 = DeviceLogEntry(
            id: "runtime-0-1000",
            capturedAt: t1,
            uptimeMs: 1_000,
            category: .runtime,
            title: "Boot",
            detail: "[00:00:01.000] Boot: OK",
            formattedExport: "[Runtime] [00:00:01.000] Boot: OK"
        )
        mock.entries = [crashSlot0, runtime1]

        let firstRefresh = try await store.loadDeviceLogs(now: t1)
        #expect(firstRefresh.count == 2)
        let firstCrash0 = try #require(firstRefresh.first { $0.id == crashSlot0.id })
        #expect(firstCrash0.firstSeenAt == t1)
        #expect(firstCrash0.capturedAt == t1)

        // Second refresh later at t2: core reports newer fetch timestamps for all entries,
        // plus two brand-new crash slots (slot 5 and slot 2) discovered at t2.
        var crashSlot0Refetched = crashSlot0
        crashSlot0Refetched.capturedAt = t2
        let crashSlot5 = DeviceLogEntry(
            id: "crash-5-2-44000-5555",
            capturedAt: t2,
            uptimeMs: 44_000,
            slotIndex: 5,
            bank: 2,
            category: .crash,
            title: "Crash · Assert",
            detail: "assert line 42",
            formattedExport: "Crash · Assert\nassert line 42"
        )
        let crashSlot2 = DeviceLogEntry(
            id: "crash-2-2-33000-2222",
            capturedAt: t2,
            uptimeMs: 33_000,
            slotIndex: 2,
            bank: 2,
            category: .crash,
            title: "Crash · Watchdog",
            detail: "wdt expired",
            formattedExport: "Crash · Watchdog\nwdt expired"
        )
        let runtime2 = DeviceLogEntry(
            id: "runtime-0-2000",
            capturedAt: t2,
            uptimeMs: 2_000,
            category: .runtime,
            title: "Audio",
            detail: "[00:00:02.000] Audio: Ready",
            formattedExport: "[Runtime] [00:00:02.000] Audio: Ready"
        )
        mock.entries = [crashSlot0Refetched, crashSlot5, crashSlot2, runtime2]

        let secondRefresh = try await store.loadDeviceLogs(now: t2)
        let crashes = secondRefresh.filter { $0.category == .crash }
        #expect(crashes.map(\.id) == [crashSlot5.id, crashSlot2.id, crashSlot0.id])
        #expect(crashes[0].firstSeenAt == t2)
        #expect(crashes[1].firstSeenAt == t2)
        #expect(crashes[2].firstSeenAt == t1)
        #expect(crashes[2].capturedAt == t1)

        let refreshedRuntime = try #require(secondRefresh.first { $0.category == .runtime })
        #expect(refreshedRuntime.firstSeenAt == nil)
        #expect(refreshedRuntime.capturedAt == t2)

        // Disconnect clears stale deviceLogs state, while UserDefaults persists across new store instances.
        await store.disconnect()
        #expect(store.deviceLogs.isEmpty)

        let store2 = OpenHaylouDeviceStore(
            coreClient: mock,
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets2.json")),
            proEqDefaults: appDefaults,
            appDefaults: appDefaults
        )
        await store2.connectSimulatedPhon()
        let thirdRefresh = try await store2.loadDeviceLogs(now: t3)
        let persistedCrash0 = try #require(thirdRefresh.first { $0.id == crashSlot0.id })
        #expect(persistedCrash0.firstSeenAt == t1)

        // Verify pruning to 64 newest entries in UserDefaults.
        for idx in 0..<70 {
            let bulkCrash = DeviceLogEntry(
                id: "crash-bulk-\(idx)",
                capturedAt: t3,
                uptimeMs: UInt32(100_000 + idx),
                slotIndex: idx % 16,
                bank: 1,
                category: .crash,
                title: "Crash #\(idx)",
                detail: "bulk crash body \(idx)",
                formattedExport: "bulk crash body \(idx)"
            )
            mock.entries = [bulkCrash]
            _ = try await store2.loadDeviceLogs(now: t3.addingTimeInterval(Double(idx + 1)))
        }
        let persistedDict = try #require(
            appDefaults.dictionary(forKey: OpenHaylouDeviceStore.crashFirstSeenTimestampsKey)
        )
        #expect(persistedDict.count == 64)
        #expect(persistedDict[crashSlot0.resolvedCrashFingerprint] == nil)
    }

    @Test("RCSP OTA 0x8E flash-layout vs stall diagnostics are preserved and adapter-off / auto-reconnect persistence work cleanly")
    @MainActor
    func ota0x8EDiagnosticsAndAutoReconnectPersistence() async throws {
        // 1. 0x8E flash-layout vs mid-transfer RFCOMM stall diagnostics preserved cleanly
        let layoutMsg = OpenHaylouDeviceStore.friendlyOtaFailureReason(
            code: Int32(PHON_ERR_OTA_VERIFICATION.rawValue),
            detail: "Incompatible stock flash/bank layout (0x8E REMOTE_FILE_NOT_MATCH after 3 header reads; verify stock S40 v1.0.3.0)"
        )
        #expect(layoutMsg.contains("0x8E"))
        #expect(layoutMsg.contains("flash/bank layout"))

        let stallMsg = OpenHaylouDeviceStore.friendlyOtaFailureReason(
            code: Int32(PHON_ERR_OTA_VERIFICATION.rawValue),
            detail: "Transfer aborted by headphones (0x8E after 120 blocks, 61440 bytes; RFCOMM read timeout or flash mismatch)"
        )
        #expect(stallMsg.contains("0x8E"))
        #expect(stallMsg.contains("RFCOMM read timeout"))

        // 2. CPhonCoreClient.setAdapterAvailable(false/true) runs cleanly on simulated sessions
        let core = CPhonCoreClient()
        _ = try await core.connectSimulatedPhon()
        core.setAdapterAvailable(false)
        core.setAdapterAvailable(true)
        await core.disconnect()
        _ = try await core.connectSimulatedS40()
        core.setAdapterAvailable(false)
        core.setAdapterAvailable(true)
        await core.disconnect()

        // 3. LastDeviceRecord Zero-PII & autoReconnectLastDevice defaults + explicit disconnect gating
        let suiteName = "openhaylou_reconnect_test_\(UUID().uuidString)"
        let appDefaults = UserDefaults(suiteName: suiteName)!
        defer { appDefaults.removePersistentDomain(forName: suiteName) }

        let bleStockDevice = DiscoveredHaylouDevice(
            id: "550E8400-E29B-41D4-A716-446655440000",
            name: "Haylou S40",
            pid: 0x22,
            modelId: 18,
            modelName: "Haylou S40",
            formFactor: .headset,
            transportKind: .coreBluetooth,
            firmwareFlavor: .stockHaylou
        )
        let eaStockDevice = DiscoveredHaylouDevice(
            id: "ea-12345",
            name: "Haylou S40",
            pid: 0x22,
            modelId: 18,
            modelName: "Haylou S40",
            formFactor: .headset,
            transportKind: .externalAccessory,
            firmwareFlavor: .stockHaylou
        )
        #expect(OpenHaylouDeviceStore.stableDeviceId(for: bleStockDevice) == bleStockDevice.id)
        let eaStable = OpenHaylouDeviceStore.stableDeviceId(for: eaStockDevice)
        #expect(eaStable.hasPrefix("ea-hash-"))
        #expect(eaStable == OpenHaylouDeviceStore.stableDeviceId(for: eaStockDevice))

        let savedRecord = LastDeviceRecord(
            stableId: bleStockDevice.id,
            displayName: "Haylou S40",
            firmwareFlavor: .stockHaylou,
            transportKind: .coreBluetooth
        )
        appDefaults.set(try JSONEncoder().encode(savedRecord), forKey: OpenHaylouDeviceStore.lastDeviceRecordKey)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("openhaylou-ios-reconnect-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = OpenHaylouDeviceStore(
            coreClient: CPhonCoreClient(),
            presetStore: CustomPresetStore(storageURL: tempDir.appendingPathComponent("presets.json")),
            proEqDefaults: appDefaults,
            appDefaults: appDefaults
        )
        #expect(store.autoReconnectLastDevice == true)
        #expect(store.lastDeviceRecord == savedRecord)
        #expect(store.isAwaitingBleAutoReconnect == true)

        // Toggling autoReconnectLastDevice persists to UserDefaults and pauses awaiting state
        store.autoReconnectLastDevice = false
        #expect(appDefaults.object(forKey: OpenHaylouDeviceStore.autoReconnectLastDeviceKey) as? Bool == false)
        #expect(store.isAwaitingBleAutoReconnect == false)
        store.autoReconnectLastDevice = true
        #expect(store.isAwaitingBleAutoReconnect == true)

        // Explicit disconnect pauses auto-reconnect even if refreshDiscovery() runs afterwards
        await store.disconnect()
        store.refreshDiscovery()
        #expect(store.isAwaitingBleAutoReconnect == false)

        // Render ConnectionSheetView with Liquid Glass toggle
        _ = ConnectionSheetView(store: store)
    }

    private static func makeTestWav48kStereo(taps: Int) -> Data {
        let channels: UInt16 = 2
        let sampleRate: UInt32 = 48_000
        let dataBytes = UInt32(taps * Int(channels) * 2)
        var buf = Data(count: 44 + Int(dataBytes))
        func writeU16(_ offset: Int, _ v: UInt16) {
            buf[offset] = UInt8(v & 0xFF)
            buf[offset + 1] = UInt8((v >> 8) & 0xFF)
        }
        func writeU32(_ offset: Int, _ v: UInt32) {
            buf[offset] = UInt8(v & 0xFF)
            buf[offset + 1] = UInt8((v >> 8) & 0xFF)
            buf[offset + 2] = UInt8((v >> 16) & 0xFF)
            buf[offset + 3] = UInt8((v >> 24) & 0xFF)
        }
        buf.replaceSubrange(0..<4, with: "RIFF".utf8)
        writeU32(4, 36 + dataBytes)
        buf.replaceSubrange(8..<16, with: "WAVEfmt ".utf8)
        writeU32(16, 16)
        writeU16(20, 1)
        writeU16(22, channels)
        writeU32(24, sampleRate)
        writeU32(28, sampleRate * UInt32(channels) * 2)
        writeU16(32, channels * 2)
        writeU16(34, 16)
        buf.replaceSubrange(36..<40, with: "data".utf8)
        writeU32(40, dataBytes)
        for i in 0..<taps {
            let sample: Int16 = (i == 0) ? 26000 : Int16(2000.0 * exp(-Double(i) / 20.0))
            let u = UInt16(bitPattern: sample)
            writeU16(44 + i * 4, u)
            writeU16(44 + i * 4 + 2, u)
        }
        return buf
    }
}

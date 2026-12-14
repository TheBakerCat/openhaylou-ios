// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Native Apple HIG & Liquid Glass Ecosystem Cards for Phon v3 Wave 3:
/// - Dual-Device Multipoint (2 host slots, 1-tap source switch, priority policy)
/// - Microsoft Swift Pair & Google Fast Pair Developer (Model ID + masked write-only key)
/// - Find-My High-Volume Siren & Offline Beacons (MaclessHaystack / Google FMDN + periodic sleep wakeup)
public struct EcosystemSectionView: View {
    @Bindable public var store: OpenHaylouDeviceStore

    @State private var modelIdDraft: String = ""
    @State private var antiSpoofingKeyDraft: String = ""
    @State private var appleKeyDraft: String = ""
    @State private var googleKeyDraft: String = ""
    @State private var draftFpTxPower: Double?
    @State private var draftSirenVolume: Double?

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
            multipointCard
            pairingProtocolsCard
            findMyAndBeaconsCard
        }
        .onAppear {
            modelIdDraft = store.pairingProtoSettings.fastPairModelIdHex
        }
        .onChange(of: store.pairingProtoSettings.fastPairModelIdHex) { _, newValue in
            if modelIdDraft.isEmpty {
                modelIdDraft = newValue
            }
        }
    }

    // MARK: - D1: Dual-Device Multipoint

    private var multipointCard: some View {
        let mp = store.multipointSettings
        let connectedCount = mp.hosts.filter(\.connected).count
        let badge = mp.enabled
            ? (connectedCount > 0 ? "\(connectedCount) connected" : "On")
            : "Off"

        return CollapsibleGlassCard(
            title: "Dual-Device Multipoint",
            symbol: "laptopcomputer.and.iphone",
            statusBadge: badge,
            isExpanded: false
        ) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                Toggle(isOn: Binding(
                    get: { mp.enabled },
                    set: { store.setPhonMultipointConfig(enabled: $0, policy: mp.policy) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Multipoint Audio")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("Switch between two connected devices")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OpenHaylouTheme.accent)

                Picker("Priority Policy", selection: Binding(
                    get: { mp.policy },
                    set: { store.setPhonMultipointConfig(enabled: mp.enabled, policy: $0) }
                )) {
                    ForEach(MultipointPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
                .pickerStyle(.segmented)

                if mp.hosts.isEmpty {
                    Text("No active Bluetooth hosts connected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: OpenHaylouTheme.Spacing.sm) {
                        ForEach(mp.hosts) { host in
                            let isActive = host.connected && (host.activeAudioSource || mp.activeSlot == host.id)
                            HStack(spacing: 12) {
                                Image(systemName: isActive ? "speaker.wave.2.fill" : "laptopcomputer")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(isActive ? OpenHaylouTheme.accent : Color.secondary)
                                    .frame(width: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(hostStatusLabel(host: host, isActive: isActive))
                                        .font(.caption)
                                        .foregroundStyle(isActive ? OpenHaylouTheme.accent : Color.secondary)
                                }

                                Spacer()

                                if host.connected {
                                    Button(isActive ? "Active" : "Switch") {
                                        store.switchPhonMultipointActive(slot: host.id)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isActive ? OpenHaylouTheme.accent : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .liquidGlassCapsule(isSelected: isActive)
                                    .buttonStyle(.plain)

                                    Button("Disconnect") {
                                        store.disconnectPhonMultipointHost(slot: host.id)
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous)
                                    .fill(OpenHaylouTheme.raisedSurface.opacity(0.65))
                            )
                        }
                    }
                }
            }
        }
    }

    private func hostStatusLabel(host: MultipointHostSlot, isActive: Bool) -> String {
        if host.hfpCallActive { return "Active Call" }
        if isActive { return "Active Audio Source" }
        if host.connected { return "Connected · Standby" }
        return "Paired · Offline"
    }

    // MARK: - D2: Microsoft Swift Pair & Google Fast Pair

    private var pairingProtocolsCard: some View {
        let pp = store.pairingProtoSettings
        let badge: String = switch (pp.swiftPairEnabled, pp.fastPairEnabled) {
        case (true, true): "Swift & Fast"
        case (true, false): "Swift Pair"
        case (false, true): "Fast Pair"
        case (false, false): "Off"
        }

        return CollapsibleGlassCard(
            title: "Fast Pair & Swift Pair",
            symbol: "bolt.horizontal.circle",
            statusBadge: badge,
            isExpanded: false
        ) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                Toggle(isOn: Binding(
                    get: { pp.swiftPairEnabled },
                    set: { enabled in
                        var next = pp
                        next.swiftPairEnabled = enabled
                        store.updatePairingProtoSettings(next)
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Microsoft Swift Pair")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("Quick-connect prompt on Windows 10 and 11")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OpenHaylouTheme.accent)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Swift Pair advertising interval")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Swift Pair Interval", selection: Binding(
                        get: { nearestSwiftPairInterval(pp.swiftPairIntervalMs) },
                        set: { ms in
                            var next = pp
                            next.swiftPairIntervalMs = ms
                            store.updatePairingProtoSettings(next)
                        }
                    )) {
                        Text("100 ms").tag(100)
                        Text("250 ms").tag(250)
                        Text("500 ms").tag(500)
                        Text("1000 ms").tag(1000)
                    }
                    .pickerStyle(.segmented)
                }

                Divider().opacity(0.25)

                Toggle(isOn: Binding(
                    get: { pp.fastPairEnabled },
                    set: { enabled in
                        var next = pp
                        next.fastPairEnabled = enabled
                        store.updatePairingProtoSettings(next)
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google Fast Pair (Developer)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("Custom Model ID and write-only Anti-Spoofing key")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OpenHaylouTheme.accent)

                HStack(spacing: 10) {
                    TextField("Model ID (6 chars)", text: $modelIdDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline.monospaced())
                        .frame(maxWidth: 160)
                    Button("Apply ID") {
                        var next = pp
                        next.fastPairModelIdHex = modelIdDraft
                        store.updatePairingProtoSettings(next)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlassCapsule()
                    .buttonStyle(.plain)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 2) {
                    let shownTxPower = Int((draftFpTxPower ?? Double(min(max(pp.fastPairTxPowerDbm, -40), 4))).rounded())
                    HStack {
                        Text("Fast Pair calibrated TX power")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(shownTxPower) dBm")
                            .font(.caption.weight(.medium).monospacedDigit())
                    }
                    Slider(
                        value: Binding(
                            get: { draftFpTxPower ?? Double(min(max(pp.fastPairTxPowerDbm, -40), 4)) },
                            set: { draftFpTxPower = $0 }
                        ),
                        in: -40...4,
                        step: 1,
                        onEditingChanged: { editing in
                            if !editing, let committed = draftFpTxPower {
                                draftFpTxPower = nil
                                var next = pp
                                next.fastPairTxPowerDbm = Int(committed.rounded())
                                store.updatePairingProtoSettings(next)
                            }
                        }
                    )
                    .tint(OpenHaylouTheme.accent)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Anti-Spoofing Key")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(pp.fastPairKeyLoaded ? "Stored on device" : "Not loaded")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(pp.fastPairKeyLoaded ? OpenHaylouTheme.positive : Color.secondary)
                    }

                    SecureField("Paste hex or Base64 private key", text: $antiSpoofingKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())

                    LiquidGlassGroup(spacing: 8) {
                        HStack(spacing: 8) {
                            Button("Save Key") {
                                if let parsed = EcosystemKeyCodec.parseKey(antiSpoofingKeyDraft, expectedBytes: 32) {
                                    store.setFastPairAntiSpoofingKey(parsed)
                                    antiSpoofingKeyDraft = ""
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule()
                            .buttonStyle(.plain)

                            Button("Generate") {
                                store.setFastPairAntiSpoofingKey(EcosystemKeyCodec.generateRandomKey(byteCount: 32))
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule()
                            .buttonStyle(.plain)

                            if pp.fastPairKeyLoaded {
                                Button("Clear") {
                                    store.setFastPairAntiSpoofingKey(nil)
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(OpenHaylouTheme.negative)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .liquidGlassCapsule()
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - D3: Find-My Siren & Offline Beacons

    private var findMyAndBeaconsCard: some View {
        let fm = store.findMySettings
        let badge: String
        if fm.sirenActive {
            badge = "Siren Active"
        } else if fm.appleHaystackEnabled || fm.googleFmdnEnabled {
            badge = "Beacons On"
        } else {
            badge = "Off"
        }

        return CollapsibleGlassCard(
            title: "Find-My & Offline Beacons",
            symbol: "location.circle",
            statusBadge: badge,
            isExpanded: false
        ) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                HStack(spacing: 12) {
                    Button {
                        store.setFindMySiren(active: !fm.sirenActive)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: fm.sirenActive ? "bell.slash.fill" : "bell.and.waves.left.and.right.fill")
                            Text(fm.sirenActive ? "Stop Siren" : "Play Siren")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(fm.sirenActive ? OpenHaylouTheme.accent : Color.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .liquidGlassCapsule(isSelected: fm.sirenActive)
                    }
                    .buttonStyle(.plain)

                    let shownSirenVol = Int((draftSirenVolume ?? Double(fm.sirenVolumePct)).rounded())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fm.sirenActive ? "Locator Siren Active" : "Audio Locator Ready")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(fm.sirenActive ? OpenHaylouTheme.accent : Color.primary)
                        Text("Volume \(shownSirenVol)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Slider(
                    value: Binding(
                        get: { draftSirenVolume ?? Double(fm.sirenVolumePct) },
                        set: { draftSirenVolume = $0 }
                    ),
                    in: 10...100,
                    step: 5,
                    onEditingChanged: { editing in
                        if !editing, let committed = draftSirenVolume {
                            draftSirenVolume = nil
                            store.setFindMySiren(active: fm.sirenActive, volumePct: Int(committed.rounded()))
                        }
                    }
                )
                .tint(OpenHaylouTheme.accent)

                Divider().opacity(0.25)

                Toggle("MaclessHaystack Offline Beacon", isOn: Binding(
                    get: { fm.appleHaystackEnabled },
                    set: { enabled in
                        var next = fm
                        next.appleHaystackEnabled = enabled
                        store.updateFindMyBeaconSettings(next)
                    }
                ))
                .font(.subheadline.weight(.medium))
                .tint(OpenHaylouTheme.accent)

                Toggle("Google FMDN Offline Beacon", isOn: Binding(
                    get: { fm.googleFmdnEnabled },
                    set: { enabled in
                        var next = fm
                        next.googleFmdnEnabled = enabled
                        store.updateFindMyBeaconSettings(next)
                    }
                ))
                .font(.subheadline.weight(.medium))
                .tint(OpenHaylouTheme.accent)

                Toggle(isOn: Binding(
                    get: { fm.periodicWakeEnabled },
                    set: { enabled in
                        var next = fm
                        next.periodicWakeEnabled = enabled
                        store.updateFindMyBeaconSettings(next)
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Periodic Wakeup While Off")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text("Briefly broadcast offline beacon during sleep")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(OpenHaylouTheme.accent)

                Picker("Wakeup Interval", selection: Binding(
                    get: { nearestWakePreset(fm.wakeIntervalSec) },
                    set: { sec in
                        var next = fm
                        next.wakeIntervalSec = sec
                        store.updateFindMyBeaconSettings(next)
                    }
                )) {
                    Text("1m").tag(60)
                    Text("5m").tag(300)
                    Text("15m").tag(900)
                    Text("30m").tag(1800)
                    Text("60m").tag(3600)
                }
                .pickerStyle(.segmented)

                Divider().opacity(0.25)

                beaconKeyRow(
                    title: "MaclessHaystack Key",
                    loaded: fm.appleKeyLoaded,
                    network: .appleHaystack,
                    draft: $appleKeyDraft
                )
                beaconKeyRow(
                    title: "Google FMDN Key",
                    loaded: fm.googleKeyLoaded,
                    network: .googleFmdn,
                    draft: $googleKeyDraft
                )
            }
        }
    }

    private func beaconKeyRow(
        title: String,
        loaded: Bool,
        network: FindMyNetwork,
        draft: Binding<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(loaded ? "Loaded" : "Not set")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(loaded ? OpenHaylouTheme.positive : Color.secondary)
            }
            HStack(spacing: 8) {
                SecureField("Import hex or Base64 key", text: draft)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                Button("Import") {
                    if let parsed = EcosystemKeyCodec.parseKey(draft.wrappedValue, expectedBytes: network.keyByteLength) {
                        store.setFindMyBeaconKey(network: network, key: parsed)
                        draft.wrappedValue = ""
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassCapsule()
                .buttonStyle(.plain)

                Button(loaded ? "Clear" : "Generate") {
                    if loaded {
                        store.setFindMyBeaconKey(network: network, key: nil)
                    } else {
                        store.setFindMyBeaconKey(
                            network: network,
                            key: EcosystemKeyCodec.generateRandomKey(byteCount: network.keyByteLength)
                        )
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(loaded ? OpenHaylouTheme.negative : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassCapsule()
                .buttonStyle(.plain)
            }
        }
    }

    private func nearestWakePreset(_ sec: Int) -> Int {
        let presets = [60, 300, 900, 1800, 3600]
        return presets.min(by: { abs($0 - sec) < abs($1 - sec) }) ?? 300
    }

    private func nearestSwiftPairInterval(_ ms: Int) -> Int {
        let presets = [100, 250, 500, 1000]
        return presets.min(by: { abs($0 - ms) < abs($1 - ms) }) ?? 250
    }
}

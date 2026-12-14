// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Clean, effortless Apple Settings-inspired Audio & Connection screen:
/// - Spatial Audio, Game Mode, Dual-Device Multipoint, High-Resolution Audio (with friendly Apple AAC note),
///   and Press & Tap Controls.
/// - Zero hex codes, zero MAC placeholders in rows, and zero technical jargon.
public struct ConnectivityAudioView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    public var embedGestureSection: Bool

    @State private var isConfirmingLdacEnable = false
    @State private var pendingEncryptedSource: PhonAuracastSourceItem?
    @State private var broadcastCodeDraft = ""
    @State private var draftCueVolume: Double?

    public init(store: OpenHaylouDeviceStore, embedGestureSection: Bool = true) {
        self.store = store
        self.embedGestureSection = embedGestureSection
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
                if store.capabilities.supportsAudioModeSwitch || store.capabilities.isPhon {
                    phonAudioModeSection
                }

                if store.capabilities.supportsAuracastSink {
                    phonAuracastSection
                }

                if store.capabilities.supportsCustomCues {
                    phonCueSection
                }

                if store.capabilities.supportsSpatialAudio {
                    spatialAudioSection
                }

                if store.capabilities.supportsGameMode {
                    gameModeSection
                }

                if store.capabilities.supportsMultipoint && !store.capabilities.isPhon {
                    multipointSection
                }

                if store.capabilities.isPhon {
                    EcosystemSectionView(store: store)
                }

                if store.capabilities.supportsLdac && !store.capabilities.isPhon {
                    highResAudioSection
                }

                if embedGestureSection && store.capabilities.supportsTouchGestures {
                    GestureSectionCards(store: store)
                }
            }
            .padding(OpenHaylouTheme.Spacing.lg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(OpenHaylouTheme.pageBackground)
        .navigationTitle("Audio")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog(
            "Turn On LDAC?",
            isPresented: $isConfirmingLdacEnable,
            titleVisibility: .visible
        ) {
            Button("Turn On & Restart Headphones") {
                Task { await store.setLdacPreference(true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your headphones will restart briefly, and Multipoint, Spatial Audio, and Game Mode will turn off.")
        }
        .sheet(item: $pendingEncryptedSource) { source in
            broadcastCodeSheet(for: source)
        }
    }

    @ViewBuilder
    private var phonAudioModeSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Audio Transport")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    if store.capabilities.isPhon {
                        phonCodecTelemetryRow
                    }

                    if store.capabilities.supportsAudioModeSwitch {
                        if store.capabilities.isPhon {
                            Divider()
                        }

                        Picker("Audio Mode", selection: Binding(
                            get: { store.phonAudioMode },
                            set: { mode in
                                Task { await store.selectPhonAudioMode(mode) }
                            }
                        )) {
                            ForEach(PhonAudioMode.allCases) { mode in
                                if mode != .leUnicast || store.capabilities.supportsLeAudioUnicast {
                                    if mode != .auracast || store.capabilities.supportsAuracastSink {
                                        Text(mode.title).tag(mode)
                                    }
                                }
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var phonCodecTelemetryRow: some View {
        let codec = store.phonCodec
        let rateLabel = PhonCodec.formatSampleRate(store.phonSampleRateHz)
        let badgeText = rateLabel.map { "\(codec.title) · \($0)" } ?? codec.title
        let highlighted = codec.isHighlightedTransport

        HStack(spacing: OpenHaylouTheme.Spacing.sm) {
            AlignedRowLabel(
                symbol: codec == .uacPcm ? "cable.connector" : "waveform",
                title: "Active Codec",
                subtitle: (store.vbusPresent && codec != .uacPcm) ? "USB-C power attached" : nil
            )

            Spacer(minLength: OpenHaylouTheme.Spacing.xs)

            Text(badgeText)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(highlighted ? OpenHaylouTheme.accent : .secondary)
                .padding(.horizontal, OpenHaylouTheme.Spacing.sm)
                .padding(.vertical, 6)
                .liquidGlassCapsule(isSelected: highlighted, interactive: false)
        }
    }

    @ViewBuilder
    private var phonAuracastSection: some View {
        let auracastStatus = store.phonAuracastStatus
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Auracast Broadcast")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                    HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                        AlignedRowLabel(
                            symbol: "dot.radiowaves.left.and.right",
                            title: store.phonBroadcastId != 0
                                ? "Listening to Broadcast"
                                : "Nearby Broadcasts"
                        )
                        Spacer()
                        if auracastStatus != .idle {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(auracastStatusColor(auracastStatus))
                                    .frame(width: 6, height: 6)
                                    .accessibilityHidden(true)
                                Text(auracastStatus.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, OpenHaylouTheme.Spacing.xs)
                            .padding(.vertical, OpenHaylouTheme.Spacing.xxs)
                            .liquidGlassCapsule(isSelected: auracastStatus == .playing, interactive: false)
                        }
                        if store.phonBroadcastId != 0 {
                            Button("Leave") {
                                Task { await store.stopAuracast() }
                            }
                            .font(.subheadline.weight(.medium))
                        } else {
                            Button(store.isScanningAuracast ? "Scanning…" : "Scan") {
                                Task { await store.refreshAuracastSources() }
                            }
                            .font(.subheadline.weight(.medium))
                            .disabled(store.isScanningAuracast)
                        }
                    }

                    ForEach(store.auracastSources) { src in
                        let isJoined = (store.phonBroadcastId == src.broadcastId && src.broadcastId != 0)
                        Divider()
                        Button {
                            if src.encrypted {
                                broadcastCodeDraft = ""
                                pendingEncryptedSource = src
                            } else {
                                Task { await store.joinAuracastSource(broadcastId: src.broadcastId) }
                            }
                        } label: {
                            HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(src.broadcastName.isEmpty ? "Broadcast" : src.broadcastName)
                                        .font(.subheadline.weight(isJoined ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                    Text("\(src.rssiDbm) dBm")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if src.encrypted {
                                    Image(systemName: "lock.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("Encrypted broadcast")
                                }
                                if isJoined {
                                    if auracastStatus == .codeRequired {
                                        Text("Enter Code")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(OpenHaylouTheme.caution)
                                    } else {
                                        Label("Joined", systemImage: "checkmark.circle.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(OpenHaylouTheme.positive)
                                    }
                                } else {
                                    Text("Join")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(OpenHaylouTheme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func auracastStatusColor(_ status: PhonAuracastState) -> Color {
        switch status {
        case .playing: return OpenHaylouTheme.positive
        case .scanning, .paSynced, .codeRequired: return OpenHaylouTheme.caution
        case .idle: return .secondary
        }
    }

    @ViewBuilder
    private func broadcastCodeSheet(for source: PhonAuracastSourceItem) -> some View {
        let sourceTitle = source.broadcastName.isEmpty ? "Broadcast" : source.broadcastName
        let encodedCode = PhonAuracastCodeCodec.encode(broadcastCodeDraft)
        NavigationStack {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                    VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                        AlignedRowLabel(
                            symbol: "lock.fill",
                            title: sourceTitle,
                            subtitle: "\(source.rssiDbm) dBm"
                        )

                        Divider()

                        SecureField("Broadcast code", text: $broadcastCodeDraft)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif

                        Text("Enter a UTF-8 passphrase (zero-padded to 16 bytes) or a 32-character hex code.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(OpenHaylouTheme.Spacing.lg)
            .background(OpenHaylouTheme.pageBackground)
            .navigationTitle("Broadcast Code")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        pendingEncryptedSource = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") {
                        guard let code = encodedCode else { return }
                        pendingEncryptedSource = nil
                        Task {
                            await store.joinAuracastSource(
                                broadcastId: source.broadcastId,
                                broadcastCode: code
                            )
                        }
                    }
                    .disabled(encodedCode == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private var phonCueSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Audio Cues")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    Toggle(isOn: Binding(
                        get: { store.phonCueSettings.enabled },
                        set: { enabled in
                            var next = store.phonCueSettings
                            next.enabled = enabled
                            Task { await store.updatePhonCueSettings(next) }
                        }
                    )) {
                        AlignedRowLabel(
                            symbol: "speaker.wave.2.fill",
                            title: "Acoustic Chimes & Cues"
                        )
                    }
                    .tint(OpenHaylouTheme.accent)

                    if store.phonCueSettings.enabled {
                        let shownCueVol = Int((draftCueVolume ?? Double(store.phonCueSettings.volumePercent)).rounded())
                        Divider()
                        HStack {
                            Text("Cue Volume")
                                .font(.subheadline)
                            Spacer()
                            Text("\(shownCueVol)%")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { draftCueVolume ?? Double(store.phonCueSettings.volumePercent) },
                                set: { draftCueVolume = $0 }
                            ),
                            in: 0...100,
                            step: 5,
                            onEditingChanged: { editing in
                                if !editing, let committed = draftCueVolume {
                                    draftCueVolume = nil
                                    var next = store.phonCueSettings
                                    next.volumePercent = Int(committed.rounded())
                                    Task { await store.updatePhonCueSettings(next) }
                                }
                            }
                        )
                        .tint(OpenHaylouTheme.accent)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var spatialAudioSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Spatial Audio")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    LiquidGlassGroup(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(SpatialAudioMode.allCases) { mode in
                                let isSelected = store.spatialMode == mode
                                Button {
                                    Task { await store.selectSpatialMode(mode) }
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: mode.symbolName)
                                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                                            .symbolEffect(.bounce, value: isSelected)
                                        Text(mode.title)
                                            .font(.caption.weight(isSelected ? .semibold : .medium))
                                    }
                                    .foregroundStyle(isSelected ? OpenHaylouTheme.accent : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .liquidGlassCapsule(isSelected: isSelected, interactive: true)
                                }
                                .buttonStyle(.plain)
                                .disabled(store.ldacEnabled)
                            }
                        }
                    }

                    if store.spatialMode != .off && !store.ldacEnabled {
                        Divider()
                        HStack {
                            AlignedRowLabel(
                                symbol: "sparkles.tv",
                                title: "Profile"
                            )
                            Spacer()
                            Picker("Profile", selection: Binding(
                                get: { store.spatialScene },
                                set: { scene in
                                    Task { await store.selectSpatialScene(scene) }
                                }
                            )) {
                                ForEach(SpatialAudioScene.allCases) { scene in
                                    Text(scene.title).tag(scene)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 220)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var gameModeSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Latency")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                Toggle(isOn: Binding(
                    get: { store.gameModeEnabled },
                    set: { enabled in
                        Task { await store.setGameMode(enabled) }
                    }
                )) {
                    AlignedRowLabel(
                        symbol: "gamecontroller.fill",
                        title: "Game Mode"
                    )
                }
                .tint(OpenHaylouTheme.accent)
                .disabled(store.ldacEnabled)
            }
        }
    }

    @ViewBuilder
    private var multipointSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Connections")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    Toggle(isOn: Binding(
                        get: { store.multipointEnabled },
                        set: { enabled in
                            Task { await store.setMultipoint(enabled) }
                        }
                    )) {
                        AlignedRowLabel(
                            symbol: "laptopcomputer.and.iphone",
                            title: "Connect Two Devices"
                        )
                    }
                    .tint(OpenHaylouTheme.accent)

                    if !store.multipointPeers.isEmpty {
                        Divider()
                        VStack(spacing: OpenHaylouTheme.Spacing.sm) {
                            ForEach(Array(store.multipointPeers.enumerated()), id: \.element.id) { idx, peer in
                                HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                                    AlignedRowLabel(
                                        symbol: peer.isCurrentHost ? "iphone" : "laptopcomputer",
                                        title: peer.displayName
                                    )
                                    Spacer()
                                    Text(peer.isCurrentHost ? "Current" : "Connected")
                                        .font(.footnote)
                                        .foregroundStyle(peer.isCurrentHost ? OpenHaylouTheme.accent : .secondary)
                                }
                                if idx < store.multipointPeers.count - 1 {
                                    Divider()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var highResAudioSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Audio Quality")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                Toggle(isOn: Binding(
                    get: { store.ldacEnabled },
                    set: { wantsEnable in
                        if wantsEnable {
                            isConfirmingLdacEnable = true
                        } else {
                            Task { await store.setLdacPreference(false) }
                        }
                    }
                )) {
                    AlignedRowLabel(
                        symbol: "hifispeaker.fill",
                        title: "High-Resolution Audio (LDAC)"
                    )
                }
                .tint(OpenHaylouTheme.accent)
            }

            Text("iPhone and iPad stream audio using AAC. Turn on LDAC when listening on compatible Android phones or computers.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, OpenHaylouTheme.Spacing.xs)
        }
    }
}

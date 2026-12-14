// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// First-party Apple AirPods Settings-inspired Control screen:
/// - Sculptural Liquid Glass Device Hero Stage
/// - Floating Apple Noise Control Glass Pill Bar (`Off`, `Transparency`, `Adaptive`, `Noise Control`)
/// - Effortless inset-grouped controls without technical clutter
public struct ListeningControlView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    public var onOpenConnectionSheet: () -> Void

    @State private var isConfirmingFactoryReset = false

    public init(store: OpenHaylouDeviceStore, onOpenConnectionSheet: @escaping () -> Void) {
        self.store = store
        self.onOpenConnectionSheet = onOpenConnectionSheet
    }

    private var availableModes: [ListeningMode] {
        var modes: [ListeningMode] = [.off]
        if store.capabilities.supportsTransparency {
            modes.append(.transparency)
        }
        if store.capabilities.supportsAdaptiveAnc {
            modes.append(.adaptive)
        }
        if store.capabilities.supportsAnc {
            modes.append(.noiseCancellation)
        }
        return modes
    }

    private var hasQuickControls: Bool {
        store.capabilities.supportsFindMyDevice
            || store.capabilities.supportsWearDetection
            || store.capabilities.supportsAutoOffTimer
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
                DeviceHeroCard(
                    store: store,
                    onOpenConnectionSheet: onOpenConnectionSheet
                )

                if store.capabilities.supportsAnc && availableModes.count > 1 {
                    noiseControlSection
                }

                if store.capabilities.supportsAnySmartAncLab {
                    SmartAncLabSection(store: store)
                }

                if hasQuickControls {
                    quickControlsSection
                }

                deviceInfoSection
            }
            .padding(OpenHaylouTheme.Spacing.lg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(OpenHaylouTheme.pageBackground)
        .navigationTitle(store.identity.bluetoothName)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog(
            "Reset to Factory Settings?",
            isPresented: $isConfirmingFactoryReset,
            titleVisibility: .visible
        ) {
            Button("Reset Settings", role: .destructive) {
                Task {
                    await store.performFactoryReset()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This resets your headphone name, sound presets, and custom controls to their original settings.")
        }
    }

    // MARK: - Apple Noise Control Liquid Glass Bar

    @ViewBuilder
    private var noiseControlSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Noise Control")

            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                LiquidGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(availableModes) { mode in
                            let isSelected = store.listeningMode == mode
                            Button {
                                Task { await store.selectListeningMode(mode) }
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: mode.symbolName)
                                        .font(.system(size: 20, weight: isSelected ? .semibold : .regular))
                                        .symbolEffect(.bounce, value: isSelected)
                                    Text(mode.shortTitle)
                                        .font(.caption2.weight(isSelected ? .semibold : .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .foregroundStyle(isSelected ? OpenHaylouTheme.accent : .primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .padding(.horizontal, 4)
                                .liquidGlassCapsule(isSelected: isSelected, interactive: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(mode.title)
                            .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
                        }
                    }
                }
                .animation(OpenHaylouTheme.controlAnimation, value: store.listeningMode)

                let showStrength = store.listeningMode == .noiseCancellation && store.capabilities.supportsAncDepth
                let showWind = (store.listeningMode == .noiseCancellation || store.listeningMode == .adaptive)
                    && store.capabilities.supportsWindNoiseReduction

                if showStrength || showWind {
                    OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                            if showStrength {
                                HStack {
                                    AlignedRowLabel(
                                        symbol: "slider.horizontal.below.waveform",
                                        title: "Strength"
                                    )
                                    Spacer(minLength: OpenHaylouTheme.Spacing.sm)
                                    Picker("Strength", selection: Binding(
                                        get: { store.ancLevel },
                                        set: { level in
                                            Task { await store.selectAncLevel(level) }
                                        }
                                    )) {
                                        ForEach(NoiseReductionLevel.allCases) { level in
                                            Text(level.title).tag(level)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(maxWidth: 220)
                                }
                            }

                            if showStrength && showWind {
                                Divider()
                            }

                            if showWind {
                                Toggle(isOn: Binding(
                                    get: { store.windNoiseReduction },
                                    set: { enabled in
                                        Task { await store.setWindNoiseReduction(enabled) }
                                    }
                                )) {
                                    AlignedRowLabel(
                                        symbol: "wind",
                                        title: "Wind Noise Reduction"
                                    )
                                }
                                .tint(OpenHaylouTheme.accent)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    // MARK: - Quick Controls

    @ViewBuilder
    private var quickControlsSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Controls")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(spacing: OpenHaylouTheme.Spacing.md) {
                    if store.capabilities.supportsFindMyDevice {
                        HStack {
                            AlignedRowLabel(
                                symbol: "bell.and.waves.left.and.right.fill",
                                title: "Find My Headphones",
                                tint: store.isFindingDevice ? OpenHaylouTheme.negative : OpenHaylouTheme.accent
                            )
                            Spacer()
                            Button(store.isFindingDevice ? "Stop" : "Play Sound") {
                                Task {
                                    await store.setFindDeviceRinging(!store.isFindingDevice)
                                }
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                            .padding(.vertical, 7)
                            .liquidGlassCapsule(isSelected: store.isFindingDevice, interactive: true)
                            .buttonStyle(.plain)
                        }
                    }

                    if store.capabilities.supportsFindMyDevice && store.capabilities.supportsWearDetection {
                        Divider()
                    }

                    if store.capabilities.supportsWearDetection {
                        Toggle(isOn: Binding(
                            get: { store.wearDetectionEnabled },
                            set: { enabled in
                                Task { await store.setWearDetection(enabled) }
                            }
                        )) {
                            AlignedRowLabel(
                                symbol: "ear.badge.checkmark",
                                title: "Automatic Ear Detection"
                            )
                        }
                        .tint(OpenHaylouTheme.accent)
                    }

                    if (store.capabilities.supportsFindMyDevice || store.capabilities.supportsWearDetection)
                        && store.capabilities.supportsAutoOffTimer {
                        Divider()
                    }

                    if store.capabilities.supportsAutoOffTimer {
                        HStack {
                            AlignedRowLabel(
                                symbol: "moon.zzz",
                                title: "Automatic Power Off"
                            )
                            Spacer()
                            Picker("Automatic Power Off", selection: Binding(
                                get: { store.autoOffTimer },
                                set: { option in
                                    Task { await store.selectAutoOffTimer(option) }
                                }
                            )) {
                                ForEach(AutoOffTimerOption.allCases) { option in
                                    Text(option.title).tag(option)
                                }
                            }
                            .labelsHidden()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Clean Apple About & Reset Section

    private var aboutModelName: String {
        if store.firmwareFlavor == .phon, let bi = store.phonBuildInfo, !bi.modelName.isEmpty {
            return bi.modelName
        }
        return store.identity.modelDisplayName
    }

    private var aboutFirmwareVersion: String {
        if store.firmwareFlavor == .phon, let bi = store.phonBuildInfo, !bi.versionString.isEmpty {
            return bi.isRelease ? "v\(bi.versionString)" : bi.versionString
        }
        return store.identity.firmwareVersion
    }

    @ViewBuilder
    private var deviceInfoSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("About")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(spacing: OpenHaylouTheme.Spacing.md) {
                    HStack {
                        AlignedRowLabel(
                            symbol: store.identity.formFactor.symbolName,
                            title: "Model"
                        )
                        Spacer()
                        Text(aboutModelName)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    HStack {
                        AlignedRowLabel(
                            symbol: "info.circle",
                            title: "Version"
                        )
                        Spacer()
                        Text(aboutFirmwareVersion)
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if store.firmwareFlavor == .phon {
                        Divider()

                        HStack {
                            AlignedRowLabel(
                                symbol: "square.stack.3d.up",
                                title: "Active Bank"
                            )
                            Spacer()
                            Text("Bank \(store.phonBuildInfo?.activeBank ?? store.phonActiveBank)")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    if store.capabilities.supportsFactoryReset {
                        Divider()

                        Button(role: .destructive) {
                            isConfirmingFactoryReset = true
                        } label: {
                            HStack {
                                AlignedRowLabel(
                                    symbol: "arrow.counterclockwise",
                                    title: "Reset Headphone Settings",
                                    tint: OpenHaylouTheme.negative
                                )
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

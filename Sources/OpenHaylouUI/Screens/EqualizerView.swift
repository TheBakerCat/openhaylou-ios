// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Clean Apple Music / AirPods-inspired Sound & Equalizer screen:
/// - Liquid Glass 10-band interactive curve stage (shown only when supported by the connected device)
/// - Effortless Sound Presets, Sound Styles, and Saved Custom Presets without technical jargon
public struct EqualizerView: View {
    public enum SoundMode: String, CaseIterable, Identifiable {
        case quick = "Quick EQ"
        case studio = "Pro Studio"
        public var id: String { rawValue }
    }

    @Bindable public var store: OpenHaylouDeviceStore

    @State private var soundMode: SoundMode = .studio
    @State private var isSavingProfile = false
    @State private var newProfileName = ""

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    private var activePresetLabel: String {
        switch store.eqSelection {
        case .builtIn(let preset):
            return preset.title
        case .soundMarket(let style):
            return style.title
        case .custom(let id):
            if let id, let match = store.savedCustomProfiles.first(where: { $0.id == id }) {
                return match.name
            }
            return "Custom"
        }
    }

    private var isPhon: Bool {
        store.firmwareFlavor == .phon
    }

    private var availableBuiltInPresets: [BuiltInEqPreset] {
        let list = store.capabilities.supportedEqPresets
        return list.isEmpty ? BuiltInEqPreset.defaultS40Presets : list
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
                if isPhon {
                    Picker("Sound mode", selection: $soundMode.animation(OpenHaylouTheme.panelAnimation)) {
                        ForEach(SoundMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if isPhon && soundMode == .studio {
                    ProPeqStudioSectionView(store: store)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    Group {
                        if store.capabilities.supportsCustomEq10Band {
                            customCurveStage
                        }

                        if store.capabilities.supportsBuiltInEq {
                            builtInPresetsSection
                        }

                        if store.capabilities.supportsSoundMarketEq {
                            soundStylesSection
                        }

                        if store.capabilities.supportsCustomEq10Band {
                            savedPresetsSection
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(OpenHaylouTheme.panelAnimation, value: soundMode)
            .padding(OpenHaylouTheme.Spacing.lg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: store.firmwareFlavor) { _, newFlavor in
            withAnimation(OpenHaylouTheme.panelAnimation) {
                soundMode = (newFlavor == .phon) ? .studio : .quick
            }
        }
        .background(OpenHaylouTheme.pageBackground)
        .navigationTitle("Sound")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert("Save Custom Preset", isPresented: $isSavingProfile) {
            TextField("Preset Name", text: $newProfileName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let nameToSave = newProfileName
                newProfileName = ""
                Task {
                    await store.saveCurrentCustomProfile(named: nameToSave)
                }
            }
        }
    }

    @ViewBuilder
    private var customCurveStage: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Equalizer", trailingMeta: activePresetLabel)

            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                    Text("Custom Curve")
                        .font(.headline)
                    Spacer()

                    LiquidGlassGroup(spacing: OpenHaylouTheme.Spacing.xs) {
                        HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                            Button("Reset") {
                                Task { await store.resetCustomBandsFlat() }
                            }
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, OpenHaylouTheme.Spacing.sm)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule(interactive: true)
                            .buttonStyle(.plain)

                            Button("Save") {
                                newProfileName = ""
                                isSavingProfile = true
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(OpenHaylouTheme.accent)
                            .padding(.horizontal, OpenHaylouTheme.Spacing.sm)
                            .padding(.vertical, 6)
                            .liquidGlassCapsule(isSelected: true, interactive: true)
                            .buttonStyle(.plain)
                        }
                    }
                }

                EqualizerCanvasView(
                    bands: store.customBands,
                    isInteractive: true,
                    onDragBand: { index, gainDb in
                        store.previewCustomBandGain(index: index, gainDb: gainDb)
                    },
                    onCommitBand: {
                        Task { await store.commitCustomEqualizer(selectedProfileId: nil) }
                    }
                )
                .frame(height: 248)

                HStack(spacing: 2) {
                    ForEach(store.customBands) { band in
                        let val = Int(band.gainDb.rounded())
                        Text(val > 0 ? "+\(val)" : "\(val)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(val == 0 ? .tertiary : .secondary)
                            .contentTransition(.numericText())
                            .frame(maxWidth: .infinity)
                    }
                }

                if store.firmwareFlavor == .phon && store.capabilities.supportsFactoryCurveToggle {
                    Divider()
                    Toggle(
                        "Factory Reference Curve",
                        isOn: Binding(
                            get: { store.phonFactoryCompEnabled },
                            set: { value in
                                Task { await store.setPhonFactoryCompensation(value) }
                            }
                        )
                    )
                    .font(.subheadline.weight(.medium))
                    .tint(OpenHaylouTheme.accent)
                }
            }
            .padding(OpenHaylouTheme.Spacing.lg)
            .liquidGlassSurface(cornerRadius: OpenHaylouTheme.Radius.stage, interactive: false)
        }
    }

    private var activeBuiltInBadge: String {
        if case .builtIn(let preset) = store.eqSelection {
            return preset.title
        }
        return "\(availableBuiltInPresets.count) presets"
    }

    private var activeSoundStyleBadge: String {
        if case .soundMarket(let style) = store.eqSelection {
            return style.title
        }
        return "4 styles"
    }

    private var savedPresetsBadge: String {
        store.savedCustomProfiles.isEmpty ? "Empty" : "\(store.savedCustomProfiles.count) saved"
    }

    @ViewBuilder
    private var builtInPresetsSection: some View {
        CollapsibleGlassCard(
            title: "Presets",
            symbol: "waveform",
            statusBadge: activeBuiltInBadge,
            isExpanded: !store.capabilities.supportsCustomEq10Band
        ) {
            let presets = availableBuiltInPresets
            VStack(spacing: OpenHaylouTheme.Spacing.sm) {
                ForEach(Array(presets.enumerated()), id: \.element.id) { idx, preset in
                    let isSelected = (store.eqSelection == .builtIn(preset))
                    Button {
                        Task { await store.selectBuiltInPreset(preset) }
                    } label: {
                        HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                            AlignedRowLabel(
                                symbol: preset.symbolName,
                                title: preset.title
                            )
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(OpenHaylouTheme.accent)
                            }
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)

                    if idx < presets.count - 1 {
                        Divider()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var soundStylesSection: some View {
        CollapsibleGlassCard(
            title: "Sound Styles",
            symbol: "sparkles",
            statusBadge: activeSoundStyleBadge,
            isExpanded: false
        ) {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: OpenHaylouTheme.Spacing.sm),
                    GridItem(.flexible(), spacing: OpenHaylouTheme.Spacing.sm)
                ],
                spacing: OpenHaylouTheme.Spacing.sm
            ) {
                ForEach(SoundMarketPreset.allCases) { style in
                    let isSelected = (store.eqSelection == .soundMarket(style))
                    Button {
                        Task { await store.selectSoundMarketPreset(style) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(style.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(style.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(OpenHaylouTheme.accent)
                            }
                        }
                        .padding(OpenHaylouTheme.Spacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            OpenHaylouTheme.raisedSurface,
                            in: RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
                }
            }
        }
    }

    @ViewBuilder
    private var savedPresetsSection: some View {
        CollapsibleGlassCard(
            title: "My Presets",
            symbol: "slider.vertical.3",
            statusBadge: savedPresetsBadge,
            isExpanded: false
        ) {
            if store.savedCustomProfiles.isEmpty {
                AlignedRowLabel(
                    symbol: "slider.vertical.3",
                    title: "No Saved Presets",
                    subtitle: "Shape the curve above and tap Save"
                )
            } else {
                VStack(spacing: OpenHaylouTheme.Spacing.sm) {
                    ForEach(Array(store.savedCustomProfiles.enumerated()), id: \.element.id) { idx, profile in
                        let isSelected = (store.eqSelection == .custom(profile.id))
                        HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                            Button {
                                Task { await store.applySavedCustomProfile(profile) }
                            } label: {
                                HStack {
                                    AlignedRowLabel(
                                        symbol: "waveform.circle",
                                        title: profile.name
                                    )
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(OpenHaylouTheme.accent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                Task { await store.deleteCustomProfile(id: profile.id) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete \(profile.name)")
                        }

                        if idx < store.savedCustomProfiles.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
    }
}

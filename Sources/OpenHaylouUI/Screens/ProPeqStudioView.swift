// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import UniformTypeIdentifiers
import OpenHaylouKit

/// 64-Band Pro PEQ Studio + AutoEQ / Target Emulation + Psychoacoustics Engine (F5 + B4 + C1-C3).
public struct ProPeqStudioSectionView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    @State private var isShowingAutoEqSheet = false
    @State private var autoEqDraftText = AutoEqParser.sampleS40Profile

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
            peqStudioCard
            autoEqAndEmulationCard
            PsychoacousticsSectionView(store: store)
            ConvolverSectionView(store: store)
            PeripheralsSectionView(store: store)
        }
        .sheet(isPresented: $isShowingAutoEqSheet) {
            autoEqImportSheet
        }
    }

    private var peqStudioCard: some View {
        let studio = store.peqStudio
        return VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader(
                "Parametric EQ Studio",
                trailingMeta: "\(studio.totalUsedBands) / \(PeqStudioState.maxBands) bands"
            )

            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                // Liquid Glass studio transport controls
                ScrollView(.horizontal, showsIndicators: false) {
                    LiquidGlassGroup(spacing: OpenHaylouTheme.Spacing.xs) {
                        HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                            studioChip(
                                title: studio.autoPreampEnabled
                                    ? String(format: "Auto-Preamp %+.1f dB", studio.effectivePreampDb)
                                    : String(format: "Manual Preamp %.1f dB", studio.manualPreampDb),
                                selected: studio.autoPreampEnabled
                            ) {
                                store.toggleProPeqAutoPreamp(!studio.autoPreampEnabled)
                            }

                            studioChip(
                                title: studio.globalBypass ? "Bypassed" : "Bypass",
                                selected: studio.globalBypass
                            ) {
                                store.toggleProPeqBypass(!studio.globalBypass)
                            }

                            studioChip(title: "Revert", selected: false) {
                                store.revertProPeqToSaved()
                            }

                            Button {
                                store.saveProPeqToFlash()
                            } label: {
                                Text(studio.ramDirty ? "Save to Flash" : "Saved")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(studio.ramDirty ? OpenHaylouTheme.accent : .secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .liquidGlassCapsule(isSelected: studio.ramDirty, interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Native Manual Preamp slider when Auto-Preamp is disabled
                if !studio.autoPreampEnabled {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Manual preamp")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.1f dB", studio.manualPreampDb))
                                .font(.caption.weight(.medium).monospacedDigit())
                        }
                        Slider(
                            value: Binding(
                                get: { studio.manualPreampDb },
                                set: { store.setProPeqManualPreamp($0) }
                            ),
                            in: -18.0...0.0,
                            step: 0.5
                        )
                        .tint(OpenHaylouTheme.accent)
                    }
                }

                // Liquid Glass layer toggles + Add band
                ScrollView(.horizontal, showsIndicators: false) {
                    LiquidGlassGroup(spacing: OpenHaylouTheme.Spacing.xs) {
                        HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                            ForEach(PeqLayerKind.allCases) { layer in
                                let enabled = studio.enabledLayers.contains(layer)
                                let count = studio.layerCount(layer)
                                let isHighlighted = (layer == .base)
                                    ? enabled
                                    : (enabled && studio.activeEditLayer == layer)
                                Button {
                                    if layer == .autoEq && count == 0 {
                                        isShowingAutoEqSheet = true
                                    } else {
                                        store.toggleProPeqLayer(layer)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(enabled ? layerColor(layer) : Color.secondary.opacity(0.35))
                                            .frame(width: 6, height: 6)
                                        Text("\(layer.title) (\(count))")
                                            .font(.caption.weight(.medium).monospacedDigit())
                                            .foregroundStyle(enabled ? .primary : .secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .liquidGlassCapsule(isSelected: isHighlighted, interactive: true)
                                }
                                .buttonStyle(.plain)
                            }

                            Button {
                                store.addProPeqBand(frequencyHz: 1000, gainDb: 2.0)
                            } label: {
                                Text("+ Add band")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .liquidGlassCapsule(isSelected: false, interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Interactive 64-band vector canvas
                ProPeqCanvasView(
                    studio: studio,
                    onSelectBand: { store.selectProPeqBand(id: $0) },
                    onAddBand: { freq, gain in store.addProPeqBand(frequencyHz: freq, gainDb: gain) },
                    onDragBand: { id, freq, gain in store.stageProPeqBand(id: id, frequencyHz: freq, gainDb: gain) },
                    onAdjustQ: { id, q in store.stageProPeqBand(id: id, q: q) },
                    onCommit: { store.commitProPeqRam() }
                )
                .frame(height: 240)

                // Selected band inspector
                if let sel = studio.selectedBand {
                    selectedBandInspector(sel, isSolo: studio.soloBandId == sel.id)
                } else {
                    Text("Tap anywhere on the plot to add a band, or select an existing node")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(OpenHaylouTheme.Spacing.lg)
            .liquidGlassSurface(cornerRadius: OpenHaylouTheme.Radius.stage, interactive: false)
        }
    }

    @ViewBuilder
    private func selectedBandInspector(_ band: ProPeqBand, isSolo: Bool) -> some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
            // All 8 RBJ filter types
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(PeqFilterType.allCases) { ftype in
                        studioChip(title: ftype.shortCode, selected: band.type == ftype) {
                            store.setProPeqBandType(id: band.id, type: ftype)
                        }
                    }
                }
            }

            // Band actions
            HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                Text(band.type.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                studioChip(title: "Solo", selected: isSolo) {
                    store.toggleProPeqSolo(id: band.id)
                }
                studioChip(title: band.enabled ? "Active" : "Muted", selected: band.enabled) {
                    store.toggleProPeqBandEnabled(id: band.id)
                }
                studioChip(title: "Remove", selected: false) {
                    store.deleteProPeqBand(id: band.id)
                }
            }

            // Precision sliders: Frequency (log), Gain, Q
            let logMin = log10(20.0)
            let logMax = log10(20_000.0)
            let normFreq = Binding<Double>(
                get: { (log10(max(20.0, band.frequencyHz)) - logMin) / (logMax - logMin) },
                set: { t in
                    let hz = pow(10.0, logMin + min(max(t, 0.0), 1.0) * (logMax - logMin))
                    store.stageProPeqBand(id: band.id, frequencyHz: hz)
                }
            )
            sliderRow(
                label: "Frequency",
                valueText: band.frequencyHz >= 1000
                    ? String(format: "%.2f kHz", band.frequencyHz / 1000.0)
                    : String(format: "%.0f Hz", band.frequencyHz),
                value: normFreq,
                range: 0.0...1.0
            )

            sliderRow(
                label: "Gain",
                valueText: String(format: "%+.1f dB", band.gainDb),
                value: Binding(
                    get: { band.gainDb },
                    set: { store.stageProPeqBand(id: band.id, gainDb: $0) }
                ),
                range: -15.0...15.0
            )

            sliderRow(
                label: "Bandwidth (Q)",
                valueText: String(format: "Q %.2f", band.q),
                value: Binding(
                    get: { band.q },
                    set: { store.stageProPeqBand(id: band.id, q: $0) }
                ),
                range: 0.1...16.0
            )
        }
        .padding(OpenHaylouTheme.Spacing.sm)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous)
                .strokeBorder(OpenHaylouTheme.hairline, lineWidth: 0.5)
        )
    }

    private var autoEqAndEmulationCard: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader(
                "AutoEQ & target emulation",
                trailingMeta: store.peqStudio.activeAutoEqName
            )

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                    HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                        Button {
                            isShowingAutoEqSheet = true
                        } label: {
                            Text("Import AutoEQ (.txt / JSON)")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(OpenHaylouTheme.raisedSurface, in: RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        if store.peqStudio.layerCount(.autoEq) > 0 {
                            Button("Clear") {
                                store.clearProPeqLayer(.autoEq)
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(OpenHaylouTheme.raisedSurface, in: RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous))
                            .buttonStyle(.plain)
                        }
                    }

                    Divider()

                    ForEach(TargetEmulationPreset.builtIn) { preset in
                        let isActive = store.peqStudio.activeEmulationName == preset.name
                        Button {
                            store.applyTargetEmulation(preset)
                        } label: {
                            HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(preset.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isActive {
                                    Image(systemName: "checkmark")
                                        .font(.footnote.weight(.medium))
                                        .foregroundStyle(OpenHaylouTheme.accent)
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var autoEqImportSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                Text("Paste ParametricEQ .txt or Squiglink JSON filters. Bands are packed into the shared 64-band hardware budget.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextEditor(text: $autoEqDraftText)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(OpenHaylouTheme.Spacing.xs)
                    .background(OpenHaylouTheme.cardSurface, in: RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous)
                            .strokeBorder(OpenHaylouTheme.hairline, lineWidth: 1)
                    )
                    .frame(minHeight: 200)

                Spacer()
            }
            .padding(OpenHaylouTheme.Spacing.md)
            .background(OpenHaylouTheme.pageBackground)
            .navigationTitle("Import AutoEQ")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isShowingAutoEqSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        store.importAutoEqText(autoEqDraftText)
                        isShowingAutoEqSheet = false
                    }
                    .fontWeight(.medium)
                }
            }
        }
    }

    private func sliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            Slider(value: value, in: range, onEditingChanged: { editing in
                if !editing { store.commitProPeqRam() }
            })
            .tint(OpenHaylouTheme.accent)
        }
    }

    private func studioChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(selected ? OpenHaylouTheme.accent : .primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .liquidGlassCapsule(isSelected: selected, interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func layerColor(_ layer: PeqLayerKind) -> Color {
        switch layer {
        case .base: return OpenHaylouTheme.layerBase
        case .user: return OpenHaylouTheme.accent
        case .autoEq: return OpenHaylouTheme.layerAutoEq
        case .emulation: return OpenHaylouTheme.layerEmulation
        }
    }
}

/// Psychoacoustics controls (C1 Fletcher-Munson, C2 BS2B Crossfeed + Mid/Side, C3 Warm Tube & Psycho-Bass).
public struct PsychoacousticsSectionView: View {
    @Bindable public var store: OpenHaylouDeviceStore

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        let psy = store.psychoacoustics
        return VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Psychoacoustics")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    // C1: Fletcher-Munson Equal Loudness
                    Toggle(isOn: Binding(
                        get: { psy.fletcherMunsonEnabled },
                        set: { val in
                            var next = psy
                            next.fletcherMunsonEnabled = val
                            store.updatePsychoacoustics(next)
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Fletcher-Munson loudness")
                                .font(.subheadline.weight(.medium))
                            Text("ISO 226 equal-loudness contour compensation")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OpenHaylouTheme.accent)

                    if psy.fletcherMunsonEnabled {
                        psySlider(
                            label: "Reference SPL",
                            valueText: "\(psy.referenceSplDb) dB",
                            value: Binding(
                                get: { Double(psy.referenceSplDb) },
                                set: { v in
                                    var next = psy
                                    next.referenceSplDb = Int(v.rounded())
                                    store.updatePsychoacoustics(next)
                                }
                            ),
                            range: 65...95
                        )
                        psySlider(
                            label: "Contour strength",
                            valueText: "\(psy.loudnessStrengthPct)%",
                            value: Binding(
                                get: { Double(psy.loudnessStrengthPct) },
                                set: { v in
                                    var next = psy
                                    next.loudnessStrengthPct = Int(v.rounded())
                                    store.updatePsychoacoustics(next)
                                }
                            ),
                            range: 0...100
                        )
                    }

                    Divider()

                    // C2: BS2B Crossfeed + Mid/Side Stereo Width
                    VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
                        Text("BS2B crossfeed")
                            .font(.subheadline.weight(.medium))
                        Picker("BS2B crossfeed", selection: Binding(
                            get: { psy.bs2bPreset },
                            set: { preset in
                                var next = psy
                                next.bs2bPreset = preset
                                store.updatePsychoacoustics(next)
                            }
                        )) {
                            ForEach(Bs2bCrossfeedPreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    psySlider(
                        label: "Mid / Side stereo width",
                        valueText: "\(psy.midSideWidthPct)%",
                        value: Binding(
                            get: { Double(psy.midSideWidthPct) },
                            set: { v in
                                var next = psy
                                next.midSideWidthPct = Int(v.rounded())
                                store.updatePsychoacoustics(next)
                            }
                        ),
                        range: 50...150
                    )

                    Divider()

                    // C3: Warm Tube & Psycho-Bass
                    Toggle(isOn: Binding(
                        get: { psy.warmTubeEnabled },
                        set: { val in
                            var next = psy
                            next.warmTubeEnabled = val
                            store.updatePsychoacoustics(next)
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Warm tube harmonics")
                                .font(.subheadline.weight(.medium))
                            Text("Soft even-order harmonic saturation")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OpenHaylouTheme.accent)

                    if psy.warmTubeEnabled {
                        psySlider(
                            label: "Tube drive",
                            valueText: "\(psy.warmTubeDrivePct)%",
                            value: Binding(
                                get: { Double(psy.warmTubeDrivePct) },
                                set: { v in
                                    var next = psy
                                    next.warmTubeDrivePct = Int(v.rounded())
                                    store.updatePsychoacoustics(next)
                                }
                            ),
                            range: 0...100
                        )
                    }

                    Toggle(isOn: Binding(
                        get: { psy.psychoBassEnabled },
                        set: { val in
                            var next = psy
                            next.psychoBassEnabled = val
                            store.updatePsychoacoustics(next)
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Psycho-bass generator")
                                .font(.subheadline.weight(.medium))
                            Text("Sub-harmonic low-end perceived extension")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OpenHaylouTheme.accent)

                    if psy.psychoBassEnabled {
                        psySlider(
                            label: "Sub-harmonic blend",
                            valueText: "\(psy.psychoBassBlendPct)%",
                            value: Binding(
                                get: { Double(psy.psychoBassBlendPct) },
                                set: { v in
                                    var next = psy
                                    next.psychoBassBlendPct = Int(v.rounded())
                                    store.updatePsychoacoustics(next)
                                }
                            ),
                            range: 0...100
                        )
                        psySlider(
                            label: "Crossover cutoff",
                            valueText: "\(psy.psychoBassCutoffHz) Hz",
                            value: Binding(
                                get: { Double(psy.psychoBassCutoffHz) },
                                set: { v in
                                    var next = psy
                                    next.psychoBassCutoffHz = Int(v.rounded())
                                    store.updatePsychoacoustics(next)
                                }
                            ),
                            range: 60...140
                        )
                    }
                }
            }
        }
    }

    private func psySlider(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            Slider(value: value, in: range)
                .tint(OpenHaylouTheme.accent)
        }
    }
}

/// Short 48 kHz Partitioned Stereo Convolver (`C4`) with native `.wav` / `.irs` file importer.
public struct ConvolverSectionView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    @State private var isImportingIr = false

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        let conv = store.convolver
        let meta = conv.loadedTaps > 0
            ? "\(conv.loadedTaps) taps · \(conv.channels)ch · \(conv.sampleRateHz / 1000) kHz"
            : "No IR loaded (max 1024 taps)"

        return VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Convolver (48 kHz IR)", trailingMeta: meta)

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    Toggle(isOn: Binding(
                        get: { conv.enabled },
                        set: { en in store.updateConvolverParams(enabled: en, wetPct: conv.wetPct, gainDbX10: conv.gainDbX10) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable convolver")
                                .font(.subheadline.weight(.medium))
                            Text(conv.loadedIrName ?? "Load a stereo .wav or .irs impulse response")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(OpenHaylouTheme.accent)

                    // Built-in studio room presets (0x16 [0x05, preset_id])
                    ScrollView(.horizontal, showsIndicators: false) {
                        LiquidGlassGroup(spacing: OpenHaylouTheme.Spacing.xs) {
                            HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                                ForEach(ConvolverBuiltinPreset.allCases) { preset in
                                    let isActive = conv.enabled && conv.loadedIrName == preset.title
                                    Button(preset.title) {
                                        store.loadConvolverBuiltinPreset(preset)
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(isActive ? OpenHaylouTheme.accent : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .liquidGlassCapsule(isSelected: isActive, interactive: true)
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    LiquidGlassGroup(spacing: OpenHaylouTheme.Spacing.xs) {
                        HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                            Button {
                                isImportingIr = true
                            } label: {
                                Label("Choose .wav / .irs", systemImage: "waveform.path.badge.plus")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(OpenHaylouTheme.accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .liquidGlassCapsule(isSelected: true, interactive: true)
                            }
                            .buttonStyle(.plain)

                            if conv.loadedTaps > 0 {
                                Button("Clear") {
                                    store.clearConvolverIr()
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .liquidGlassCapsule(isSelected: false, interactive: true)
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Wet / Dry mix")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(conv.wetPct)%")
                                .font(.caption.weight(.medium).monospacedDigit())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(conv.wetPct) },
                                set: { v in
                                    store.updateConvolverParams(
                                        enabled: conv.enabled,
                                        wetPct: Int(v.rounded()),
                                        gainDbX10: conv.gainDbX10
                                    )
                                }
                            ),
                            in: 0...100
                        )
                        .tint(OpenHaylouTheme.accent)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Output trim")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%+.1f dB", Double(conv.gainDbX10) / 10.0))
                                .font(.caption.weight(.medium).monospacedDigit())
                        }
                        Slider(
                            value: Binding(
                                get: { Double(conv.gainDbX10) / 10.0 },
                                set: { v in
                                    store.updateConvolverParams(
                                        enabled: conv.enabled,
                                        wetPct: conv.wetPct,
                                        gainDbX10: Int((v * 10.0).rounded())
                                    )
                                }
                            ),
                            in: -12...6
                        )
                        .tint(OpenHaylouTheme.accent)
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $isImportingIr,
            allowedContentTypes: [.audio, .data],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                store.uploadConvolverWav(data, fileName: url.lastPathComponent)
            }
        }
    }
}

/// Hardware Peripherals card (Palm-to-Transparency touch panel, Bi-Color LED silent mode, IMU & Auto-Sleep).
public struct PeripheralsSectionView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    @State private var draftPalmDuck: Double?
    @State private var draftLedBrightness: Double?
    @State private var draftAutoOff: Double?

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        let per = store.peripherals
        return VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Sensors, palm touch & LED")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    Toggle("Palm-to-Transparency", isOn: Binding(
                        get: { per.palmTransparencyEnabled },
                        set: { v in
                            var next = per
                            next.palmTransparencyEnabled = v
                            store.updatePeripherals(next)
                        }
                    ))
                    .font(.subheadline.weight(.medium))
                    .tint(OpenHaylouTheme.accent)

                    Toggle("Duck media on palm hold", isOn: Binding(
                        get: { per.palmDuckMedia },
                        set: { v in
                            var next = per
                            next.palmDuckMedia = v
                            store.updatePeripherals(next)
                        }
                    ))
                    .font(.subheadline)
                    .tint(OpenHaylouTheme.accent)

                    VStack(alignment: .leading, spacing: 2) {
                        let shownDuck = Int((draftPalmDuck ?? Double(per.palmDuckPct)).rounded())
                        HStack {
                            Text("Palm duck level")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(shownDuck)%")
                                .font(.caption.weight(.medium).monospacedDigit())
                        }
                        Slider(
                            value: Binding(
                                get: { draftPalmDuck ?? Double(per.palmDuckPct) },
                                set: { draftPalmDuck = $0 }
                            ),
                            in: 0...100,
                            onEditingChanged: { editing in
                                if !editing, let committed = draftPalmDuck {
                                    draftPalmDuck = nil
                                    var next = per
                                    next.palmDuckPct = Int(committed.rounded())
                                    store.updatePeripherals(next)
                                }
                            }
                        )
                        .tint(OpenHaylouTheme.accent)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
                        Text("Status LED")
                            .font(.subheadline.weight(.medium))
                        Picker("Status LED", selection: Binding(
                            get: { per.ledMode },
                            set: { m in
                                var next = per
                                next.ledMode = m
                                store.updatePeripherals(next)
                            }
                        )) {
                            ForEach(LedIndicatorMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        Text(per.ledMode.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if per.ledMode != .offSilent {
                            Toggle("White LED", isOn: Binding(
                                get: { per.ledWhiteEnabled },
                                set: { v in
                                    var next = per
                                    next.ledWhiteEnabled = v
                                    store.updatePeripherals(next)
                                }
                            ))
                            .font(.subheadline)
                            .tint(OpenHaylouTheme.accent)

                            Toggle("Red LED", isOn: Binding(
                                get: { per.ledRedEnabled },
                                set: { v in
                                    var next = per
                                    next.ledRedEnabled = v
                                    store.updatePeripherals(next)
                                }
                            ))
                            .font(.subheadline)
                            .tint(OpenHaylouTheme.accent)

                            VStack(alignment: .leading, spacing: 2) {
                                let shownBright = Int((draftLedBrightness ?? Double(per.ledBrightnessPct)).rounded())
                                HStack {
                                    Text("LED brightness")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(shownBright)%")
                                        .font(.caption.weight(.medium).monospacedDigit())
                                }
                                Slider(
                                    value: Binding(
                                        get: { draftLedBrightness ?? Double(per.ledBrightnessPct) },
                                        set: { draftLedBrightness = $0 }
                                    ),
                                    in: 5...100,
                                    step: 5,
                                    onEditingChanged: { editing in
                                        if !editing, let committed = draftLedBrightness {
                                            draftLedBrightness = nil
                                            var next = per
                                            next.ledBrightnessPct = Int(committed.rounded())
                                            store.updatePeripherals(next)
                                        }
                                    }
                                )
                                .tint(OpenHaylouTheme.accent)
                            }
                        }
                    }

                    Divider()

                    Toggle("IMU wear detection", isOn: Binding(
                        get: { per.imuWearEnabled },
                        set: { v in
                            var next = per
                            next.imuWearEnabled = v
                            store.updatePeripherals(next)
                        }
                    ))
                    .font(.subheadline.weight(.medium))
                    .tint(OpenHaylouTheme.accent)

                    Toggle("Head-shake Speak-to-Chat gate", isOn: Binding(
                        get: { per.imuHeadShakeStcGate },
                        set: { v in
                            var next = per
                            next.imuHeadShakeStcGate = v
                            store.updatePeripherals(next)
                        }
                    ))
                    .font(.subheadline)
                    .tint(OpenHaylouTheme.accent)

                    VStack(alignment: .leading, spacing: 2) {
                        let shownAutoOff = Int((draftAutoOff ?? Double(per.autoOffMinutes)).rounded())
                        HStack {
                            Text("Auto sleep")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(shownAutoOff == 0 ? "Off" : "\(shownAutoOff) min")
                                .font(.caption.weight(.medium).monospacedDigit())
                        }
                        Slider(
                            value: Binding(
                                get: { draftAutoOff ?? Double(per.autoOffMinutes) },
                                set: { draftAutoOff = $0 }
                            ),
                            in: 0...120,
                            step: 5,
                            onEditingChanged: { editing in
                                if !editing, let committed = draftAutoOff {
                                    draftAutoOff = nil
                                    var next = per
                                    next.autoOffMinutes = Int(committed.rounded())
                                    store.updatePeripherals(next)
                                }
                            }
                        )
                        .tint(OpenHaylouTheme.accent)
                    }
                }
            }
        }
    }
}

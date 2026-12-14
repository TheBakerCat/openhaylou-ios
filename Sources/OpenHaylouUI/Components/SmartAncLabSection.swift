// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Capability-gated Smart ANC v2 Lab panel (Auto toggles, Geek sliders, Fit/Seal calibration, live telemetry).
public struct SmartAncLabSection: View {
    @Bindable public var store: OpenHaylouDeviceStore

    @State private var draftConfig: PhonSmartAncConfig?
    @State private var draftFitMaxBoostDb: Double?

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    private var activeConfig: PhonSmartAncConfig {
        draftConfig ?? store.phonSmartAncConfig
    }

    private var activeFitMaxBoostDb: Double {
        draftFitMaxBoostDb ?? (Double(store.phonFitMaxBoostDbX10) / 10.0)
    }

    private var caps: DeviceCapabilities { store.capabilities }
    private var telem: PhonSmartAncTelemetry { store.phonSmartAncTelemetry }
    private var fit: PhonFitCalibResult { store.phonFitCalibResult }

    private var labStatusBadge: String {
        let ffPct = Int((Double(telem.effFfQ14) * 100.0 / 16384.0).rounded())
        let fbPct = Int((Double(telem.effFbQ14) * 100.0 / 16384.0).rounded())
        return "\(activeConfig.quietRoomMode.title) · \(ffPct)/\(fbPct)%"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Smart ANC Lab")

            CollapsibleGlassCard(
                title: "Advanced ANC Tuning",
                symbol: "waveform.path.ecg",
                statusBadge: labStatusBadge,
                isExpanded: false
            ) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    HStack {
                        Text("Live DSP & Seal Calibration")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Task { await store.refreshSmartAncTelemetry() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    }

                    if caps.supportsQuietRoomAnc {
                        quietRoomCard
                    }
                    if caps.supportsWindNoiseReduction || caps.supportsHoodMode {
                        windAndHoodCard
                    }
                    if caps.supportsFitSealCalib {
                        fitCalibrationCard
                    }
                    if caps.supportsAntiShockDrc || caps.supportsHumNotchTracker {
                        shockAndHumCard
                    }
                    if caps.supportsTransparencyProfiles || caps.supportsSpeakToChat {
                        transparencyAndSpeakCard
                    }
                }
            }
        }
        .onChange(of: store.phonSmartAncConfig) { _, newValue in
            draftConfig = newValue
        }
        .onChange(of: store.phonFitMaxBoostDbX10) { _, newValue in
            draftFitMaxBoostDb = Double(newValue) / 10.0
        }
    }

    // MARK: - Quiet Room & Gain

    @ViewBuilder
    private var quietRoomCard: some View {
        let cfg = activeConfig
        let effFfPct = Int((Double(telem.effFfQ14) * 100.0 / 16384.0).rounded())
        let effFbPct = Int((Double(telem.effFbQ14) * 100.0 / 16384.0).rounded())

        OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                HStack {
                    AlignedRowLabel(symbol: "waveform.path.ecg", title: "Quiet Room & Gain")
                    Spacer()
                    Text("FF \(effFfPct)% · FB \(effFbPct)% · LF \(telem.ambientLfDb) dB")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Picker("Quiet Room Preset", selection: Binding(
                    get: { cfg.quietRoomMode },
                    set: { mode in
                        var next = cfg
                        next.quietRoomMode = mode
                        commitConfig(next)
                    }
                )) {
                    ForEach(PhonQuietRoomMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                sliderRow(
                    title: "Manual FF Gain (Geek)",
                    valueText: "\(Int((Double(cfg.manualFfQ14) * 100.0 / 16384.0).rounded()))%",
                    value: Binding(
                        get: { Double(cfg.manualFfQ14) * 100.0 / 16384.0 },
                        set: { pct in
                            var next = cfg
                            next.quietRoomMode = .manualGeek
                            next.manualFfQ14 = UInt16(max(0, min(16384, Int((pct * 16384.0 / 100.0).rounded()))))
                            draftConfig = next
                        }
                    ),
                    in: 0...100,
                    step: 1
                )

                sliderRow(
                    title: "Manual FB Gain (Geek)",
                    valueText: "\(Int((Double(cfg.manualFbQ14) * 100.0 / 16384.0).rounded()))%",
                    value: Binding(
                        get: { Double(cfg.manualFbQ14) * 100.0 / 16384.0 },
                        set: { pct in
                            var next = cfg
                            next.quietRoomMode = .manualGeek
                            next.manualFbQ14 = UInt16(max(0, min(16384, Int((pct * 16384.0 / 100.0).rounded()))))
                            draftConfig = next
                        }
                    ),
                    in: 0...100,
                    step: 1
                )

                sliderRow(
                    title: "Quiet Room Min FB Floor",
                    valueText: "\(cfg.quietMinFbPct)%",
                    value: Binding(
                        get: { Double(cfg.quietMinFbPct) },
                        set: { pct in
                            var next = cfg
                            next.quietMinFbPct = max(10, min(100, Int(pct.rounded())))
                            draftConfig = next
                        }
                    ),
                    in: 10...100,
                    step: 1
                )
            }
        }
    }

    // MARK: - Wind & Hood

    @ViewBuilder
    private var windAndHoodCard: some View {
        let cfg = activeConfig
        OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                AlignedRowLabel(symbol: "wind", title: "Wind & Hood Mitigation")

                if caps.supportsWindNoiseReduction {
                    HStack {
                        Text("Wind")
                            .font(.subheadline)
                        Spacer()
                        Text("\(telem.windLevelPct)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(telem.windLevelPct), total: 100)
                        .tint(OpenHaylouTheme.accent)
                    Picker("Wind Mode", selection: Binding(
                        get: { cfg.windMode },
                        set: { mode in
                            var next = cfg
                            next.windMode = mode
                            commitConfig(next)
                        }
                    )) {
                        ForEach(PhonWindMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    sliderRow(
                        title: "Wind Sensitivity",
                        valueText: "\(cfg.windSens)%",
                        value: Binding(
                            get: { Double(cfg.windSens) },
                            set: { val in
                                var next = cfg
                                next.windSens = max(0, min(100, Int(val.rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 0...100,
                        step: 1
                    )
                }

                if caps.supportsWindNoiseReduction && caps.supportsHoodMode {
                    Divider()
                }

                if caps.supportsHoodMode {
                    HStack {
                        Text("Hood Mode")
                            .font(.subheadline)
                        Spacer()
                        Text("\(telem.hoodLevelPct)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(telem.hoodLevelPct), total: 100)
                        .tint(OpenHaylouTheme.accent)
                    Picker("Hood Mode", selection: Binding(
                        get: { cfg.hoodMode },
                        set: { mode in
                            var next = cfg
                            next.hoodMode = mode
                            commitConfig(next)
                        }
                    )) {
                        ForEach(PhonHoodMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    sliderRow(
                        title: "Hood Rustle Sensitivity",
                        valueText: "\(cfg.hoodSens)%",
                        value: Binding(
                            get: { Double(cfg.hoodSens) },
                            set: { val in
                                var next = cfg
                                next.hoodSens = max(0, min(100, Int(val.rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 0...100,
                        step: 1
                    )
                }
            }
        }
    }

    // MARK: - Fit / Seal Calibration

    @ViewBuilder
    private var fitCalibrationCard: some View {
        OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                HStack {
                    AlignedRowLabel(symbol: "ear.badge.checkmark", title: "Fit / Seal Calibration")
                    Spacer()
                    Text(fit.fitState.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(fit.fitState == .ready ? OpenHaylouTheme.accent : .secondary)
                }

                HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                    Button("Calibrate Reference") {
                        Task {
                            await store.runFitCalibration(
                                action: .captureRef,
                                compEnabled: store.phonFitCompEnabled,
                                maxBoostDbX10: Int((activeFitMaxBoostDb * 10.0).rounded())
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OpenHaylouTheme.accent)

                    Button("Check Seal") {
                        Task {
                            await store.runFitCalibration(
                                action: .runCheck,
                                compEnabled: store.phonFitCompEnabled,
                                maxBoostDbX10: Int((activeFitMaxBoostDb * 10.0).rounded())
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                }

                HStack(spacing: OpenHaylouTheme.Spacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Left: \(fit.sealScoreLPct)% (\(Self.formatDbX10(fit.leakLDbX10)))")
                            .font(.caption.monospacedDigit())
                        ProgressView(value: Double(fit.sealScoreLPct), total: 100)
                            .tint(OpenHaylouTheme.accent)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Right: \(fit.sealScoreRPct)% (\(Self.formatDbX10(fit.leakRDbX10)))")
                            .font(.caption.monospacedDigit())
                        ProgressView(value: Double(fit.sealScoreRPct), total: 100)
                            .tint(OpenHaylouTheme.accent)
                    }
                }

                Toggle(isOn: Binding(
                    get: { store.phonFitCompEnabled },
                    set: { enabled in
                        Task {
                            await store.runFitCalibration(
                                action: .setCompCfg,
                                compEnabled: enabled,
                                maxBoostDbX10: Int((activeFitMaxBoostDb * 10.0).rounded())
                            )
                        }
                    }
                )) {
                    Text("Bass Seal Compensation")
                        .font(.subheadline)
                }
                .tint(OpenHaylouTheme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Max Bass Boost")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "+%.1f dB", activeFitMaxBoostDb))
                            .font(.caption.monospacedDigit())
                    }
                    Slider(
                        value: Binding(
                            get: { activeFitMaxBoostDb },
                            set: { draftFitMaxBoostDb = $0 }
                        ),
                        in: 1.0...6.0,
                        step: 0.5,
                        onEditingChanged: { editing in
                            if !editing {
                                Task {
                                    await store.runFitCalibration(
                                        action: .setCompCfg,
                                        compEnabled: store.phonFitCompEnabled,
                                        maxBoostDbX10: Int((activeFitMaxBoostDb * 10.0).rounded())
                                    )
                                }
                            }
                        }
                    )
                    .tint(OpenHaylouTheme.accent)
                }
            }
        }
    }

    // MARK: - Anti-Shock DRC & Dynamic Hum Eliminator

    @ViewBuilder
    private var shockAndHumCard: some View {
        let cfg = activeConfig
        OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                if caps.supportsAntiShockDrc {
                    Toggle(isOn: Binding(
                        get: { cfg.antiShockEnabled },
                        set: { enabled in
                            var next = cfg
                            next.antiShockEnabled = enabled
                            commitConfig(next)
                        }
                    )) {
                        AlignedRowLabel(symbol: "bolt.shield", title: "Anti-Shock DRC")
                    }
                    .tint(OpenHaylouTheme.accent)

                    sliderRow(
                        title: "Shock Sensitivity",
                        valueText: "\(cfg.antiShockSens)%",
                        value: Binding(
                            get: { Double(cfg.antiShockSens) },
                            set: { val in
                                var next = cfg
                                next.antiShockSens = max(0, min(100, Int(val.rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 0...100,
                        step: 1
                    )
                }

                if caps.supportsAntiShockDrc && caps.supportsHumNotchTracker {
                    Divider()
                }

                if caps.supportsHumNotchTracker {
                    Toggle(isOn: Binding(
                        get: { cfg.humEnabled },
                        set: { enabled in
                            var next = cfg
                            next.humEnabled = enabled
                            commitConfig(next)
                        }
                    )) {
                        AlignedRowLabel(symbol: "tuningfork", title: "Dynamic Hum Eliminator")
                    }
                    .tint(OpenHaylouTheme.accent)

                    HStack {
                        Text("Locked Notch")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(telem.humFreqHz > 0
                             ? "\(telem.humFreqHz) Hz (\(Self.formatDbX10(telem.humProminenceDbX10)))"
                             : "Unlocked")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(telem.humFreqHz > 0 ? OpenHaylouTheme.accent : .secondary)
                    }

                    sliderRow(
                        title: "Tracker Interval",
                        valueText: "\(cfg.humIntervalMs) ms",
                        value: Binding(
                            get: { Double(cfg.humIntervalMs) },
                            set: { val in
                                var next = cfg
                                next.humIntervalMs = max(40, min(2000, Int(val.rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 40...2000,
                        step: 20
                    )

                    sliderRow(
                        title: "Max Boost",
                        valueText: Self.formatDbX10(cfg.humMaxBoostDbX10),
                        value: Binding(
                            get: { Double(cfg.humMaxBoostDbX10) / 10.0 },
                            set: { val in
                                var next = cfg
                                next.humMaxBoostDbX10 = max(10, min(60, Int((val * 10.0).rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 1.0...6.0,
                        step: 0.5
                    )

                    sliderRow(
                        title: "Notch Q",
                        valueText: String(format: "%.1f", Double(cfg.humQX10) / 10.0),
                        value: Binding(
                            get: { Double(cfg.humQX10) / 10.0 },
                            set: { val in
                                var next = cfg
                                next.humQX10 = max(20, min(100, Int((val * 10.0).rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 2.0...10.0,
                        step: 0.5
                    )
                }
            }
        }
    }

    // MARK: - Transparency 2.0 & Speak-to-Chat

    @ViewBuilder
    private var transparencyAndSpeakCard: some View {
        let cfg = activeConfig
        OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                if caps.supportsTransparencyProfiles {
                    AlignedRowLabel(symbol: "ear", title: "Transparency 2.0")
                    Picker("Transparency Profile", selection: Binding(
                        get: { cfg.transProfile },
                        set: { prof in
                            var next = cfg
                            next.transProfile = prof
                            commitConfig(next)
                        }
                    )) {
                        ForEach(PhonTransProfile.allCases) { prof in
                            Text(prof.title).tag(prof)
                        }
                    }
                    .pickerStyle(.segmented)

                    sliderRow(
                        title: "Transparency Gain",
                        valueText: "\(Int((Double(cfg.transGainQ14) * 100.0 / 16384.0).rounded()))%",
                        value: Binding(
                            get: { Double(cfg.transGainQ14) * 100.0 / 16384.0 },
                            set: { pct in
                                var next = cfg
                                next.transProfile = .customGain
                                next.transGainQ14 = UInt16(max(0, min(24576, Int((pct * 16384.0 / 100.0).rounded()))))
                                draftConfig = next
                            }
                        ),
                        in: 0...150,
                        step: 5
                    )
                }

                if caps.supportsTransparencyProfiles && caps.supportsSpeakToChat {
                    Divider()
                }

                if caps.supportsSpeakToChat {
                    Toggle(isOn: Binding(
                        get: { cfg.speakToChatEnabled },
                        set: { enabled in
                            var next = cfg
                            next.speakToChatEnabled = enabled
                            commitConfig(next)
                        }
                    )) {
                        AlignedRowLabel(symbol: "bubble.left.and.waveform", title: "Speak-to-Chat")
                    }
                    .tint(OpenHaylouTheme.accent)

                    sliderRow(
                        title: "Voice Sensitivity",
                        valueText: "\(cfg.speakSens)%",
                        value: Binding(
                            get: { Double(cfg.speakSens) },
                            set: { val in
                                var next = cfg
                                next.speakSens = max(0, min(100, Int(val.rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 0...100,
                        step: 1
                    )

                    sliderRow(
                        title: "Hold Duration",
                        valueText: "\(cfg.speakHoldS) s",
                        value: Binding(
                            get: { Double(cfg.speakHoldS) },
                            set: { val in
                                var next = cfg
                                next.speakHoldS = max(2, min(20, Int(val.rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 2...20,
                        step: 1
                    )

                    sliderRow(
                        title: "Media Duck",
                        valueText: "\(cfg.speakDuckPct)%",
                        value: Binding(
                            get: { Double(cfg.speakDuckPct) },
                            set: { val in
                                var next = cfg
                                next.speakDuckPct = max(0, min(90, Int(val.rounded())))
                                draftConfig = next
                            }
                        ),
                        in: 0...90,
                        step: 5
                    )
                }
            }
        }
    }

    // MARK: - Helpers

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
            }
            Slider(value: value, in: range, step: step) { editing in
                if !editing {
                    commitConfig(activeConfig)
                }
            }
            .tint(OpenHaylouTheme.accent)
        }
    }

    private func commitConfig(_ next: PhonSmartAncConfig) {
        draftConfig = next
        Task {
            await store.updateSmartAncConfig(next)
        }
    }

    private static func formatDbX10(_ value: Int) -> String {
        let sign = value < 0 ? "-" : "+"
        let absV = abs(value)
        return "\(sign)\(absV / 10).\(absV % 10) dB"
    }
}

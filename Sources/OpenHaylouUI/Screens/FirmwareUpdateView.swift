// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import UniformTypeIdentifiers
import OpenHaylouKit

/// Clean Apple Software Update-inspired Firmware screen:
/// - Displays current headphone firmware version with zero technical clutter
/// - Verifies local update packages via `core` and guides installation in plain human language
public struct FirmwareUpdateView: View {
    @Bindable public var store: OpenHaylouDeviceStore

    @State private var isImportingFile = false
    @State private var isConfirmingOta = false
    @State private var isShowingDeviceLogs = false
    @State private var isShowingUpdateSheet = false
    @State private var pendingSwitchBank: UInt8?
    @State private var isConfirmingMaskromDfu = false

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
                currentVersionHero

                automaticUpdatesSection

                if store.capabilities.supportsAnyFirmwareUpdate {
                    localUpdateSection
                }

                if store.firmwareFlavor == .phon {
                    recoveryAndDiagnosticsSection
                }
            }
            .padding(OpenHaylouTheme.Spacing.lg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(OpenHaylouTheme.pageBackground)
        .navigationTitle("Firmware")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileImporter(
            isPresented: $isImportingFile,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    store.inspectUfwFile(at: first)
                }
            case .failure:
                store.lastBannerMessage = "Couldn't open the selected file."
            }
        }
        .confirmationDialog(
            "Install Headphone Update?",
            isPresented: $isConfirmingOta,
            titleVisibility: .visible
        ) {
            Button("Install Now") {
                Task { await store.startOtaUpdate() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Keep your headphones turned on and nearby until the update finishes and they restart.")
        }
        .confirmationDialog(
            "Switch Active Firmware Bank?",
            isPresented: Binding(
                get: { pendingSwitchBank != nil },
                set: { if !$0 { pendingSwitchBank = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingSwitchBank {
                Button("Switch to Bank \(target)") {
                    pendingSwitchBank = nil
                    Task { await store.switchPhonBank(to: target) }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingSwitchBank = nil
            }
        } message: {
            Text("Your headphones will restart from the selected firmware bank.")
        }
        .confirmationDialog(
            "Reboot to USB DFU Mode?",
            isPresented: $isConfirmingMaskromDfu,
            titleVisibility: .visible
        ) {
            Button("Reboot to USB DFU", role: .destructive) {
                Task { await store.rebootPhonToMaskromDfu() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Bluetooth will disconnect and the headphones will enter USB recovery mode until power-cycled.")
        }
        .sheet(isPresented: $isShowingDeviceLogs) {
            DeviceLogsSheetView(store: store)
        }
        .sheet(isPresented: $isShowingUpdateSheet) {
            if let summary = store.availableUpdates {
                UpdateAvailableSheetView(store: store, summary: summary)
            }
        }
    }

    private var displayedModelName: String {
        if store.firmwareFlavor == .phon, let bi = store.phonBuildInfo, !bi.modelName.isEmpty {
            return bi.modelName
        }
        return store.identity.modelDisplayName
    }

    private var displayedFirmwareVersion: String {
        if store.firmwareFlavor == .phon, let bi = store.phonBuildInfo, !bi.versionString.isEmpty {
            return bi.isRelease ? "v\(bi.versionString)" : bi.versionString
        }
        return store.identity.firmwareVersion
    }

    private var activeBankNumber: Int {
        store.phonBuildInfo?.activeBank ?? store.phonActiveBank
    }

    @ViewBuilder
    private var currentVersionHero: some View {
        VStack(spacing: OpenHaylouTheme.Spacing.sm) {
            ZStack {
                Circle()
                    .fill(OpenHaylouTheme.accent.opacity(0.10))
                    .frame(width: 68, height: 68)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(OpenHaylouTheme.accent)
            }
            .liquidGlassSurface(cornerRadius: 34, interactive: false)
            .accessibilityHidden(true)

            Text(displayedModelName)
                .font(.headline)

            Text("Firmware \(displayedFirmwareVersion)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)

            if store.firmwareFlavor == .phon {
                Text("Active Bank: Bank \(activeBankNumber)")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, OpenHaylouTheme.Spacing.sm)
                    .padding(.vertical, 4)
                    .background(OpenHaylouTheme.raisedSurface, in: Capsule())
            }

            if store.ufwReport == nil {
                Text("Your headphones are running the installed software.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(OpenHaylouTheme.Spacing.lg)
        .frame(maxWidth: .infinity)
        .liquidGlassSurface(cornerRadius: OpenHaylouTheme.Radius.stage, interactive: false)
    }

    @ViewBuilder
    private var automaticUpdatesSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Release Updates")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    HStack {
                        AlignedRowLabel(
                            symbol: "arrow.triangle.2.circlepath",
                            title: "Check Automatically"
                        )
                        Spacer()
                        Picker("Check Automatically", selection: $store.updateCheckInterval) {
                            ForEach(UpdateCheckInterval.allCases) { interval in
                                Text(interval.rawValue).tag(interval)
                            }
                        }
                        .labelsHidden()
                    }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(updateStatusTitle)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            if let checkedAt = store.availableUpdates?.checkedAt {
                                Text("Last checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if store.availableUpdates?.hasAnyUpdate == true {
                            Button("Review") {
                                isShowingUpdateSheet = true
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                            .padding(.vertical, 7)
                            .background(OpenHaylouTheme.accent, in: Capsule())
                            .buttonStyle(.plain)
                        }
                        Button(store.isCheckingUpdates ? "Checking…" : "Check Now") {
                            Task { await store.checkForUpdates(manual: true) }
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                        .padding(.vertical, 7)
                        .liquidGlassCapsule(interactive: true)
                        .buttonStyle(.plain)
                        .disabled(store.isCheckingUpdates || store.otaPhase.isRunning)
                    }
                }
            }
        }
    }

    private var updateStatusTitle: String {
        if store.isCheckingUpdates {
            return "Checking GitHub Releases…"
        }
        if let summary = store.availableUpdates {
            if summary.hasAnyUpdate {
                return "Update available"
            }
            return "Up to date"
        }
        return "Check GitHub Releases"
    }

    @ViewBuilder
    private var recoveryAndDiagnosticsSection: some View {
        let bi = store.phonBuildInfo
        let canSwitch = store.capabilities.supportsBankSwitch && !store.otaPhase.isRunning && store.connectionState == .connected
        let bank1Disabled = !canSwitch || activeBankNumber == 1 || (bi != nil && !bi!.bank1Valid)
        let bank2Disabled = !canSwitch || activeBankNumber == 2 || (bi != nil && !bi!.bank2Valid)

        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Phon Maintenance")

            CollapsibleGlassCard(
                title: "Recovery & Diagnostics",
                symbol: "wrench.and.screwdriver",
                statusBadge: "Bank \(activeBankNumber)",
                isExpanded: false
            ) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    HStack {
                        AlignedRowLabel(
                            symbol: "square.stack.3d.up",
                            title: "Active Bank",
                            subtitle: bankSubtitle(bi)
                        )
                        Spacer()
                        Text("Bank \(activeBankNumber)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(OpenHaylouTheme.accent)
                    }

                    HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                        Button("Switch to Bank 1") {
                            pendingSwitchBank = 1
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule(isSelected: activeBankNumber == 1, interactive: !bank1Disabled)
                        .buttonStyle(.plain)
                        .disabled(bank1Disabled)

                        Button("Switch to Bank 2") {
                            pendingSwitchBank = 2
                        }
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule(isSelected: activeBankNumber == 2, interactive: !bank2Disabled)
                        .buttonStyle(.plain)
                        .disabled(bank2Disabled)
                    }

                    Divider()

                    HStack {
                        AlignedRowLabel(
                            symbol: "doc.text.magnifyingglass",
                            title: "Device Logs",
                            subtitle: "Crash dumps and runtime ring"
                        )
                        Spacer()
                        Button("View Logs") {
                            isShowingDeviceLogs = true
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                        .padding(.vertical, 7)
                        .liquidGlassCapsule(interactive: true)
                        .buttonStyle(.plain)
                        .disabled(store.connectionState != .connected)
                    }

                    Divider()

                    Button(role: .destructive) {
                        isConfirmingMaskromDfu = true
                    } label: {
                        HStack {
                            AlignedRowLabel(
                                symbol: "cable.connector",
                                title: "Reboot to USB DFU",
                                tint: OpenHaylouTheme.negative
                            )
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.connectionState != .connected || store.otaPhase.isRunning)
                }
            }
        }
    }

    private func bankSubtitle(_ bi: PhonBuildInfo?) -> String {
        guard let bi else { return "Dual-bank firmware storage" }
        let b1 = bi.bank1Valid ? "Bank 1 ready" : "Bank 1 empty"
        let b2 = bi.bank2Valid ? "Bank 2 ready" : "Bank 2 empty"
        return "\(b1) · \(b2)"
    }

    @ViewBuilder
    private var localUpdateSection: some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Software Update")

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.md) {
                    HStack {
                        AlignedRowLabel(
                            symbol: "arrow.down.circle.fill",
                            title: "Update Package",
                            subtitle: store.ufwReport == nil ? "Select an official firmware file" : nil
                        )
                        Spacer()
                        Button(store.ufwReport == nil ? "Choose File…" : "Change…") {
                            isImportingFile = true
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                        .padding(.vertical, 7)
                        .liquidGlassCapsule(interactive: true)
                        .buttonStyle(.plain)
                        .disabled(store.otaPhase.isRunning)
                    }

                    if let report = store.ufwReport {
                        Divider()

                        HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                            Image(systemName: report.isValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(report.isValid ? OpenHaylouTheme.positive : OpenHaylouTheme.negative)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(report.fileName)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(
                                    report.isValid
                                        ? "Verified headphone update · \(ByteCountFormatter.string(fromByteCount: Int64(report.fileSizeBytes), countStyle: .file))"
                                        : (report.summaryMessage.isEmpty ? "This file isn't a valid headphone update." : report.summaryMessage)
                                )
                                .font(.footnote)
                                .foregroundStyle(report.isValid ? .secondary : OpenHaylouTheme.negative)
                            }
                            Spacer()
                        }

                        if report.isValid {
                            Divider()

                            if store.otaPhase.isRunning || store.otaPhase == .completed {
                                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
                                    HStack {
                                        Text(store.otaPhase.title)
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        if store.canCancelActiveOta {
                                            Button("Cancel") {
                                                store.cancelOtaHandshake()
                                            }
                                            .font(.footnote.weight(.medium))
                                            .foregroundStyle(OpenHaylouTheme.negative)
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    if let progress = store.otaPhase.progressFraction {
                                        ProgressView(value: progress)
                                            .tint(OpenHaylouTheme.accent)
                                    }
                                }
                            } else if case .failed(let reason) = store.otaPhase {
                                Text(reason)
                                    .font(.footnote)
                                    .foregroundStyle(OpenHaylouTheme.negative)
                            }

                            if !store.battery.meetsOtaSafetyThreshold {
                                Label(
                                    "Charge your headphones to at least 50% before updating.",
                                    systemImage: "battery.25percent"
                                )
                                .font(.footnote)
                                .foregroundStyle(OpenHaylouTheme.caution)
                            }

                            let canInstall = report.isValid
                                && store.battery.meetsOtaSafetyThreshold
                                && !store.otaPhase.isRunning
                                && store.connectionState == .connected

                            Button {
                                isConfirmingOta = true
                            } label: {
                                Text(store.otaPhase == .completed ? "Reinstall Update" : "Install Update")
                                    .font(.body.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(OpenHaylouTheme.accent)
                            .disabled(!canInstall)
                        }
                    }
                }
            }
        }
    }
}

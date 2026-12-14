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

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
                currentVersionHero

                if store.capabilities.supportsAnyFirmwareUpdate {
                    localUpdateSection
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

            Text(store.identity.modelDisplayName)
                .font(.headline)

            Text("Firmware \(store.identity.firmwareVersion)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)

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

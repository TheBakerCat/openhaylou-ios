// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Release notes & action sheet for GitHub Releases app and firmware updates.
public struct UpdateAvailableSheetView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    public let summary: AvailableUpdatesSummary

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    public init(store: OpenHaylouDeviceStore, summary: AvailableUpdatesSummary) {
        self.store = store
        self.summary = summary
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.lg) {
                    if let fw = summary.firmwareRelease {
                        firmwareCard(fw)
                    }

                    if let app = summary.appRelease {
                        appCard(app)
                    }

                    actionsSection
                }
                .padding(OpenHaylouTheme.Spacing.lg)
            }
            .background(OpenHaylouTheme.pageBackground)
            .navigationTitle("Software Updates")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") {
                        store.dismissUpdateBannerForSession()
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func firmwareCard(_ release: GitHubReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("Headphone Firmware", trailingMeta: release.tagName)

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                    HStack {
                        AlignedRowLabel(
                            symbol: "headphones",
                            title: release.name.isEmpty ? "Phon Firmware \(release.tagName)" : release.name,
                            subtitle: summary.currentFirmwareVersion.map { "Installed: \($0)" }
                        )
                        Spacer()
                    }

                    if !release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Divider()
                        Text(release.body)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    Label(
                        "Package integrity is verified against SHA256SUMS.txt before wireless transfer.",
                        systemImage: "checkmark.shield.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(OpenHaylouTheme.positive)

                    if !store.battery.meetsOtaSafetyThreshold {
                        Label(
                            "Charge your headphones to at least 50% before installing firmware.",
                            systemImage: "battery.25percent"
                        )
                        .font(.caption)
                        .foregroundStyle(OpenHaylouTheme.caution)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func appCard(_ release: GitHubReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
            OpenHaylouSectionHeader("iOS App", trailingMeta: release.tagName)

            OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.sm) {
                    AlignedRowLabel(
                        symbol: "iphone",
                        title: release.name.isEmpty ? "OpenHaylou \(release.tagName)" : release.name,
                        subtitle: "Installed: \(summary.currentAppVersion)"
                    )

                    if !release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Divider()
                        Text(release.body)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var actionsSection: some View {
        VStack(spacing: OpenHaylouTheme.Spacing.sm) {
            if let app = summary.appRelease, summary.firmwareRelease != nil {
                Button {
                    openURL(app.htmlURL)
                    Task {
                        await store.downloadAndInstallLatestFirmwareUpdate()
                        dismiss()
                    }
                } label: {
                    actionLabel(
                        store.isDownloadingFirmwareUpdate ? "Downloading & Verifying…" : "Update Both",
                        primary: true
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(OpenHaylouTheme.accent)
                .disabled(store.isDownloadingFirmwareUpdate || store.otaPhase.isRunning || !store.battery.meetsOtaSafetyThreshold)
            }

            if summary.firmwareRelease != nil {
                Button {
                    Task {
                        await store.downloadAndInstallLatestFirmwareUpdate()
                        dismiss()
                    }
                } label: {
                    actionLabel(
                        store.isDownloadingFirmwareUpdate ? "Downloading & Verifying…" : "Install Firmware Update",
                        primary: summary.appRelease == nil
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(summary.appRelease == nil ? OpenHaylouTheme.accent : OpenHaylouTheme.raisedSurface)
                .disabled(store.isDownloadingFirmwareUpdate || store.otaPhase.isRunning || !store.battery.meetsOtaSafetyThreshold)
            }

            if let app = summary.appRelease {
                Button {
                    openURL(app.htmlURL)
                    dismiss()
                } label: {
                    actionLabel("Open App Release Page", primary: summary.firmwareRelease == nil)
                }
                .buttonStyle(.borderedProminent)
                .tint(summary.firmwareRelease == nil ? OpenHaylouTheme.accent : OpenHaylouTheme.raisedSurface)
            }

            Button {
                store.skipAvailableUpdates()
                dismiss()
            } label: {
                Text("Skip This Version")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
        }
    }

    private func actionLabel(_ title: String, primary: Bool) -> some View {
        Text(title)
            .font(.body.weight(.semibold))
            .foregroundStyle(primary ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
    }
}

// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Diagnostics sheet displaying Phon runtime logs and crash dumps with filtering,
/// date/time sorting, clipboard copy, and `ShareLink` export.
public struct DeviceLogsSheetView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [DeviceLogEntry] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var filter: DeviceLogFilter = .all
    @State private var sortOrder: DeviceLogSortOrder = .newestFirst
    @State private var copiedFeedback = false

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    private var visibleEntries: [DeviceLogEntry] {
        let filtered = entries.filter { entry in
            switch filter {
            case .all: return true
            case .crash: return entry.category == .crash
            case .runtime: return entry.category == .runtime
            }
        }
        return filtered.sorted { lhs, rhs in
            switch sortOrder {
            case .newestFirst:
                return lhs.capturedAt > rhs.capturedAt
            case .oldestFirst:
                return lhs.capturedAt < rhs.capturedAt
            }
        }
    }

    private var exportText: String {
        let header = "Phon Device Logs · \(store.identity.modelDisplayName) (\(store.identity.firmwareVersion))\n"
        let body = visibleEntries.map { entry in
            let dateStr = entry.capturedAt.formatted(date: .abbreviated, time: .standard)
            let uptimeStr = entry.formattedUptime.map { " [uptime \($0)]" } ?? ""
            return "[\(dateStr)]\(uptimeStr) \(entry.formattedExport)"
        }.joined(separator: "\n")
        return header + "\n" + body
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: OpenHaylouTheme.Spacing.md) {
                VStack(spacing: OpenHaylouTheme.Spacing.sm) {
                    Picker("Category", selection: $filter) {
                        ForEach(DeviceLogFilter.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text("\(visibleEntries.count) entries")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("Sort", selection: $sortOrder) {
                            ForEach(DeviceLogSortOrder.allCases) { order in
                                Text(order.rawValue).tag(order)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                .padding(.top, OpenHaylouTheme.Spacing.xs)

                if isLoading && entries.isEmpty {
                    Spacer()
                    ProgressView("Reading device logs…")
                    Spacer()
                } else if let loadError, entries.isEmpty {
                    Spacer()
                    VStack(spacing: OpenHaylouTheme.Spacing.sm) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title2)
                            .foregroundStyle(OpenHaylouTheme.caution)
                        Text(loadError)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Retry") {
                            Task { await loadLogs() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(OpenHaylouTheme.Spacing.lg)
                    Spacer()
                } else if visibleEntries.isEmpty {
                    Spacer()
                    Text("No matching log entries.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    List(visibleEntries) { entry in
                        logRow(entry)
                    }
                    #if os(iOS)
                    .listStyle(.insetGrouped)
                    #endif
                }
            }
            .background(OpenHaylouTheme.pageBackground)
            .navigationTitle("Device Logs")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        Task { await loadLogs() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("Refresh logs")

                    Button {
                        copyLogsToClipboard()
                    } label: {
                        Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(visibleEntries.isEmpty)
                    .accessibilityLabel("Copy logs")

                    if !visibleEntries.isEmpty {
                        ShareLink(
                            item: exportText,
                            subject: Text("Phon Device Logs"),
                            message: Text("Diagnostic logs exported from Haylou Audio")
                        ) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
            .task {
                await loadLogs()
            }
        }
    }

    @ViewBuilder
    private func logRow(_ entry: DeviceLogEntry) -> some View {
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xxs) {
            HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                Text(entry.category.rawValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        entry.category == .crash ? OpenHaylouTheme.negative : OpenHaylouTheme.accent,
                        in: Capsule()
                    )

                Text(entry.capturedAt.formatted(date: .omitted, time: .standard))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                if let uptime = entry.formattedUptime {
                    Text("· \(uptime)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            Text(entry.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)

            Text(entry.detail)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }

    private func loadLogs() async {
        isLoading = true
        loadError = nil
        do {
            entries = try await store.fetchDeviceLogs()
        } catch {
            loadError = PiiRedactor.redact(error.localizedDescription)
        }
        isLoading = false
    }

    private func copyLogsToClipboard() {
        #if canImport(UIKit)
        UIPasteboard.general.string = exportText
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(exportText, forType: .string)
        #endif
        copiedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }
}

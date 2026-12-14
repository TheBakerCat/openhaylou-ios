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

    @State private var isLoading = false
    @State private var loadError: String?
    @State private var filter: DeviceLogFilter = .all
    @State private var sortOrder: DeviceLogSortOrder = .newestFirst
    @State private var copiedFeedback = false
    @State private var copiedEntryId: String?
    @State private var copiedEntryResetTask: Task<Void, Never>?

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    private var entries: [DeviceLogEntry] {
        store.deviceLogs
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
            let lhsDate = lhs.firstSeenAt ?? lhs.capturedAt
            let rhsDate = rhs.firstSeenAt ?? rhs.capturedAt
            if lhsDate != rhsDate {
                switch sortOrder {
                case .newestFirst:
                    return lhsDate > rhsDate
                case .oldestFirst:
                    return lhsDate < rhsDate
                }
            }
            let lhsSlot = lhs.slotIndex ?? Int.max
            let rhsSlot = rhs.slotIndex ?? Int.max
            if lhsSlot != rhsSlot {
                switch sortOrder {
                case .newestFirst:
                    return lhsSlot > rhsSlot
                case .oldestFirst:
                    return lhsSlot < rhsSlot
                }
            }
            return lhs.id < rhs.id
        }
    }

    private var exportText: String {
        let header = "Phon Device Logs · \(store.identity.modelDisplayName) (\(store.identity.firmwareVersion))\n"
        let body = visibleEntries.map { entry in
            let date = entry.firstSeenAt ?? entry.capturedAt
            let label = entry.category == .crash ? "First seen" : "Fetched"
            let dateStr = date.formatted(date: .abbreviated, time: .standard)
            let uptimeStr = entry.formattedUptime.map { " [uptime \($0)]" } ?? ""
            return "[\(label) \(dateStr)]\(uptimeStr) \(entry.formattedExport)"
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
                        HStack(spacing: 4) {
                            Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                            Text("Copy All")
                        }
                        .font(.subheadline.weight(.medium))
                    }
                    .disabled(visibleEntries.isEmpty)
                    .accessibilityLabel("Copy All")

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
        let isCopied = copiedEntryId == entry.id
        VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xxs) {
            HStack(alignment: .center, spacing: OpenHaylouTheme.Spacing.xs) {
                Text(entry.category.rawValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        entry.category == .crash ? OpenHaylouTheme.negative : OpenHaylouTheme.accent,
                        in: Capsule()
                    )

                Text(entryTimestampLabel(entry))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 4)

                Button {
                    copyEntryToClipboard(entry)
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isCopied ? OpenHaylouTheme.positive : .secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Capsule())
                        .liquidGlassCapsule(isSelected: isCopied, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCopied ? "Copied \(entry.title)" : "Copy \(entry.title)")
            }

            HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                Text(entry.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)

                if let uptime = entry.formattedUptime {
                    Text("· \(uptime)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Text(entry.body)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .animation(OpenHaylouTheme.controlAnimation, value: isCopied)
    }

    private func entryTimestampLabel(_ entry: DeviceLogEntry) -> String {
        let date = entry.firstSeenAt ?? entry.capturedAt
        if entry.category == .crash {
            return "First seen \(date.formatted(date: .abbreviated, time: .standard))"
        } else {
            return "Fetched \(date.formatted(date: .omitted, time: .standard))"
        }
    }

    private func singleEntryExportText(_ entry: DeviceLogEntry) -> String {
        let date = entry.firstSeenAt ?? entry.capturedAt
        let timestampPrefix = entry.category == .crash ? "First seen" : "Fetched"
        var metaParts = [
            entry.category.rawValue,
            "\(timestampPrefix) \(date.formatted(date: .abbreviated, time: .standard))"
        ]
        if let uptime = entry.formattedUptime {
            metaParts.append("Uptime \(uptime)")
        }
        let meta = metaParts.joined(separator: " · ")
        return "[\(entry.title)]\n\(meta)\n\(entry.body)"
    }

    private func loadLogs() async {
        isLoading = true
        loadError = nil
        do {
            try await store.loadDeviceLogs()
        } catch {
            loadError = PiiRedactor.redact(error.localizedDescription)
        }
        isLoading = false
    }

    private func copyEntryToClipboard(_ entry: DeviceLogEntry) {
        copyStringToPasteboard(singleEntryExportText(entry))
        copiedEntryResetTask?.cancel()
        copiedEntryId = entry.id
        copiedEntryResetTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, copiedEntryId == entry.id else { return }
            copiedEntryId = nil
        }
    }

    private func copyLogsToClipboard() {
        copyStringToPasteboard(exportText)
        copiedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }

    private func copyStringToPasteboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

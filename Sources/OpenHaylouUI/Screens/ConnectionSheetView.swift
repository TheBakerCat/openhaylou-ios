// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Universal Haylou Device Picker & Bluetooth Discovery sheet:
/// - Discovers nearby Haylou headphones and earbuds automatically over Bluetooth
/// - Lets users preview ANY official Haylou model (Over-Ear, Wireless Earbuds, Open-Ear) in Demo Mode
/// - Zero technical jargon, hex codes, or MAC strings
public struct ConnectionSheetView: View {
    @Bindable public var store: OpenHaylouDeviceStore
    @Environment(\.dismiss) private var dismiss
    #if DEBUG
    @State private var searchText = ""
    #endif

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    private var nearbyDevices: [DiscoveredHaylouDevice] {
        store.connectedAccessories + store.discoveredBleDevices
    }

    #if DEBUG
    private var filteredCatalog: [HaylouCatalogModel] {
        let base = store.catalogModels.filter(\.inReleaseCatalog)
        let source = base.isEmpty ? store.catalogModels : base
        // Deduplicate by displayName so variant SKUs don't clutter the consumer list
        var seenNames = Set<String>()
        let unique = source.filter { model in
            let key = model.displayName.lowercased()
            if seenNames.contains(key) { return false }
            seenNames.insert(key)
            return true
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return unique }
        return unique.filter { $0.displayName.localizedCaseInsensitiveContains(query) }
    }
    #endif

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    if nearbyDevices.isEmpty {
                        HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                            LiveStatusDotBadge(status: .connecting)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Listening for nearby devices")
                                    .font(.body)
                                Text("Open the case or power on your Haylou headphones nearby.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(nearbyDevices) { device in
                            Button {
                                Task {
                                    await store.connect(device: device)
                                    dismiss()
                                }
                            } label: {
                                HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                                    AlignedRowLabel(
                                        symbol: device.formFactor.symbolName,
                                        title: device.name,
                                        subtitle: device.firmwareFlavor == .phon
                                            ? "\(device.modelName) · Phon"
                                            : device.modelName
                                    )
                                    Spacer()
                                    Image(systemName: signalSymbol(for: device.rssi))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .tint(.primary)
                        }
                    }
                } header: {
                    Text("My Devices")
                }

                #if DEBUG
                ForEach(DeviceFormFactor.allCases) { category in
                    let models = filteredCatalog.filter { $0.formFactor == category }
                    if !models.isEmpty {
                        Section {
                            ForEach(models) { model in
                                let isActiveDemo = store.activeTransportKind == .simulatedS40
                                    && store.activeDemoModelId == model.modelId
                                    && store.connectionState == .connected

                                Button {
                                    Task {
                                        await store.connectDemoModel(model)
                                        dismiss()
                                    }
                                } label: {
                                    HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                                        AlignedRowLabel(
                                            symbol: model.formFactor.symbolName,
                                            title: model.displayName,
                                            subtitle: capabilitySummary(for: model.capabilities)
                                        )
                                        Spacer()
                                        if isActiveDemo {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(OpenHaylouTheme.accent)
                                        }
                                    }
                                }
                                .tint(.primary)
                            }
                        } header: {
                            Text("Preview · \(category.categoryTitle)")
                        }
                    }
                }
                #endif

                Section {
                    Toggle(isOn: $store.autoReconnectLastDevice) {
                        AlignedRowLabel(
                            symbol: "arrow.triangle.2.circlepath",
                            title: "Auto-Reconnect Last Device",
                            subtitle: store.lastDeviceRecord.map { "Last: \($0.displayName)" }
                                ?? "Reconnect automatically when nearby"
                        )
                    }
                    .tint(OpenHaylouTheme.accent)
                    .padding(.vertical, OpenHaylouTheme.Spacing.xxs)
                    .listRowBackground(
                        Color.clear
                            .liquidGlassSurface(cornerRadius: OpenHaylouTheme.Radius.control, interactive: true)
                    )
                } header: {
                    Text("Connection")
                }

                if store.connectionState == .connected {
                    Section {
                        Button(role: .destructive) {
                            Task {
                                await store.disconnect()
                                dismiss()
                            }
                        } label: {
                            Text("Disconnect")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            #if DEBUG
            .searchable(text: $searchText, prompt: "Search Haylou models")
            #endif
            .navigationTitle("Devices")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if !store.isAwaitingBleAutoReconnect {
                            store.stopDiscovery()
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                store.refreshDiscovery()
            }
            .onDisappear {
                if !store.isAwaitingBleAutoReconnect {
                    store.stopDiscovery()
                }
            }
        }
    }

    private func signalSymbol(for rssi: Int?) -> String {
        guard let rssi else { return "dot.radiowaves.left.and.right" }
        if rssi >= -60 { return "wifi" }
        if rssi >= -78 { return "wifi" }
        return "dot.radiowaves.right"
    }

    #if DEBUG
    private func capabilitySummary(for caps: DeviceCapabilities) -> String {
        var tags: [String] = []
        if caps.supportsAnc { tags.append("Noise Control") }
        if caps.supportsCustomEq10Band {
            tags.append("Custom EQ")
        } else if caps.supportsBuiltInEq {
            tags.append("Sound Presets")
        }
        if caps.supportsSpatialAudio { tags.append("Spatial Audio") }
        else if caps.supportsMultipoint { tags.append("Multipoint") }
        else if caps.supportsGameMode { tags.append("Game Mode") }
        return tags.isEmpty ? "Audio Controls" : tags.prefix(3).joined(separator: " · ")
    }
    #endif
}

// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// First-party Apple AirPods Settings-inspired Liquid Glass Hero Stage:
/// Centered sculptural device medallion, clean consumer name, human connection subtitle,
/// floating Switch Device glass button, and AirPods-style battery pills.
public struct DeviceHeroCard: View {
    @Bindable public var store: OpenHaylouDeviceStore
    public var onOpenConnectionSheet: () -> Void

    public init(store: OpenHaylouDeviceStore, onOpenConnectionSheet: @escaping () -> Void) {
        self.store = store
        self.onOpenConnectionSheet = onOpenConnectionSheet
    }

    private var statusSubtitle: String {
        guard store.connectionState == .connected else {
            return store.connectionState.statusLabel
        }
        if store.activeTransportKind == .simulatedS40 {
            if store.capabilities.supportsAnc {
                return "\(store.listeningMode.title) · Demo"
            }
            return "Connected · Demo"
        }
        if store.capabilities.supportsAnc {
            return store.listeningMode.title
        }
        return "Connected"
    }

    public var body: some View {
        VStack(spacing: OpenHaylouTheme.Spacing.md) {
            HStack {
                Spacer()
                Button(action: onOpenConnectionSheet) {
                    Label("Devices", systemImage: "airplayaudio")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                        .padding(.vertical, OpenHaylouTheme.Spacing.xs)
                        .liquidGlassCapsule(interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Switch headphones or try another model")
            }

            // Sculptural Liquid Glass device emblem
            ZStack {
                Circle()
                    .fill(OpenHaylouTheme.accent.opacity(0.10))
                    .frame(width: 92, height: 92)

                Image(systemName: store.identity.formFactor.symbolName)
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(
                        store.connectionState == .connected ? OpenHaylouTheme.accent : .secondary
                    )
                    .symbolEffect(.bounce, value: store.activeDevice?.id)
            }
            .liquidGlassSurface(cornerRadius: 46, interactive: false)
            .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(store.identity.bluetoothName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Circle()
                        .fill(store.connectionState == .connected ? OpenHaylouTheme.positive : .secondary)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)

                    Text(statusSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if store.connectionState == .connected {
                BatteryStatusRow(
                    battery: store.battery,
                    supportsDualEarbuds: store.capabilities.supportsDualEarbudBattery,
                    formFactor: store.identity.formFactor
                )
                .padding(.top, OpenHaylouTheme.Spacing.xxs)
            }
        }
        .padding(OpenHaylouTheme.Spacing.lg)
        .frame(maxWidth: .infinity)
        .liquidGlassSurface(cornerRadius: OpenHaylouTheme.Radius.stage, interactive: false)
    }
}

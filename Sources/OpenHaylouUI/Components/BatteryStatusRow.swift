// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// AirPods-style Liquid Glass battery pills adapting automatically between
/// single over-ear headphones and Left / Right / Charging Case wireless earbuds.
public struct BatteryStatusRow: View {
    public let battery: BatteryTelemetry
    public let supportsDualEarbuds: Bool
    public let formFactor: DeviceFormFactor

    public init(
        battery: BatteryTelemetry,
        supportsDualEarbuds: Bool,
        formFactor: DeviceFormFactor = .headset
    ) {
        self.battery = battery
        self.supportsDualEarbuds = supportsDualEarbuds
        self.formFactor = formFactor
    }

    public var body: some View {
        LiquidGlassGroup(spacing: OpenHaylouTheme.Spacing.xs) {
            if supportsDualEarbuds || (battery.leftPercent != nil && battery.rightPercent != nil) {
                HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                    BatteryPillView(
                        label: "Left",
                        symbol: "earbud.left",
                        percent: battery.leftPercent,
                        isCharging: battery.isLeftCharging
                    )
                    BatteryPillView(
                        label: "Right",
                        symbol: "earbud.right",
                        percent: battery.rightPercent,
                        isCharging: battery.isRightCharging
                    )
                    if let casePct = battery.casePercent, casePct > 0 {
                        BatteryPillView(
                            label: "Case",
                            symbol: "chargingcase.fill",
                            percent: casePct,
                            isCharging: battery.isCaseCharging
                        )
                    }
                }
            } else {
                HStack {
                    Spacer(minLength: 0)
                    BatteryPillView(
                        label: "Battery",
                        symbol: formFactor.symbolName,
                        percent: battery.headsetPercent,
                        isCharging: battery.isLeftCharging,
                        compactSingle: true
                    )
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct BatteryPillView: View {
    let label: String
    let symbol: String
    let percent: Int?
    let isCharging: Bool
    var compactSingle: Bool = false

    private var batteryIconName: String {
        if isCharging { return "battery.100percent.bolt" }
        guard let percent else { return "battery.0percent" }
        switch percent {
        case 88...: return "battery.100percent"
        case 63..<88: return "battery.75percent"
        case 38..<63: return "battery.50percent"
        case 15..<38: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private var batteryColor: Color {
        guard let percent else { return .secondary }
        if percent <= 15 && !isCharging { return OpenHaylouTheme.negative }
        if percent < 30 && !isCharging { return OpenHaylouTheme.caution }
        return OpenHaylouTheme.positive
    }

    private var formattedPercent: String {
        guard let percent, (0...100).contains(percent) else { return "—" }
        return "\(percent)%"
    }

    var body: some View {
        HStack(spacing: OpenHaylouTheme.Spacing.xs) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            if !compactSingle {
                Text(label)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: compactSingle ? 2 : 4)

            Text(formattedPercent)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .contentTransition(.numericText())

            Image(systemName: batteryIconName)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(batteryColor)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, OpenHaylouTheme.Spacing.md)
        .padding(.vertical, 10)
        .frame(maxWidth: compactSingle ? 180 : .infinity)
        .liquidGlassCapsule(interactive: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) battery")
        .accessibilityValue(isCharging ? "\(formattedPercent), charging" : formattedPercent)
    }
}

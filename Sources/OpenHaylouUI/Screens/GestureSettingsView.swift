// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Clean Apple AirPods Settings-inspired Press & Tap Controls screen.
public struct GestureSettingsView: View {
    @Bindable public var store: OpenHaylouDeviceStore

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xl) {
                GestureSectionCards(store: store)
            }
            .padding(OpenHaylouTheme.Spacing.lg)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(OpenHaylouTheme.pageBackground)
        .navigationTitle("Press & Tap")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

public struct GestureSectionCards: View {
    @Bindable public var store: OpenHaylouDeviceStore

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    public var body: some View {
        ForEach(EarSide.allCases) { side in
            let bindings = store.gestures.filter { $0.side == side }
            VStack(alignment: .leading, spacing: OpenHaylouTheme.Spacing.xs) {
                OpenHaylouSectionHeader(side.title)

                OpenHaylouCard(padding: OpenHaylouTheme.Spacing.md) {
                    VStack(spacing: OpenHaylouTheme.Spacing.sm) {
                        ForEach(Array(bindings.enumerated()), id: \.element.id) { idx, binding in
                            HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                                AlignedRowLabel(
                                    symbol: symbol(for: binding.trigger),
                                    title: binding.trigger.title
                                )
                                Spacer()
                                Picker(
                                    "\(side.title) \(binding.trigger.title)",
                                    selection: Binding(
                                        get: { binding.action },
                                        set: { newAction in
                                            Task {
                                                await store.updateGesture(
                                                    side: side,
                                                    trigger: binding.trigger,
                                                    action: newAction
                                                )
                                            }
                                        }
                                    )
                                ) {
                                    ForEach(GestureAction.allCases) { action in
                                        Text(action.title).tag(action)
                                    }
                                }
                                .labelsHidden()
                            }
                            if idx < bindings.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    private func symbol(for trigger: GestureTrigger) -> String {
        switch trigger {
        case .doubleTap: return "hand.tap.fill"
        case .tripleTap: return "hand.point.up.braille.fill"
        case .longPress: return "hand.draw.fill"
        }
    }
}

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

    @State private var isEditingName = false
    @State private var draftName = ""
    @State private var isSavingName = false
    @State private var shakeTrigger = 0
    @FocusState private var isNameFieldFocused: Bool

    public init(store: OpenHaylouDeviceStore, onOpenConnectionSheet: @escaping () -> Void) {
        self.store = store
        self.onOpenConnectionSheet = onOpenConnectionSheet
    }

    private var canRename: Bool {
        store.connectionState == .connected
            && store.capabilities.supportsRename
            && !store.otaPhase.isRunning
    }

    private var trimmedDraftName: String {
        draftName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var draftUtf8ByteCount: Int {
        trimmedDraftName.utf8.count
    }

    private var hasControlCharacters: Bool {
        OpenHaylouDeviceStore.containsControlCharacters(trimmedDraftName)
    }

    private var isOverByteLimit: Bool {
        draftUtf8ByteCount > store.maxBluetoothNameUtf8Bytes
    }

    private var isDraftValid: Bool {
        !trimmedDraftName.isEmpty && !isOverByteLimit && !hasControlCharacters
    }

    private var statusSubtitle: String {
        guard store.connectionState == .connected else {
            return store.connectionState.statusLabel
        }
        #if DEBUG
        if store.activeTransportKind == .simulatedS40 {
            if store.capabilities.supportsAnc {
                return "\(store.listeningMode.title) · Demo"
            }
            return "Connected · Demo"
        }
        #endif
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
                #if DEBUG
                .accessibilityLabel("Switch headphones or try another model")
                #else
                .accessibilityLabel("Switch headphones")
                #endif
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
                if isEditingName {
                    inlineNameEditor
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else if canRename {
                    Button(action: beginNameEdit) {
                        deviceNameText
                            .padding(.horizontal, OpenHaylouTheme.Spacing.xs)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.identity.bluetoothName)
                    .accessibilityHint("Double-tap to rename headphones")
                    .accessibilityAddTraits(.isButton)
                } else {
                    deviceNameText
                }

                if isEditingName && (isOverByteLimit || hasControlCharacters) {
                    Text(
                        hasControlCharacters
                            ? "Headphone name can't contain control characters"
                            : "Name too long · \(draftUtf8ByteCount)/\(store.maxBluetoothNameUtf8Bytes)"
                    )
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(OpenHaylouTheme.negative)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
                }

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
        .onChange(of: isNameFieldFocused) { wasFocused, isFocused in
            guard wasFocused, !isFocused, isEditingName, !isSavingName else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                guard isEditingName, !isSavingName, !isNameFieldFocused else { return }
                cancelNameEdit()
            }
        }
        .onChange(of: canRename) { _, allowed in
            if !allowed && isEditingName {
                cancelNameEdit()
            }
        }
        .onChange(of: store.activeDevice?.id) { _, _ in
            if isEditingName {
                cancelNameEdit()
            }
        }
    }

    private var deviceNameText: some View {
        Text(store.identity.bluetoothName)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
    }

    private var inlineNameEditor: some View {
        LiquidGlassGroup(spacing: OpenHaylouTheme.Spacing.xs) {
            HStack(spacing: OpenHaylouTheme.Spacing.xs) {
                Button(action: cancelNameEdit) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isSavingName)
                .accessibilityLabel("Cancel rename")

                TextField("Headphone Name", text: $draftName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.words)
                    #endif
                    .focused($isNameFieldFocused)
                    .submitLabel(.done)
                    .onSubmit(commitNameEdit)
                    .onAppear {
                        isNameFieldFocused = true
                    }
                    .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                    .padding(.vertical, OpenHaylouTheme.Spacing.xs)
                    .frame(maxWidth: 320)
                    .liquidGlassCapsule(interactive: false)
                    .accessibilityLabel("Headphone name")

                Button(action: commitNameEdit) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(
                            isDraftValid && !isSavingName
                                ? OpenHaylouTheme.accent
                                : Color.secondary.opacity(0.35)
                        )
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!isDraftValid || isSavingName)
                .accessibilityLabel("Save name")
            }
        }
        .modifier(ShakeEffect(animatableData: CGFloat(shakeTrigger)))
    }

    private func beginNameEdit() {
        guard canRename else { return }
        draftName = store.identity.bluetoothName
        withAnimation(OpenHaylouTheme.controlAnimation) {
            isEditingName = true
        }
        isNameFieldFocused = true
    }

    private func cancelNameEdit() {
        draftName = store.identity.bluetoothName
        isNameFieldFocused = false
        withAnimation(OpenHaylouTheme.controlAnimation) {
            isEditingName = false
        }
    }

    private func commitNameEdit() {
        guard !isSavingName else { return }
        let candidate = trimmedDraftName
        guard isDraftValid else {
            withAnimation(.smooth(duration: 0.24)) {
                shakeTrigger += 1
            }
            isNameFieldFocused = true
            return
        }
        if candidate == store.identity.bluetoothName {
            cancelNameEdit()
            return
        }
        isSavingName = true
        Task { @MainActor in
            let saved = await store.renameDevice(to: candidate)
            isSavingName = false
            if saved {
                isNameFieldFocused = false
                withAnimation(OpenHaylouTheme.controlAnimation) {
                    isEditingName = false
                }
            } else {
                withAnimation(.smooth(duration: 0.24)) {
                    shakeTrigger += 1
                }
            }
        }
    }
}

private struct ShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let translation = sin(animatableData * .pi * 4) * 5
        return ProjectionTransform(CGAffineTransform(translationX: translation, y: 0))
    }
}

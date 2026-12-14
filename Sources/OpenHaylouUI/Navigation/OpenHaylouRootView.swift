// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Primary navigation destinations adapting dynamically to connected Haylou model capabilities.
public enum OpenHaylouNavigationSection: String, CaseIterable, Identifiable, Sendable {
    case control
    case equalizer
    case connectivity
    case gestures
    case firmware

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .control: return "Control"
        case .equalizer: return "Sound"
        case .connectivity: return "Audio"
        case .gestures: return "Press & Tap"
        case .firmware: return "Firmware"
        }
    }

    public var symbolName: String {
        switch self {
        case .control: return "headphones"
        case .equalizer: return "slider.vertical.3"
        case .connectivity: return "person.spatialaudio.stereo.fill"
        case .gestures: return "hand.tap.fill"
        case .firmware: return "arrow.down.circle"
        }
    }
}

/// Adaptive Apple HIG root shell:
/// - Regular horizontal size class (iPadOS / macOS): `NavigationSplitView` sidebar
/// - Compact horizontal size class (iPhone): Idiomatic `TabView` with Liquid Glass bottom toast
/// - Automatically hides unsupported tabs/sections for simpler Haylou models
public struct OpenHaylouRootView: View {
    @Bindable public var store: OpenHaylouDeviceStore

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedSection: OpenHaylouNavigationSection? = .control
    @State private var activeCompactTab: OpenHaylouNavigationSection = .control
    @State private var isShowingConnectionSheet = false
    @State private var isShowingUpdateSheet = false

    public init(store: OpenHaylouDeviceStore) {
        self.store = store
    }

    private var hasCompactAudioTab: Bool {
        store.capabilities.hasAudioConnectivityFeatures
            || store.capabilities.supportsTouchGestures
            || store.capabilities.supportsTouchSleepMode
    }

    public var body: some View {
        Group {
            if horizontalSizeClass == .compact {
                compactTabLayout
            } else {
                regularSplitLayout
            }
        }
        .tint(OpenHaylouTheme.accent)
        .sensoryFeedback(.selection, trigger: store.hapticTick)
        .sheet(isPresented: $isShowingConnectionSheet) {
            ConnectionSheetView(store: store)
        }
        .sheet(isPresented: $isShowingUpdateSheet) {
            if let summary = store.availableUpdates {
                UpdateAvailableSheetView(store: store, summary: summary)
            }
        }
        .onChange(of: store.activeDevice?.id) { _, _ in
            normalizeSelectionForCapabilities()
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: OpenHaylouTheme.Spacing.xs) {
                if store.crashDump.present && !store.crashDump.dismissed {
                    CrashDumpNoticeBanner(crash: store.crashDump) {
                        withAnimation(OpenHaylouTheme.controlAnimation) {
                            store.dismissCrashDump()
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if store.shouldShowUpdateBanner, let summary = store.availableUpdates {
                    UpdateNoticeBanner(
                        summary: summary,
                        onReview: { isShowingUpdateSheet = true },
                        onDismiss: {
                            withAnimation(OpenHaylouTheme.controlAnimation) {
                                store.dismissUpdateBannerForSession()
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, OpenHaylouTheme.Spacing.md)
            .padding(.top, OpenHaylouTheme.Spacing.xs)
            .animation(OpenHaylouTheme.panelAnimation, value: store.crashDump.dismissed)
            .animation(OpenHaylouTheme.panelAnimation, value: store.shouldShowUpdateBanner)
        }
        .safeAreaInset(edge: .bottom) {
            if let banner = store.lastBannerMessage {
                HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(OpenHaylouTheme.accent)
                    Text(banner)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        withAnimation(OpenHaylouTheme.controlAnimation) {
                            store.lastBannerMessage = nil
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                .padding(.vertical, OpenHaylouTheme.Spacing.sm)
                .liquidGlassCapsule(interactive: false)
                .padding(.horizontal, OpenHaylouTheme.Spacing.md)
                .padding(.bottom, OpenHaylouTheme.Spacing.xs)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(OpenHaylouTheme.controlAnimation, value: store.lastBannerMessage)
    }

    private func normalizeSelectionForCapabilities() {
        if activeCompactTab == .equalizer && !store.capabilities.hasEqualizerFeatures {
            activeCompactTab = .control
        }
        if activeCompactTab == .connectivity && !hasCompactAudioTab {
            activeCompactTab = .control
        }
        if selectedSection == .equalizer && !store.capabilities.hasEqualizerFeatures {
            selectedSection = .control
        }
        if selectedSection == .connectivity && !store.capabilities.hasAudioConnectivityFeatures {
            selectedSection = .control
        }
        if selectedSection == .gestures
            && !store.capabilities.supportsTouchGestures
            && !store.capabilities.supportsTouchSleepMode {
            selectedSection = .control
        }
    }

    @ViewBuilder
    private var regularSplitLayout: some View {
        NavigationSplitView {
            List(selection: $selectedSection) {
                Section {
                    NavigationLink(value: OpenHaylouNavigationSection.control) {
                        Label("Overview", systemImage: store.identity.formFactor.symbolName)
                    }
                    if store.capabilities.hasEqualizerFeatures {
                        NavigationLink(value: OpenHaylouNavigationSection.equalizer) {
                            Label(OpenHaylouNavigationSection.equalizer.title, systemImage: OpenHaylouNavigationSection.equalizer.symbolName)
                        }
                    }
                }

                Section("Settings") {
                    if store.capabilities.hasAudioConnectivityFeatures {
                        NavigationLink(value: OpenHaylouNavigationSection.connectivity) {
                            Label(OpenHaylouNavigationSection.connectivity.title, systemImage: OpenHaylouNavigationSection.connectivity.symbolName)
                        }
                    }
                    if store.capabilities.supportsTouchGestures || store.capabilities.supportsTouchSleepMode {
                        NavigationLink(value: OpenHaylouNavigationSection.gestures) {
                            Label(OpenHaylouNavigationSection.gestures.title, systemImage: OpenHaylouNavigationSection.gestures.symbolName)
                        }
                    }
                    NavigationLink(value: OpenHaylouNavigationSection.firmware) {
                        Label(OpenHaylouNavigationSection.firmware.title, systemImage: OpenHaylouNavigationSection.firmware.symbolName)
                    }
                }
            }
            .navigationTitle(store.identity.bluetoothName)
            .navigationSplitViewColumnWidth(min: 240, ideal: 264, max: 300)
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    LiveStatusDotBadge(status: store.syncStatus)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isShowingConnectionSheet = true
                    } label: {
                        Image(systemName: "airplayaudio")
                    }
                    .accessibilityLabel("Switch headphones")
                }
            }
        } detail: {
            NavigationStack {
                switch selectedSection ?? .control {
                case .control:
                    ListeningControlView(
                        store: store,
                        onOpenConnectionSheet: { isShowingConnectionSheet = true }
                    )
                case .equalizer:
                    EqualizerView(store: store)
                case .connectivity:
                    ConnectivityAudioView(store: store, embedGestureSection: false)
                case .gestures:
                    GestureSettingsView(store: store)
                case .firmware:
                    FirmwareUpdateView(store: store)
                }
            }
        }
    }

    @ViewBuilder
    private var compactTabLayout: some View {
        TabView(selection: $activeCompactTab) {
            NavigationStack {
                ListeningControlView(
                    store: store,
                    onOpenConnectionSheet: { isShowingConnectionSheet = true }
                )
            }
            .tabItem {
                Label("Control", systemImage: store.identity.formFactor.symbolName)
            }
            .tag(OpenHaylouNavigationSection.control)

            if store.capabilities.hasEqualizerFeatures {
                NavigationStack {
                    EqualizerView(store: store)
                }
                .tabItem {
                    Label("Sound", systemImage: "slider.vertical.3")
                }
                .tag(OpenHaylouNavigationSection.equalizer)
            }

            if hasCompactAudioTab {
                NavigationStack {
                    ConnectivityAudioView(store: store, embedGestureSection: true)
                }
                .tabItem {
                    Label("Audio", systemImage: "person.spatialaudio.stereo.fill")
                }
                .tag(OpenHaylouNavigationSection.connectivity)
            }

            NavigationStack {
                FirmwareUpdateView(store: store)
            }
            .tabItem {
                Label("Firmware", systemImage: "arrow.down.circle")
            }
            .tag(OpenHaylouNavigationSection.firmware)
        }
    }
}

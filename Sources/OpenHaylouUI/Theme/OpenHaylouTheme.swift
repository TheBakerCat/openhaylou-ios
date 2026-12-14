// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// First-party Apple Human Interface Guidelines & Liquid Glass design system:
/// - Native iOS 26 / macOS 26 `GlassEffectContainer` & `.glassEffect(...)` with seamless
///   translucent `.ultraThinMaterial` + 0.5pt specular rim fallback on iOS 17–18 / macOS 14–15.
/// - Concentric continuous squircles, system semantic colors, tabular numerals, and zero slop.
public enum OpenHaylouTheme {
    // MARK: - Spacing (4pt grid)
    public enum Spacing {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 8
        public static let sm: CGFloat = 12
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 20
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
    }

    // MARK: - Concentric Continuous Radii
    public enum Radius {
        public static let badge: CGFloat = 8
        public static let control: CGFloat = 12
        public static let card: CGFloat = 20
        public static let stage: CGFloat = 26
    }

    // MARK: - System Semantic Colors (Apple HIG)
    public static var accent: Color {
        Color(red: 0.04, green: 0.50, blue: 0.88)
    }

    public static var accentForeground: Color {
        Color.white
    }

    public static var positive: Color {
        Color(red: 0.16, green: 0.68, blue: 0.36)
    }

    public static var caution: Color {
        Color(red: 0.88, green: 0.56, blue: 0.10)
    }

    public static var negative: Color {
        Color(red: 0.86, green: 0.23, blue: 0.24)
    }

    public static var layerBase: Color {
        Color.secondary
    }

    public static var layerAutoEq: Color {
        positive
    }

    public static var layerEmulation: Color {
        Color(red: 0.10, green: 0.58, blue: 0.66)
    }

    public static var pageBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    public static var cardSurface: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    public static var raisedSurface: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemGroupedBackground)
        #else
        Color(nsColor: .underPageBackgroundColor)
        #endif
    }

    public static var hairline: Color {
        Color.primary.opacity(0.08)
    }

    public static let iconColumnWidth: CGFloat = 28
    public static let iconLabelGap: CGFloat = 12

    public static let controlAnimation: Animation = .smooth(duration: 0.24)
    public static let panelAnimation: Animation = .smooth(duration: 0.28)
}

/// Adaptive `GlassEffectContainer` wrapper using native Liquid Glass grouping on iOS 26+ / macOS 26+.
public struct LiquidGlassGroup<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        #if compiler(>=6.2) && !os(visionOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

public extension View {
    /// Applies native Apple Liquid Glass on iOS 26+ / macOS 26+, or translucent material with a
    /// 0.5pt white specular rim highlight and soft ambient depth shadow on iOS 17–18.
    @ViewBuilder
    func liquidGlassSurface(
        cornerRadius: CGFloat = OpenHaylouTheme.Radius.stage,
        interactive: Bool = false
    ) -> some View {
        #if compiler(>=6.2) && !os(visionOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            self.fallbackGlassSurface(cornerRadius: cornerRadius)
        }
        #else
        self.fallbackGlassSurface(cornerRadius: cornerRadius)
        #endif
    }

    /// Applies native Apple Liquid Glass capsule pill styling (ideal for Noise Control & action pills).
    @ViewBuilder
    func liquidGlassCapsule(
        isSelected: Bool = false,
        interactive: Bool = true
    ) -> some View {
        #if compiler(>=6.2) && !os(visionOS)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(
                isSelected
                    ? .regular.tint(OpenHaylouTheme.accent.opacity(0.26)).interactive()
                    : (interactive ? .regular.interactive() : .regular),
                in: Capsule()
            )
        } else {
            self.fallbackGlassCapsule(isSelected: isSelected)
        }
        #else
        self.fallbackGlassCapsule(isSelected: isSelected)
        #endif
    }

    private func fallbackGlassSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(.ultraThinMaterial, in: shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.38), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.5
                )
            )
            .shadow(color: Color.black.opacity(0.05), radius: 14, x: 0, y: 5)
    }

    private func fallbackGlassCapsule(isSelected: Bool) -> some View {
        self
            .background {
                if isSelected {
                    Capsule()
                        .fill(OpenHaylouTheme.accent.opacity(0.16))
                        .background(.ultraThinMaterial, in: Capsule())
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isSelected ? 0.48 : 0.34),
                            Color.white.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.5
                )
            )
    }
}

/// Native Apple Settings inset-grouped card surface.
public struct OpenHaylouCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    public init(
        padding: CGFloat = OpenHaylouTheme.Spacing.md,
        @ViewBuilder content: () -> Content
    ) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                    .fill(OpenHaylouTheme.cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                    .strokeBorder(OpenHaylouTheme.hairline, lineWidth: 0.5)
            )
    }
}

/// Clean Apple Settings row with aligned SF Symbol badge and optional concise subtitle.
public struct AlignedRowLabel: View {
    public let symbol: String
    public let title: String
    public let subtitle: String?
    public let tint: Color?

    public init(symbol: String, title: String, subtitle: String? = nil, tint: Color? = nil) {
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
    }

    public var body: some View {
        HStack(alignment: .center, spacing: OpenHaylouTheme.iconLabelGap) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint ?? OpenHaylouTheme.accent)
                .frame(width: OpenHaylouTheme.iconColumnWidth, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Quiet Apple Settings section header.
public struct OpenHaylouSectionHeader: View {
    public let title: String
    public let trailingMeta: String?

    public init(_ title: String, trailingMeta: String? = nil) {
        self.title = title
        self.trailingMeta = trailingMeta
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            if let trailingMeta, !trailingMeta.isEmpty {
                Text(trailingMeta)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, OpenHaylouTheme.Spacing.xs)
    }
}

/// Native Liquid Glass live connection/sync status capsule — never blocks interaction with a spinner.
public struct LiveStatusDotBadge: View {
    public let status: ConnectionSyncStatus

    public init(status: ConnectionSyncStatus) {
        self.status = status
    }

    private var dotColor: Color {
        switch status {
        case .connected: return OpenHaylouTheme.positive
        #if DEBUG
        case .demo: return OpenHaylouTheme.positive
        #endif
        case .connecting, .reconnecting, .syncing: return OpenHaylouTheme.caution
        case .disconnected: return OpenHaylouTheme.negative
        }
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(status.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .liquidGlassCapsule(isSelected: false, interactive: false)
    }
}

/// High-contrast recovery banner when a silent crash dump is detected.
public struct CrashDumpNoticeBanner: View {
    public let crash: CrashDumpSummary
    public let onDismiss: () -> Void

    public init(crash: CrashDumpSummary, onDismiss: @escaping () -> Void) {
        self.crash = crash
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: OpenHaylouTheme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(OpenHaylouTheme.negative)
                .accessibilityHidden(true)

            Text(crash.summary)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: OpenHaylouTheme.Spacing.xs)

            ShareLink(
                item: crash.formattedReport,
                subject: Text("Phon Silent Crash Report"),
                message: Text("Diagnostic report exported from Haylou Audio")
            ) {
                Text("Export")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OpenHaylouTheme.negative, in: Capsule())
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Text("Dismiss")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(OpenHaylouTheme.cardSurface, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(OpenHaylouTheme.hairline, lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, OpenHaylouTheme.Spacing.md)
        .padding(.vertical, OpenHaylouTheme.Spacing.sm)
        .background {
            RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                .fill(OpenHaylouTheme.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                        .fill(OpenHaylouTheme.negative.opacity(0.14))
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                .strokeBorder(OpenHaylouTheme.negative.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
    }
}

/// High-contrast dismissible banner when an app or firmware update is available on GitHub Releases.
public struct UpdateNoticeBanner: View {
    public let summary: AvailableUpdatesSummary
    public let onReview: () -> Void
    public let onDismiss: () -> Void

    public init(
        summary: AvailableUpdatesSummary,
        onReview: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.summary = summary
        self.onReview = onReview
        self.onDismiss = onDismiss
    }

    private var subtitle: String {
        switch (summary.appRelease, summary.firmwareRelease) {
        case (let app?, let fw?):
            return "App \(app.tagName) and Firmware \(fw.tagName)"
        case (let app?, nil):
            return "App \(app.tagName) is available"
        case (nil, let fw?):
            return "Firmware \(fw.tagName) is ready"
        case (nil, nil):
            return "Update available"
        }
    }

    public var body: some View {
        HStack(spacing: OpenHaylouTheme.Spacing.sm) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(OpenHaylouTheme.accent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Update Available")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: OpenHaylouTheme.Spacing.xs)

            Button(action: onReview) {
                Text("Review")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(OpenHaylouTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Text("Dismiss")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(OpenHaylouTheme.cardSurface, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(OpenHaylouTheme.hairline, lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, OpenHaylouTheme.Spacing.md)
        .padding(.vertical, OpenHaylouTheme.Spacing.sm)
        .background {
            RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                .fill(OpenHaylouTheme.cardSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                        .fill(OpenHaylouTheme.accent.opacity(0.10))
                )
        }
        .overlay(
            RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.card, style: .continuous)
                .strokeBorder(OpenHaylouTheme.accent.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
    }
}

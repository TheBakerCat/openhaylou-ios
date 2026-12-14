// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI

/// Reusable Apple HIG Liquid Glass collapsible card with compact live status badge
/// and smooth spring disclosure motion.
public struct CollapsibleGlassCard<Content: View>: View {
    public let title: String
    public let symbol: String?
    public let statusBadge: String?
    @State private var isExpanded: Bool
    private let content: () -> Content

    public init(
        title: String,
        symbol: String? = nil,
        statusBadge: String? = nil,
        isExpanded: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.symbol = symbol
        self.statusBadge = statusBadge
        self._isExpanded = State(initialValue: isExpanded)
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: OpenHaylouTheme.Spacing.sm) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(OpenHaylouTheme.accent)
                            .frame(width: OpenHaylouTheme.iconColumnWidth, alignment: .center)
                            .accessibilityHidden(true)
                    }

                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: OpenHaylouTheme.Spacing.xs)

                    if let statusBadge, !statusBadge.isEmpty {
                        Text(statusBadge)
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, OpenHaylouTheme.Spacing.xs)
                            .padding(.vertical, 3)
                            .background(OpenHaylouTheme.raisedSurface, in: Capsule())
                    }

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Double-tap to collapse" : "Double-tap to expand")

            if isExpanded {
                Divider()
                    .padding(.vertical, OpenHaylouTheme.Spacing.sm)

                content()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(OpenHaylouTheme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassSurface(cornerRadius: OpenHaylouTheme.Radius.card, interactive: false)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: isExpanded)
    }
}

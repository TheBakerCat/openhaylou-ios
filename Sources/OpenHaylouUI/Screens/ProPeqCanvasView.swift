// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Interactive 60/120 fps 64-band logarithmic frequency-response canvas (20 Hz .. 20 kHz, -15..+15 dB).
/// Gestures:
/// - Tap empty plot space to add a filter band at cursor frequency & gain
/// - Drag any node horizontally (log-frequency) and vertically (gain dB)
/// - Pinch (`MagnifyGesture`) to adjust Q on the selected band
public struct ProPeqCanvasView: View {
    public let studio: PeqStudioState
    public let onSelectBand: (UUID) -> Void
    public let onAddBand: (Double, Double) -> Void
    public let onDragBand: (UUID, Double, Double) -> Void
    public let onAdjustQ: (UUID, Double) -> Void
    public let onCommit: () -> Void

    @State private var draggingBandId: UUID?
    @State private var pinchStartQ: Double?

    private let minHz: Double = 20.0
    private let maxHz: Double = 20_000.0
    private let minDb: Double = -15.0
    private let maxDb: Double = 15.0
    private let leftAxisWidth: CGFloat = 34
    private let bottomAxisHeight: CGFloat = 22
    private let topInset: CGFloat = 10
    private let rightInset: CGFloat = 10

    public init(
        studio: PeqStudioState,
        onSelectBand: @escaping (UUID) -> Void,
        onAddBand: @escaping (Double, Double) -> Void,
        onDragBand: @escaping (UUID, Double, Double) -> Void,
        onAdjustQ: @escaping (UUID, Double) -> Void,
        onCommit: @escaping () -> Void
    ) {
        self.studio = studio
        self.onSelectBand = onSelectBand
        self.onAddBand = onAddBand
        self.onDragBand = onDragBand
        self.onAdjustQ = onAdjustQ
        self.onCommit = onCommit
    }

    public var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let plotRect = CGRect(
                x: leftAxisWidth,
                y: topInset,
                width: max(size.width - leftAxisWidth - rightInset, 60),
                height: max(size.height - topInset - bottomAxisHeight, 100)
            )

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    drawGrid(in: &context, plotRect: plotRect)
                    drawPreampReference(in: &context, plotRect: plotRect)
                    drawSelectedBandBell(in: &context, plotRect: plotRect)
                    drawCompositeCurve(in: &context, plotRect: plotRect)
                    drawNodes(in: &context, plotRect: plotRect)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if let activeId = draggingBandId {
                                let freq = freqForX(value.location.x, plotRect: plotRect)
                                let gain = gainForY(value.location.y, plotRect: plotRect)
                                onDragBand(activeId, freq, gain)
                                return
                            }
                            if let hit = nearestBand(at: value.startLocation, plotRect: plotRect, maxDistance: 24) {
                                draggingBandId = hit.id
                                onSelectBand(hit.id)
                                let freq = freqForX(value.location.x, plotRect: plotRect)
                                let gain = gainForY(value.location.y, plotRect: plotRect)
                                onDragBand(hit.id, freq, gain)
                            }
                        }
                        .onEnded { value in
                            if draggingBandId != nil {
                                draggingBandId = nil
                                onCommit()
                            } else if plotRect.contains(value.location) {
                                let dx = value.location.x - value.startLocation.x
                                let dy = value.location.y - value.startLocation.y
                                if hypot(dx, dy) < 10 {
                                    let freq = freqForX(value.location.x, plotRect: plotRect)
                                    let gain = gainForY(value.location.y, plotRect: plotRect)
                                    onAddBand(freq, gain)
                                }
                            }
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            guard let sel = studio.selectedBand else { return }
                            if pinchStartQ == nil { pinchStartQ = sel.q }
                            let base = pinchStartQ ?? sel.q
                            // Pinching closer narrows Q (higher Q), spreading widens Q (lower Q)
                            let nextQ = min(max(base / max(Double(value.magnification), 0.2), 0.1), 24.0)
                            onAdjustQ(sel.id, nextQ)
                        }
                        .onEnded { _ in
                            pinchStartQ = nil
                            onCommit()
                        }
                )

                // dB Axis labels
                ForEach([12, 6, 0, -6, -12], id: \.self) { db in
                    Text(db > 0 ? "+\(db)" : "\(db)")
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .position(x: leftAxisWidth * 0.45, y: yForGain(Double(db), plotRect: plotRect))
                        .accessibilityHidden(true)
                }

                // Log-frequency axis labels
                ForEach([(50.0, "50"), (100.0, "100"), (500.0, "500"), (1000.0, "1k"), (5000.0, "5k"), (10000.0, "10k")], id: \.0) { item in
                    Text(item.1)
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .position(x: xForFreq(item.0, plotRect: plotRect), y: plotRect.maxY + bottomAxisHeight * 0.55)
                        .accessibilityHidden(true)
                }

                // Headroom badge showing applied Preamp attenuation without shifting EQ nodes off 0 dB
                if !studio.globalBypass && studio.effectivePreampDb < -0.05 {
                    Text(String(format: "Preamp %.1f dB", studio.effectivePreampDb))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(OpenHaylouTheme.caution)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .liquidGlassCapsule(isSelected: false, interactive: false)
                        .position(x: plotRect.maxX - 58, y: plotRect.minY + 14)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func layerColor(_ layer: PeqLayerKind) -> Color {
        switch layer {
        case .base: return OpenHaylouTheme.layerBase
        case .user: return OpenHaylouTheme.accent
        case .autoEq: return OpenHaylouTheme.layerAutoEq
        case .emulation: return OpenHaylouTheme.layerEmulation
        }
    }

    private func drawGrid(in context: inout GraphicsContext, plotRect: CGRect) {
        let bg = RoundedRectangle(cornerRadius: OpenHaylouTheme.Radius.control, style: .continuous)
            .path(in: plotRect)
        context.fill(bg, with: .color(Color.primary.opacity(0.025)))
        context.stroke(bg, with: .color(OpenHaylouTheme.hairline), lineWidth: 0.5)

        for db in [-12.0, -6.0, 0.0, 6.0, 12.0] {
            let y = yForGain(db, plotRect: plotRect)
            var path = Path()
            path.move(to: CGPoint(x: plotRect.minX, y: y))
            path.addLine(to: CGPoint(x: plotRect.maxX, y: y))
            context.stroke(path, with: .color(Color.primary.opacity(db == 0 ? 0.20 : 0.07)), lineWidth: 1)
        }

        for hz in [50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0] {
            let x = xForFreq(hz, plotRect: plotRect)
            var path = Path()
            path.move(to: CGPoint(x: x, y: plotRect.minY))
            path.addLine(to: CGPoint(x: x, y: plotRect.maxY))
            context.stroke(path, with: .color(Color.primary.opacity(0.05)), lineWidth: 1)
        }
    }

    private func drawPreampReference(in context: inout GraphicsContext, plotRect: CGRect) {
        guard !studio.globalBypass, studio.effectivePreampDb < -0.05 else { return }
        let y = yForGain(studio.effectivePreampDb, plotRect: plotRect)
        var path = Path()
        path.move(to: CGPoint(x: plotRect.minX, y: y))
        path.addLine(to: CGPoint(x: plotRect.maxX, y: y))
        context.stroke(
            path,
            with: .color(OpenHaylouTheme.caution.opacity(0.45)),
            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
        )
    }

    private func drawSelectedBandBell(in context: inout GraphicsContext, plotRect: CGRect) {
        guard !studio.globalBypass,
              let sel = studio.selectedBand,
              sel.enabled,
              studio.enabledLayers.contains(sel.layer) else { return }
        let samples = 140
        let zeroY = yForGain(0.0, plotRect: plotRect)
        var fill = Path()
        fill.move(to: CGPoint(x: plotRect.minX, y: zeroY))
        for i in 0...samples {
            let t = Double(i) / Double(samples)
            let hz = freqForNorm(t)
            let db = ProPeqMath.singleBandResponseDb(sel, at: hz)
            fill.addLine(to: CGPoint(x: plotRect.minX + CGFloat(t) * plotRect.width, y: yForGain(db, plotRect: plotRect)))
        }
        fill.addLine(to: CGPoint(x: plotRect.maxX, y: zeroY))
        fill.closeSubpath()
        context.fill(fill, with: .color(layerColor(sel.layer).opacity(0.14)))
    }

    private func drawCompositeCurve(in context: inout GraphicsContext, plotRect: CGRect) {
        let samples = 160
        let active = studio.activeBands
        let zeroY = yForGain(0.0, plotRect: plotRect)
        let color = studio.globalBypass ? Color.secondary.opacity(0.45) : OpenHaylouTheme.accent

        var stroke = Path()
        var fill = Path()
        fill.move(to: CGPoint(x: plotRect.minX, y: zeroY))

        for i in 0...samples {
            let t = Double(i) / Double(samples)
            let hz = freqForNorm(t)
            // Plot EQ transfer on the 0 dB axis so draggable nodes align directly with the curve;
            // Preamp headroom is shown separately via the dashed reference line and badge.
            let db = studio.globalBypass
                ? 0.0
                : ProPeqMath.compositeResponseDb(bands: active, at: hz, preampDb: 0.0)
            let pt = CGPoint(x: plotRect.minX + CGFloat(t) * plotRect.width, y: yForGain(db, plotRect: plotRect))
            if i == 0 { stroke.move(to: pt) } else { stroke.addLine(to: pt) }
            fill.addLine(to: pt)
        }
        fill.addLine(to: CGPoint(x: plotRect.maxX, y: zeroY))
        fill.closeSubpath()

        context.fill(fill, with: .color(color.opacity(0.10)))
        context.stroke(stroke, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
    }

    private func drawNodes(in context: inout GraphicsContext, plotRect: CGRect) {
        for band in studio.bands where studio.enabledLayers.contains(band.layer) {
            let cx = xForFreq(band.frequencyHz, plotRect: plotRect)
            let cy = yForGain(band.gainDb, plotRect: plotRect)
            let isSelected = (studio.selectedBandId == band.id)
            let isSolo = (studio.soloBandId == band.id)
            let active = band.enabled && !studio.globalBypass
            let tint = active ? layerColor(band.layer) : Color.secondary

            if isSelected || isSolo {
                let halo = CGRect(x: cx - 11, y: cy - 11, width: 22, height: 22)
                context.fill(Path(ellipseIn: halo), with: .color(tint.opacity(0.20)))
            }
            let r: CGFloat = isSelected ? 7.0 : 5.5
            let circle = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
            context.fill(circle, with: .color(isSelected ? tint : OpenHaylouTheme.cardSurface))
            context.stroke(circle, with: .color(tint), lineWidth: isSelected ? 2.0 : 1.75)
        }
    }

    private func nearestBand(at pt: CGPoint, plotRect: CGRect, maxDistance: CGFloat) -> ProPeqBand? {
        var best: ProPeqBand?
        var bestDist = maxDistance
        for band in studio.bands where studio.enabledLayers.contains(band.layer) {
            let d = hypot(pt.x - xForFreq(band.frequencyHz, plotRect: plotRect),
                          pt.y - yForGain(band.gainDb, plotRect: plotRect))
            if d < bestDist {
                bestDist = d
                best = band
            }
        }
        return best
    }

    private func xForFreq(_ hz: Double, plotRect: CGRect) -> CGFloat {
        let clamped = min(max(hz, minHz), maxHz)
        let norm = (log10(clamped) - log10(minHz)) / (log10(maxHz) - log10(minHz))
        return plotRect.minX + CGFloat(norm) * plotRect.width
    }

    private func freqForNorm(_ t: Double) -> Double {
        let clamped = min(max(t, 0.0), 1.0)
        return pow(10.0, log10(minHz) + clamped * (log10(maxHz) - log10(minHz)))
    }

    private func freqForX(_ x: CGFloat, plotRect: CGRect) -> Double {
        let norm = Double((x - plotRect.minX) / max(plotRect.width, 1))
        return freqForNorm(norm)
    }

    private func yForGain(_ db: Double, plotRect: CGRect) -> CGFloat {
        let clamped = min(max(db, minDb), maxDb)
        let norm = (maxDb - clamped) / (maxDb - minDb)
        return plotRect.minY + CGFloat(norm) * plotRect.height
    }

    private func gainForY(_ y: CGFloat, plotRect: CGRect) -> Double {
        let norm = min(max(Double((y - plotRect.minY) / max(plotRect.height, 1)), 0.0), 1.0)
        return maxDb - norm * (maxDb - minDb)
    }
}

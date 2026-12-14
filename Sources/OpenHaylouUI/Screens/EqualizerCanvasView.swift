// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import OpenHaylouKit

/// Interactive SwiftUI `Canvas` 10-band equalizer ("Moment 2" in `unslop`):
/// Renders a calibrated dB/Hz grid, smooth composite biquad frequency response curve,
/// S40 `-6..+6 dB` reference band markers, draggable band handles, and full VoiceOver adjustability.
public struct EqualizerCanvasView: View {
    public let bands: [EqualizerBand]
    public let isInteractive: Bool
    public let onDragBand: (Int, Double) -> Void
    public let onCommitBand: () -> Void

    @State private var activeBandIndex: Int?

    public init(
        bands: [EqualizerBand],
        isInteractive: Bool = true,
        onDragBand: @escaping (Int, Double) -> Void,
        onCommitBand: @escaping () -> Void
    ) {
        self.bands = bands
        self.isInteractive = isInteractive
        self.onDragBand = onDragBand
        self.onCommitBand = onCommitBand
    }

    private let minDb: Double = -12.0
    private let maxDb: Double = 12.0
    // Exact 10-octave log-frequency span so handle centers (index + 0.5) / 10 align 1:1 with 31.25 * 2^i Hz peaks
    private let curveMinHz: Double = 31.25 * pow(2.0, -0.5)
    private let curveMaxHz: Double = 16_000.0 * pow(2.0, 0.5)
    private let leftAxisWidth: CGFloat = 34
    private let bottomAxisHeight: CGFloat = 24
    private let topInset: CGFloat = 12
    private let rightInset: CGFloat = 12

    public var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let plotRect = CGRect(
                x: leftAxisWidth,
                y: topInset,
                width: max(size.width - leftAxisWidth - rightInset, 40),
                height: max(size.height - topInset - bottomAxisHeight, 80)
            )

            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    drawGrid(in: &context, plotRect: plotRect)
                    drawResponseCurve(in: &context, plotRect: plotRect)
                    drawBandStemsAndHandles(in: &context, plotRect: plotRect)
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isInteractive, !bands.isEmpty else { return }
                            let idx: Int
                            if let locked = activeBandIndex {
                                idx = locked
                            } else {
                                idx = nearestBandIndex(atX: value.startLocation.x, plotRect: plotRect)
                                activeBandIndex = idx
                            }
                            let gain = gainForY(value.location.y, plotRect: plotRect)
                            onDragBand(idx, gain)
                        }
                        .onEnded { _ in
                            guard isInteractive else { return }
                            activeBandIndex = nil
                            onCommitBand()
                        }
                )
                .accessibilityHidden(true)

                // Axis captions rendered as crisp SwiftUI tabular text
                ForEach([12, 6, 0, -6, -12], id: \.self) { db in
                    let y = yForGain(Double(db), plotRect: plotRect)
                    Text(db > 0 ? "+\(db)" : "\(db)")
                        .font(.system(size: 11, weight: .regular).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .position(x: leftAxisWidth * 0.45, y: y)
                        .accessibilityHidden(true)
                }

                ForEach(bands) { band in
                    let x = xForBandIndex(band.index, plotRect: plotRect)
                    Text(band.compactFrequencyLabel)
                        .font(.system(size: 11, weight: .regular).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .position(x: x, y: plotRect.maxY + bottomAxisHeight * 0.58)
                        .accessibilityHidden(true)
                }

                // VoiceOver adjustable overlay elements per band
                HStack(spacing: 0) {
                    ForEach(bands) { band in
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .accessibilityElement()
                            .accessibilityLabel("\(band.accessibilityFrequencyLabel) equalizer band")
                            .accessibilityValue(formattedDb(band.gainDb))
                            .accessibilityAdjustableAction { direction in
                                guard isInteractive else { return }
                                switch direction {
                                case .increment:
                                    onDragBand(band.index, min(band.gainDb + 1.0, maxDb))
                                    onCommitBand()
                                case .decrement:
                                    onDragBand(band.index, max(band.gainDb - 1.0, minDb))
                                    onCommitBand()
                                @unknown default:
                                    break
                                }
                            }
                    }
                }
                .padding(.leading, leftAxisWidth)
                .padding(.trailing, rightInset)
            }
        }
    }

    private func drawGrid(in context: inout GraphicsContext, plotRect: CGRect) {
        // Subtle S40 official -6..+6 dB zone tint
        let yPlus6 = yForGain(6.0, plotRect: plotRect)
        let yMinus6 = yForGain(-6.0, plotRect: plotRect)
        let safeZone = CGRect(
            x: plotRect.minX,
            y: yPlus6,
            width: plotRect.width,
            height: yMinus6 - yPlus6
        )
        context.fill(Path(safeZone), with: .color(Color.primary.opacity(0.025)))

        for db in [-12.0, -6.0, 0.0, 6.0, 12.0] {
            let y = yForGain(db, plotRect: plotRect)
            var line = Path()
            line.move(to: CGPoint(x: plotRect.minX, y: y))
            line.addLine(to: CGPoint(x: plotRect.maxX, y: y))
            let opacity = (db == 0.0) ? 0.18 : 0.07
            context.stroke(line, with: .color(Color.primary.opacity(opacity)), lineWidth: 1)
        }
    }

    private func drawResponseCurve(in context: inout GraphicsContext, plotRect: CGRect) {
        let samples = EqualizerMath.sampleResponseCurve(
            bands: bands,
            minHz: curveMinHz,
            maxHz: curveMaxHz,
            sampleCount: 160
        )
        guard samples.count >= 2 else { return }

        let logMin = log10(curveMinHz)
        let logMax = log10(curveMaxHz)
        let zeroY = yForGain(0.0, plotRect: plotRect)

        var strokePath = Path()
        var fillPath = Path()

        for (idx, pt) in samples.enumerated() {
            let t = (log10(pt.frequencyHz) - logMin) / (logMax - logMin)
            let x = plotRect.minX + CGFloat(t) * plotRect.width
            let clampedDb = min(max(pt.gainDb, minDb), maxDb)
            let y = yForGain(clampedDb, plotRect: plotRect)

            if idx == 0 {
                strokePath.move(to: CGPoint(x: x, y: y))
                fillPath.move(to: CGPoint(x: x, y: zeroY))
                fillPath.addLine(to: CGPoint(x: x, y: y))
            } else {
                strokePath.addLine(to: CGPoint(x: x, y: y))
                fillPath.addLine(to: CGPoint(x: x, y: y))
            }
        }

        if let last = samples.last {
            let t = (log10(last.frequencyHz) - logMin) / (logMax - logMin)
            let lastX = plotRect.minX + CGFloat(t) * plotRect.width
            fillPath.addLine(to: CGPoint(x: lastX, y: zeroY))
            fillPath.closeSubpath()
        }

        context.fill(fillPath, with: .color(OpenHaylouTheme.accent.opacity(0.11)))
        context.stroke(
            strokePath,
            with: .color(OpenHaylouTheme.accent),
            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        )
    }

    private func drawBandStemsAndHandles(in context: inout GraphicsContext, plotRect: CGRect) {
        let zeroY = yForGain(0.0, plotRect: plotRect)

        for band in bands {
            let x = xForBandIndex(band.index, plotRect: plotRect)
            let handleY = yForGain(band.gainDb, plotRect: plotRect)

            // Vertical track guide
            var guide = Path()
            guide.move(to: CGPoint(x: x, y: plotRect.minY))
            guide.addLine(to: CGPoint(x: x, y: plotRect.maxY))
            context.stroke(guide, with: .color(Color.primary.opacity(0.05)), lineWidth: 1)

            // Active stem from 0 dB to handle
            var stem = Path()
            stem.move(to: CGPoint(x: x, y: zeroY))
            stem.addLine(to: CGPoint(x: x, y: handleY))
            context.stroke(
                stem,
                with: .color(OpenHaylouTheme.accent.opacity(0.55)),
                style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
            )

            // Tactile circular handle (no glow, crisp border)
            let isDragging = (activeBandIndex == band.index)
            let radius: CGFloat = isDragging ? 8.5 : 6.5
            let circleRect = CGRect(
                x: x - radius,
                y: handleY - radius,
                width: radius * 2,
                height: radius * 2
            )
            context.fill(Path(ellipseIn: circleRect), with: .color(OpenHaylouTheme.accent))
            context.stroke(
                Path(ellipseIn: circleRect),
                with: .color(Color.white.opacity(0.9)),
                lineWidth: 1.5
            )
        }
    }

    private func xForBandIndex(_ index: Int, plotRect: CGRect) -> CGFloat {
        guard bands.count > 1 else { return plotRect.midX }
        let step = plotRect.width / CGFloat(bands.count)
        return plotRect.minX + step * (CGFloat(index) + 0.5)
    }

    private func nearestBandIndex(atX x: CGFloat, plotRect: CGRect) -> Int {
        guard !bands.isEmpty else { return 0 }
        let step = plotRect.width / CGFloat(bands.count)
        let raw = Int(((x - plotRect.minX) / max(step, 1)).rounded(.down))
        return min(max(raw, 0), bands.count - 1)
    }

    private func yForGain(_ gainDb: Double, plotRect: CGRect) -> CGFloat {
        let clamped = min(max(gainDb, minDb), maxDb)
        let normalized = (maxDb - clamped) / (maxDb - minDb)
        return plotRect.minY + CGFloat(normalized) * plotRect.height
    }

    private func gainForY(_ y: CGFloat, plotRect: CGRect) -> Double {
        let clampedY = min(max(y, plotRect.minY), plotRect.maxY)
        let normalized = Double((clampedY - plotRect.minY) / max(plotRect.height, 1))
        let rawDb = maxDb - normalized * (maxDb - minDb)
        return (rawDb.rounded()).clamped(to: minDb...maxDb)
    }

    private func formattedDb(_ value: Double) -> String {
        let intVal = Int(value.rounded())
        return intVal > 0 ? "+\(intVal) decibels" : "\(intVal) decibels"
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

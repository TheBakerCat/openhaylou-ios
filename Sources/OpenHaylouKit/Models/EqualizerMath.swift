// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Pure-UI visualization math for plotting smooth composite peaking-biquad frequency response curves
/// on the SwiftUI `Canvas` 10-band equalizer (`20 Hz .. 20 kHz` @ `48 kHz` reference sample rate).
/// Wire encoding of EQ commands is NEVER performed here — all wire encoding goes through `CPhon` (`libphon`).
public enum EqualizerMath: Sendable {
    /// Evaluates the composite magnitude response in dB at `frequencyHz` for a bank of peaking EQ bands.
    public static func compositeMagnitudeDb(
        at frequencyHz: Double,
        bands: [EqualizerBand],
        sampleRateHz: Double = 48_000.0
    ) -> Double {
        guard frequencyHz > 0, sampleRateHz > 0 else { return 0.0 }
        var totalDb = 0.0
        for band in bands where abs(band.gainDb) > 0.001 {
            totalDb += peakingBiquadMagnitudeDb(
                evalHz: frequencyHz,
                centerHz: Double(band.frequencyHz),
                gainDb: band.gainDb,
                q: max(band.qFactor, 0.2),
                sampleRateHz: sampleRateHz
            )
        }
        return totalDb
    }

    /// Samples `sampleCount` log-spaced points across `minHz ... maxHz` returning `(frequencyHz, magnitudeDb)`.
    public static func sampleResponseCurve(
        bands: [EqualizerBand],
        minHz: Double = 20.0,
        maxHz: Double = 20_000.0,
        sampleCount: Int = 160
    ) -> [(frequencyHz: Double, gainDb: Double)] {
        guard sampleCount >= 2 else { return [] }
        let logMin = log10(minHz)
        let logMax = log10(maxHz)
        return (0..<sampleCount).map { idx in
            let t = Double(idx) / Double(sampleCount - 1)
            let freq = pow(10.0, logMin + t * (logMax - logMin))
            let db = compositeMagnitudeDb(at: freq, bands: bands)
            return (freq, db)
        }
    }

    /// Robert Bristow-Johnson Audio EQ Cookbook peaking EQ biquad magnitude in dB.
    private static func peakingBiquadMagnitudeDb(
        evalHz: Double,
        centerHz: Double,
        gainDb: Double,
        q: Double,
        sampleRateHz: Double
    ) -> Double {
        let a = pow(10.0, gainDb / 40.0)
        let w0 = 2.0 * Double.pi * centerHz / sampleRateHz
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * q)

        let b0 = 1.0 + alpha * a
        let b1 = -2.0 * cosW0
        let b2 = 1.0 - alpha * a
        let a0 = 1.0 + alpha / a
        let a1 = -2.0 * cosW0
        let a2 = 1.0 - alpha / a

        let w = 2.0 * Double.pi * evalHz / sampleRateHz
        let cosW = cos(w)
        let cos2W = cos(2.0 * w)
        let sinW = sin(w)
        let sin2W = sin(2.0 * w)

        let numRe = (b0 + b1 * cosW + b2 * cos2W) / a0
        let numIm = (-b1 * sinW - b2 * sin2W) / a0
        let denRe = 1.0 + (a1 / a0) * cosW + (a2 / a0) * cos2W
        let denIm = -(a1 / a0) * sinW - (a2 / a0) * sin2W

        let numMagSq = numRe * numRe + numIm * numIm
        let denMagSq = max(denRe * denRe + denIm * denIm, 1e-18)
        return 10.0 * log10(max(numMagSq / denMagSq, 1e-18))
    }
}

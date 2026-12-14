// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import CryptoKit

// MARK: - Connection Sync Status (Non-Blocking Live Indicator)

public enum ConnectionSyncStatus: String, Sendable, Equatable {
    case disconnected
    case connecting
    case reconnecting
    case syncing
    case connected
    #if DEBUG
    case demo
    #endif

    public var label: String {
        switch self {
        case .disconnected: return "Offline"
        case .connecting: return "Connecting"
        case .reconnecting: return "Reconnecting"
        case .syncing: return "Syncing"
        case .connected: return "Connected"
        #if DEBUG
        case .demo: return "Preview"
        #endif
        }
    }
}

// MARK: - 64-Band Pro PEQ Studio (B4)

public enum PeqFilterType: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case peaking = 0
    case lowShelf = 1
    case highShelf = 2
    case lowPass = 3
    case highPass = 4
    case notch = 5
    case bandPass = 6
    case allPass = 7

    public var id: UInt8 { rawValue }

    public var shortCode: String {
        switch self {
        case .peaking: return "PK"
        case .lowShelf: return "LS"
        case .highShelf: return "HS"
        case .lowPass: return "LP"
        case .highPass: return "HP"
        case .notch: return "NO"
        case .bandPass: return "BP"
        case .allPass: return "AP"
        }
    }

    public var title: String {
        switch self {
        case .peaking: return "Peak"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        case .notch: return "Notch"
        case .bandPass: return "Band Pass"
        case .allPass: return "All Pass"
        }
    }
}

public enum PeqLayerKind: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case base = 0
    case user = 1
    case autoEq = 2
    case emulation = 3

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .base: return "Base"
        case .user: return "User"
        case .autoEq: return "AutoEQ"
        case .emulation: return "Emulation"
        }
    }
}

public struct ProPeqBand: Identifiable, Equatable, Sendable, Codable {
    public let id: UUID
    public var layer: PeqLayerKind
    public var enabled: Bool
    public var type: PeqFilterType
    public var frequencyHz: Double
    public var q: Double
    public var gainDb: Double

    public init(
        id: UUID = UUID(),
        layer: PeqLayerKind = .user,
        enabled: Bool = true,
        type: PeqFilterType = .peaking,
        frequencyHz: Double = 1000.0,
        q: Double = 1.41,
        gainDb: Double = 0.0
    ) {
        self.id = id
        self.layer = layer
        self.enabled = enabled
        self.type = type
        self.frequencyHz = min(max(frequencyHz, 20.0), 20_000.0)
        self.q = min(max(q, 0.1), 24.0)
        self.gainDb = min(max(gainDb, -15.0), 15.0)
    }
}

public struct PeqStudioState: Equatable, Sendable {
    public static let maxBands = 64

    /// Read-only representation of the 10-band Haylou S40 stock acoustic driver curve
    /// (`v1.0.3.0` stock `mode 5` Custom EQ base, `0.00 dB` global gain).
    /// Owned by firmware in hardware slots 54..63 and never transmitted in editable `txBands`.
    public static let stockBaseProfile: [ProPeqBand] = [
        ProPeqBand(layer: .base, enabled: true, type: .highPass, frequencyHz: 30.0, q: 0.70, gainDb: 0.0),
        ProPeqBand(layer: .base, enabled: true, type: .lowShelf, frequencyHz: 130.0, q: 1.50, gainDb: 2.0),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 130.0, q: 0.45, gainDb: -5.5),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 265.0, q: 0.70, gainDb: -5.5),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 700.0, q: 1.00, gainDb: -2.0),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 1100.0, q: 1.10, gainDb: -2.5),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 2500.0, q: 2.20, gainDb: -2.0),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 6200.0, q: 3.00, gainDb: -8.0),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 8000.0, q: 4.00, gainDb: -1.5),
        ProPeqBand(layer: .base, enabled: true, type: .peaking, frequencyHz: 10000.0, q: 4.00, gainDb: -5.0)
    ]

    public var bands: [ProPeqBand]
    public var savedFlashBands: [ProPeqBand]
    public var enabledLayers: Set<PeqLayerKind>
    public var activeEditLayer: PeqLayerKind
    public var autoPreampEnabled: Bool
    public var manualPreampDb: Double
    public var effectivePreampDb: Double
    public var globalBypass: Bool
    public var soloBandId: UUID?
    public var selectedBandId: UUID?
    public var activeAutoEqName: String?
    public var activeEmulationName: String?
    public var ramDirty: Bool

    public init(
        bands: [ProPeqBand],
        savedFlashBands: [ProPeqBand]? = nil,
        enabledLayers: Set<PeqLayerKind> = Set(PeqLayerKind.allCases),
        activeEditLayer: PeqLayerKind = .user,
        autoPreampEnabled: Bool = true,
        manualPreampDb: Double = 0.0,
        globalBypass: Bool = false,
        soloBandId: UUID? = nil,
        selectedBandId: UUID? = nil,
        activeAutoEqName: String? = nil,
        activeEmulationName: String? = nil,
        ramDirty: Bool = false
    ) {
        let editableCap = enabledLayers.contains(.base)
            ? (Self.maxBands - Self.stockBaseProfile.count)
            : Self.maxBands
        let editableBands = bands.filter { $0.layer != .base }
        self.bands = Array(editableBands.prefix(editableCap))
        self.savedFlashBands = (savedFlashBands ?? self.bands).filter { $0.layer != .base }
        self.enabledLayers = enabledLayers
        self.activeEditLayer = (activeEditLayer == .base) ? .user : activeEditLayer
        self.autoPreampEnabled = autoPreampEnabled
        self.manualPreampDb = manualPreampDb
        self.globalBypass = globalBypass
        self.soloBandId = soloBandId
        self.selectedBandId = selectedBandId ?? self.bands.first?.id
        self.activeAutoEqName = activeAutoEqName
        self.activeEmulationName = activeEmulationName
        self.ramDirty = ramDirty
        self.effectivePreampDb = 0.0
        recomputePreamp()
    }

    public static func makeDefault() -> PeqStudioState {
        PeqStudioState(bands: [])
    }

    /// Maximum editable Studio bands (`54` when firmware `Base (10)` is enabled, `64` otherwise).
    public var editableBandCap: Int {
        enabledLayers.contains(.base) ? (Self.maxBands - Self.stockBaseProfile.count) : Self.maxBands
    }

    /// Total occupied hardware slots including firmware-owned `Base (10)` when enabled.
    public var totalUsedBands: Int {
        bands.count + (enabledLayers.contains(.base) ? Self.stockBaseProfile.count : 0)
    }

    public func layerCount(_ layer: PeqLayerKind) -> Int {
        if layer == .base {
            return Self.stockBaseProfile.count
        }
        return bands.reduce(into: 0) { if $1.layer == layer { $0 += 1 } }
    }

    /// All enabled non-Base bands in active layers, used for wire transmission (`0x14`).
    /// Keeps the full editable filter bank intact across GlobalBypass and Solo switches.
    public var txBands: [ProPeqBand] {
        let filtered = bands.filter { band in
            band.enabled && band.layer != .base && enabledLayers.contains(band.layer)
        }
        return Array(filtered.prefix(editableBandCap))
    }

    /// Active bands contributing to the plotted composite curve and Auto-Preamp calculation.
    /// Excludes firmware-owned `.base` bands.
    public var activeBands: [ProPeqBand] {
        guard !globalBypass else { return [] }
        let filtered = bands.filter { band in
            guard band.enabled, band.layer != .base, enabledLayers.contains(band.layer) else { return false }
            if let solo = soloBandId {
                return band.id == solo
            }
            return true
        }
        return Array(filtered.prefix(editableBandCap))
    }

    public var selectedBand: ProPeqBand? {
        guard let selectedBandId else { return nil }
        return bands.first(where: { $0.id == selectedBandId })
    }

    public mutating func recomputePreamp() {
        if globalBypass {
            effectivePreampDb = 0.0
        } else if autoPreampEnabled {
            effectivePreampDb = ProPeqMath.computeAutoPreampDb(bands: activeBands)
        } else {
            effectivePreampDb = min(max(manualPreampDb, -24.0), 0.0)
        }
    }
}

// MARK: - RBJ 8-Filter Math (64-Band Pro PEQ Studio)

public enum ProPeqMath: Sendable {
    public struct BiquadCoeffs: Sendable {
        public let b0, b1, b2, a1, a2: Double
        public static let identity = BiquadCoeffs(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
    }

    public static func makeRbjBiquad(
        type: PeqFilterType,
        frequencyHz: Double,
        gainDb: Double,
        q: Double,
        sampleRateHz: Double = 48_000.0
    ) -> BiquadCoeffs {
        let safeQ = min(max(q, 0.1), 24.0)
        guard frequencyHz > 5.0, frequencyHz < sampleRateHz * 0.495 else { return .identity }
        let gainDependent = (type == .peaking || type == .lowShelf || type == .highShelf)
        if gainDependent && abs(gainDb) < 1e-4 {
            return .identity
        }

        let a = pow(10.0, gainDb / 40.0)
        let w0 = 2.0 * Double.pi * frequencyHz / sampleRateHz
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * safeQ)

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch type {
        case .peaking:
            b0 = 1.0 + alpha * a
            b1 = -2.0 * cosW0
            b2 = 1.0 - alpha * a
            a0 = 1.0 + alpha / a
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha / a
        case .lowShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
            b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha)
            b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0)
            b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha)
            a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha
            a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0)
            a2 = (a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha
        case .highShelf:
            let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
            b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha)
            b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0)
            b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha)
            a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha
            a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0)
            a2 = (a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha
        case .lowPass:
            b0 = (1.0 - cosW0) * 0.5
            b1 = 1.0 - cosW0
            b2 = (1.0 - cosW0) * 0.5
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha
        case .highPass:
            b0 = (1.0 + cosW0) * 0.5
            b1 = -(1.0 + cosW0)
            b2 = (1.0 + cosW0) * 0.5
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha
        case .notch:
            b0 = 1.0
            b1 = -2.0 * cosW0
            b2 = 1.0
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha
        case .bandPass:
            b0 = alpha
            b1 = 0.0
            b2 = -alpha
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha
        case .allPass:
            b0 = 1.0 - alpha
            b1 = -2.0 * cosW0
            b2 = 1.0 + alpha
            a0 = 1.0 + alpha
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha
        }
        guard abs(a0) > 1e-12 else { return .identity }
        return BiquadCoeffs(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func magnitudeSquared(_ c: BiquadCoeffs, at freqHz: Double, sampleRateHz: Double = 48_000.0) -> Double {
        let w = 2.0 * Double.pi * freqHz / sampleRateHz
        let phi = sin(w * 0.5)
        let phi2 = phi * phi
        let num = pow(c.b0 + c.b1 + c.b2, 2.0)
            - 4.0 * (c.b0 * c.b1 + 4.0 * c.b0 * c.b2 + c.b1 * c.b2) * phi2
            + 16.0 * c.b0 * c.b2 * phi2 * phi2
        let den = pow(1.0 + c.a1 + c.a2, 2.0)
            - 4.0 * (c.a1 + 4.0 * c.a2 + c.a1 * c.a2) * phi2
            + 16.0 * c.a2 * phi2 * phi2
        guard den > 1e-18 else { return 1.0 }
        return max(num / den, 1e-12)
    }

    public static func singleBandResponseDb(_ band: ProPeqBand, at freqHz: Double, sampleRateHz: Double = 48_000.0) -> Double {
        guard band.enabled else { return 0.0 }
        let c = makeRbjBiquad(type: band.type, frequencyHz: band.frequencyHz, gainDb: band.gainDb, q: band.q, sampleRateHz: sampleRateHz)
        return 10.0 * log10(magnitudeSquared(c, at: freqHz, sampleRateHz: sampleRateHz))
    }

    public static func compositeResponseDb(
        bands: [ProPeqBand],
        at freqHz: Double,
        preampDb: Double = 0.0,
        sampleRateHz: Double = 48_000.0
    ) -> Double {
        var totalMag2 = 1.0
        for band in bands.prefix(PeqStudioState.maxBands) where band.enabled {
            let c = makeRbjBiquad(type: band.type, frequencyHz: band.frequencyHz, gainDb: band.gainDb, q: band.q, sampleRateHz: sampleRateHz)
            totalMag2 *= magnitudeSquared(c, at: freqHz, sampleRateHz: sampleRateHz)
        }
        return preampDb + 10.0 * log10(max(totalMag2, 1e-12))
    }

    public static func computeAutoPreampDb(bands: [ProPeqBand], sampleRateHz: Double = 48_000.0) -> Double {
        let logMin = log10(20.0)
        let logMax = log10(20_000.0)
        var peakDb = 0.0
        let steps = 128
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let freq = pow(10.0, logMin + t * (logMax - logMin))
            let resp = compositeResponseDb(bands: bands, at: freq, preampDb: 0.0, sampleRateHz: sampleRateHz)
            if resp > peakDb { peakDb = resp }
        }
        return peakDb > 0.05 ? -min(24.0, (peakDb * 10.0).rounded() / 10.0) : 0.0
    }
}

// MARK: - AutoEQ Parser & Built-in Target Emulations

public struct TargetEmulationPreset: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let bands: [ProPeqBand]

    public static let builtIn: [TargetEmulationPreset] = [
        TargetEmulationPreset(
            id: "harman_2018",
            name: "Harman Over-Ear 2018",
            subtitle: "Controlled sub-bass shelf with balanced upper-mid presence",
            bands: [
                ProPeqBand(layer: .emulation, type: .lowShelf, frequencyHz: 105, q: 0.71, gainDb: 3.2),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 220, q: 1.10, gainDb: -1.8),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 2900, q: 1.40, gainDb: 2.4),
                ProPeqBand(layer: .emulation, type: .highShelf, frequencyHz: 9500, q: 0.75, gainDb: 1.1)
            ]
        ),
        TargetEmulationPreset(
            id: "studio_diffuse",
            name: "Studio Reference Diffuse",
            subtitle: "Flat midband with restrained bass for analytical mixing",
            bands: [
                ProPeqBand(layer: .emulation, type: .lowShelf, frequencyHz: 85, q: 0.70, gainDb: -1.5),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 340, q: 1.20, gainDb: -1.0),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 3600, q: 1.80, gainDb: 1.5),
                ProPeqBand(layer: .emulation, type: .highShelf, frequencyHz: 11000, q: 0.80, gainDb: 0.8)
            ]
        ),
        TargetEmulationPreset(
            id: "warm_audiophile",
            name: "Warm Reference",
            subtitle: "Gentle low-mid warmth and relaxed 6 kHz sibilance",
            bands: [
                ProPeqBand(layer: .emulation, type: .lowShelf, frequencyHz: 120, q: 0.65, gainDb: 2.5),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 1800, q: 1.10, gainDb: 0.8),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 6200, q: 2.40, gainDb: -2.6),
                ProPeqBand(layer: .emulation, type: .highShelf, frequencyHz: 12000, q: 0.70, gainDb: -1.0)
            ]
        ),
        TargetEmulationPreset(
            id: "vocal_monitor",
            name: "Vocal Monitor",
            subtitle: "Intimate presence band with clean sub-bass roll-off",
            bands: [
                ProPeqBand(layer: .emulation, type: .highPass, frequencyHz: 35, q: 0.71, gainDb: 0.0),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 250, q: 1.30, gainDb: -2.0),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 2400, q: 1.20, gainDb: 3.0),
                ProPeqBand(layer: .emulation, type: .peaking, frequencyHz: 5200, q: 2.00, gainDb: 1.2)
            ]
        )
    ]
}

public enum AutoEqParser: Sendable {
    public struct ParseResult: Sendable {
        public let name: String?
        public let preampDb: Double?
        public let bands: [ProPeqBand]
    }

    public static let sampleS40Profile = """
    Preamp: -4.6 dB
    Filter 1: ON LSC Fc 105 Hz Gain 4.2 dB Q 0.71
    Filter 2: ON PK Fc 210 Hz Gain -2.4 dB Q 1.30
    Filter 3: ON PK Fc 1650 Hz Gain 2.1 dB Q 1.90
    Filter 4: ON PK Fc 3200 Hz Gain 3.4 dB Q 2.20
    Filter 5: ON PK Fc 5900 Hz Gain -3.8 dB Q 3.60
    Filter 6: ON HSC Fc 10000 Hz Gain 1.5 dB Q 0.70
    """

    public static func parse(_ text: String, maxBands: Int = PeqStudioState.maxBands) -> ParseResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxBands > 0 else {
            return ParseResult(name: nil, preampDb: nil, bands: [])
        }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return parseJson(trimmed, maxBands: maxBands)
        }
        return parseParametricTxt(trimmed, maxBands: maxBands)
    }

    private static func filterType(from token: String) -> PeqFilterType {
        switch token.uppercased() {
        case "LSC", "LS", "LSQ", "LOWSHELF": return .lowShelf
        case "HSC", "HS", "HSQ", "HIGHSHELF": return .highShelf
        case "LP", "LPQ", "LOWPASS": return .lowPass
        case "HP", "HPQ", "HIGHPASS": return .highPass
        case "NO", "NOTCH": return .notch
        case "BP", "BANDPASS": return .bandPass
        case "AP", "ALLPASS": return .allPass
        default: return .peaking
        }
    }

    private static func parseParametricTxt(_ text: String, maxBands: Int) -> ParseResult {
        var preamp: Double?
        var bands: [ProPeqBand] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("preamp:") {
                let parts = line.dropFirst(7).split(whereSeparator: \.isWhitespace)
                if let first = parts.first, let val = Double(first) {
                    preamp = min(max(val, -24.0), 6.0)
                }
                continue
            }
            guard line.lowercased().hasPrefix("filter"), let colon = line.firstIndex(of: ":") else {
                continue
            }
            let tokens = line[line.index(after: colon)...].split(whereSeparator: \.isWhitespace).map(String.init)
            var enabled = true
            var ftype: PeqFilterType = .peaking
            var freq: Double?
            var gain = 0.0
            var q = 1.41

            var idx = 0
            while idx < tokens.count {
                let tok = tokens[idx]
                let up = tok.uppercased()
                if up == "ON" {
                    enabled = true
                } else if up == "OFF" {
                    enabled = false
                } else if ["PK", "LSC", "LS", "LSQ", "HSC", "HS", "HSQ", "LP", "LPQ", "HP", "HPQ", "NO", "BP", "AP"].contains(up) {
                    ftype = filterType(from: up)
                } else if up == "FC", idx + 1 < tokens.count, let v = Double(tokens[idx + 1]) {
                    freq = v
                    idx += 1
                } else if up == "GAIN", idx + 1 < tokens.count, let v = Double(tokens[idx + 1]) {
                    gain = v
                    idx += 1
                } else if up == "Q", idx + 1 < tokens.count, let v = Double(tokens[idx + 1]) {
                    q = v
                    idx += 1
                }
                idx += 1
            }

            if let freq, bands.count < maxBands {
                bands.append(ProPeqBand(
                    layer: .autoEq,
                    enabled: enabled,
                    type: ftype,
                    frequencyHz: freq,
                    q: q,
                    gainDb: gain
                ))
            }
        }
        return ParseResult(name: nil, preampDb: preamp, bands: bands)
    }

    private static func parseJson(_ text: String, maxBands: Int) -> ParseResult {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return ParseResult(name: nil, preampDb: nil, bands: [])
        }
        var name: String?
        var preamp: Double?
        var rawFilters: [[String: Any]] = []

        if let dict = json as? [String: Any] {
            name = dict["name"] as? String
            if let p = dict["preamp"] as? Double { preamp = p }
            else if let p = dict["preamp"] as? Int { preamp = Double(p) }
            if let arr = dict["filters"] as? [[String: Any]] {
                rawFilters = arr
            }
        } else if let arr = json as? [[String: Any]] {
            rawFilters = arr
        }

        var bands: [ProPeqBand] = []
        for item in rawFilters where bands.count < maxBands {
            let freqVal = (item["fc"] as? Double)
                ?? (item["freq"] as? Double)
                ?? (item["frequency"] as? Double)
                ?? (item["fc"] as? Int).map(Double.init)
                ?? (item["freq"] as? Int).map(Double.init)
            guard let freqVal else { continue }
            let gainVal = (item["gain"] as? Double)
                ?? (item["gain_db"] as? Double)
                ?? (item["gain"] as? Int).map(Double.init)
                ?? 0.0
            let qVal = (item["q"] as? Double)
                ?? (item["Q"] as? Double)
                ?? (item["q"] as? Int).map(Double.init)
                ?? 1.41
            let typeStr = (item["type"] as? String) ?? "PK"
            let enabled = (item["enabled"] as? Bool) ?? true
            bands.append(ProPeqBand(
                layer: .autoEq,
                enabled: enabled,
                type: filterType(from: typeStr),
                frequencyHz: freqVal,
                q: qVal,
                gainDb: gainVal
            ))
        }
        return ParseResult(name: name, preampDb: preamp, bands: bands)
    }
}

// MARK: - Psychoacoustics (C1-C3)

public enum Bs2bCrossfeedPreset: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case off = 0
    case default700 = 1
    case cmoy = 2
    case jmeier = 3

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .default700: return "700 Hz"
        case .cmoy: return "CMoy"
        case .jmeier: return "JMeier"
        }
    }
}

public struct PsychoacousticsSettings: Equatable, Sendable, Codable {
    public var fletcherMunsonEnabled: Bool
    public var referenceSplDb: Int
    public var loudnessStrengthPct: Int
    public var bs2bPreset: Bs2bCrossfeedPreset
    public var midSideWidthPct: Int
    public var warmTubeEnabled: Bool
    public var warmTubeDrivePct: Int
    public var psychoBassEnabled: Bool
    public var psychoBassBlendPct: Int
    public var psychoBassCutoffHz: Int

    public init(
        fletcherMunsonEnabled: Bool = false,
        referenceSplDb: Int = 80,
        loudnessStrengthPct: Int = 55,
        bs2bPreset: Bs2bCrossfeedPreset = .off,
        midSideWidthPct: Int = 100,
        warmTubeEnabled: Bool = false,
        warmTubeDrivePct: Int = 30,
        psychoBassEnabled: Bool = false,
        psychoBassBlendPct: Int = 35,
        psychoBassCutoffHz: Int = 90
    ) {
        self.fletcherMunsonEnabled = fletcherMunsonEnabled
        self.referenceSplDb = min(max(referenceSplDb, 65), 95)
        self.loudnessStrengthPct = min(max(loudnessStrengthPct, 0), 100)
        self.bs2bPreset = bs2bPreset
        self.midSideWidthPct = min(max(midSideWidthPct, 50), 150)
        self.warmTubeEnabled = warmTubeEnabled
        self.warmTubeDrivePct = min(max(warmTubeDrivePct, 0), 100)
        self.psychoBassEnabled = psychoBassEnabled
        self.psychoBassBlendPct = min(max(psychoBassBlendPct, 0), 100)
        self.psychoBassCutoffHz = min(max(psychoBassCutoffHz, 60), 140)
    }
}

// MARK: - Short 48 kHz Partitioned Stereo Convolver (C4, 0x16)

public enum ConvolverBuiltinPreset: UInt8, CaseIterable, Identifiable, Sendable {
    case studioNearfield = 0
    case warmRoom = 1
    case tightMonitor = 2

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .studioNearfield: return "Studio Nearfield"
        case .warmRoom: return "Warm Room"
        case .tightMonitor: return "Tight Monitor"
        }
    }

    public var taps: Int {
        switch self {
        case .studioNearfield: return 256
        case .warmRoom: return 384
        case .tightMonitor: return 256
        }
    }
}

public struct ConvolverSettings: Equatable, Sendable, Codable {
    public var enabled: Bool
    public var wetPct: Int
    public var gainDbX10: Int
    public var channels: Int
    public var loadedTaps: Int
    public var maxTaps: Int
    public var sampleRateHz: Int
    public var loadedIrName: String?

    public init(
        enabled: Bool = false,
        wetPct: Int = 100,
        gainDbX10: Int = 0,
        channels: Int = 2,
        loadedTaps: Int = 0,
        maxTaps: Int = 1024,
        sampleRateHz: Int = 48_000,
        loadedIrName: String? = nil
    ) {
        self.enabled = enabled
        self.wetPct = min(max(wetPct, 0), 100)
        self.gainDbX10 = min(max(gainDbX10, -120), 60)
        self.channels = channels
        self.loadedTaps = loadedTaps
        self.maxTaps = maxTaps
        self.sampleRateHz = sampleRateHz
        self.loadedIrName = loadedIrName
    }
}

// MARK: - Hardware Peripherals: Touch (PB00), Bi-Color LED (PC02/PB04), IMU & Auto-Sleep (0x20)

public enum LedIndicatorMode: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case offSilent = 0
    case minimal = 1
    case standard = 2
    case chargingOnly = 3

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .offSilent: return "Off (Silent)"
        case .minimal: return "Minimal"
        case .standard: return "Standard"
        case .chargingOnly: return "Charging"
        }
    }

    public var subtitle: String {
        switch self {
        case .offSilent: return "Both LEDs stay completely off in High-Z"
        case .minimal: return "Subtle status cues for pairing and low battery"
        case .standard: return "Full status cues for pairing, charging, and alerts"
        case .chargingOnly: return "LED activates only while USB-C charging"
        }
    }
}

public struct PeripheralsSettings: Equatable, Sendable, Codable {
    public var idleToStandbySec: Int
    public var layflatToDeepSec: Int
    public var touchEnabled: Bool
    public var palmTransparencyEnabled: Bool
    public var tapEnabled: Bool
    public var palmDuckMedia: Bool
    public var palmHoldMs: Int
    public var palmDuckPct: Int
    public var ledMode: LedIndicatorMode
    public var ledBrightnessPct: Int
    public var ledRedEnabled: Bool
    public var ledWhiteEnabled: Bool
    public var imuWearEnabled: Bool
    public var imuWearPause: Bool
    public var imuWearAnc: Bool
    public var imuHeadShakeStcGate: Bool
    public var autoOffMinutes: Int

    public init(
        idleToStandbySec: Int = 60,
        layflatToDeepSec: Int = 1800,
        touchEnabled: Bool = true,
        palmTransparencyEnabled: Bool = true,
        tapEnabled: Bool = true,
        palmDuckMedia: Bool = true,
        palmHoldMs: Int = 250,
        palmDuckPct: Int = 70,
        ledMode: LedIndicatorMode = .standard,
        ledBrightnessPct: Int = 40,
        ledRedEnabled: Bool = true,
        ledWhiteEnabled: Bool = true,
        imuWearEnabled: Bool = true,
        imuWearPause: Bool = true,
        imuWearAnc: Bool = true,
        imuHeadShakeStcGate: Bool = true,
        autoOffMinutes: Int = 30
    ) {
        self.idleToStandbySec = idleToStandbySec
        self.layflatToDeepSec = layflatToDeepSec
        self.touchEnabled = touchEnabled
        self.palmTransparencyEnabled = palmTransparencyEnabled
        self.tapEnabled = tapEnabled
        self.palmDuckMedia = palmDuckMedia
        self.palmHoldMs = min(max(palmHoldMs, 100), 2000)
        self.palmDuckPct = min(max(palmDuckPct, 0), 100)
        self.ledMode = ledMode
        self.ledBrightnessPct = min(max(ledBrightnessPct, 0), 100)
        self.ledRedEnabled = ledRedEnabled
        self.ledWhiteEnabled = ledWhiteEnabled
        self.imuWearEnabled = imuWearEnabled
        self.imuWearPause = imuWearPause
        self.imuWearAnc = imuWearAnc
        self.imuHeadShakeStcGate = imuHeadShakeStcGate
        self.autoOffMinutes = min(max(autoOffMinutes, 0), 240)
    }

    /// Ensures non-silent LED modes never transmit an empty color mask or 0% brightness.
    public func healedForLedMode() -> PeripheralsSettings {
        var copy = self
        if copy.ledMode != .offSilent {
            if !copy.ledRedEnabled && !copy.ledWhiteEnabled {
                copy.ledRedEnabled = true
                copy.ledWhiteEnabled = true
            }
            if copy.ledBrightnessPct <= 0 {
                copy.ledBrightnessPct = 40
            }
        }
        return copy
    }
}

// MARK: - Silent Crash Dump Notice (F3)

public struct CrashDumpSummary: Equatable, Sendable {
    public var present: Bool
    public var dismissed: Bool
    public var crcValid: Bool
    public var uptimeMs: UInt32
    public var activeBankBase: UInt32
    public var fingerprint: String
    public var summary: String
    public var formattedReport: String

    public init(
        present: Bool = false,
        dismissed: Bool = false,
        crcValid: Bool = false,
        uptimeMs: UInt32 = 0,
        activeBankBase: UInt32 = 0,
        fingerprint: String = "",
        summary: String = "",
        formattedReport: String = ""
    ) {
        self.present = present
        self.dismissed = dismissed
        self.crcValid = crcValid
        self.uptimeMs = uptimeMs
        self.activeBankBase = activeBankBase
        self.fingerprint = fingerprint
        self.summary = summary
        self.formattedReport = formattedReport
    }

    public static func from(
        present: Bool,
        crcValid: Bool,
        uptimeMs: UInt32,
        activeBankBase: UInt32,
        reti: UInt32,
        rets: UInt32,
        psr: UInt32,
        lastLog: String
    ) -> CrashDumpSummary {
        guard present else { return CrashDumpSummary() }
        let sec = Double(uptimeMs) / 1000.0
        let summary = String(
            format: "Silent recovery log captured (uptime %.1f s, %@)",
            sec,
            crcValid ? "CRC verified" : "partial"
        )
        let fingerprint = "\(uptimeMs)-\(activeBankBase)-\(reti)-\(rets)-\(psr)-\(lastLog)"
        let report = """
        # Phon Silent Crash Report
        uptime_ms: \(uptimeMs)
        active_bank_base: 0x\(String(activeBankBase, radix: 16, uppercase: true))
        crc_valid: \(crcValid)
        reti: 0x\(String(reti, radix: 16, uppercase: true))  rets: 0x\(String(rets, radix: 16, uppercase: true))  psr: 0x\(String(psr, radix: 16, uppercase: true))
        last_log: \(lastLog)
        """
        return CrashDumpSummary(
            present: true,
            dismissed: false,
            crcValid: crcValid,
            uptimeMs: uptimeMs,
            activeBankBase: activeBankBase,
            fingerprint: fingerprint,
            summary: summary,
            formattedReport: report
        )
    }
}

// MARK: - Device Logs Viewer (0x35 Crash Dumps + 0x38 Runtime Log Ring)

public enum DeviceLogFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case crash = "Crashes"
    case runtime = "Runtime"

    public var id: String { rawValue }
}

public enum DeviceLogSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newestFirst = "Newest First"
    case oldestFirst = "Oldest First"

    public var id: String { rawValue }
}

public enum DeviceLogEntryCategory: String, Sendable, Equatable {
    case crash = "Crash"
    case runtime = "Runtime"
}

public struct DeviceLogEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public var capturedAt: Date
    public var firstSeenAt: Date?
    public let uptimeMs: UInt32?
    public let slotIndex: Int?
    public let bank: Int?
    public let crashFingerprint: String?
    public let category: DeviceLogEntryCategory
    public let title: String
    public let detail: String
    public let formattedExport: String

    public var body: String { detail }

    public init(
        id: String,
        capturedAt: Date,
        firstSeenAt: Date? = nil,
        uptimeMs: UInt32? = nil,
        slotIndex: Int? = nil,
        bank: Int? = nil,
        crashFingerprint: String? = nil,
        category: DeviceLogEntryCategory,
        title: String,
        detail: String,
        formattedExport: String
    ) {
        self.id = id
        self.capturedAt = capturedAt
        self.firstSeenAt = firstSeenAt
        self.uptimeMs = uptimeMs
        self.slotIndex = slotIndex
        self.bank = bank
        self.crashFingerprint = crashFingerprint
        self.category = category
        self.title = title
        self.detail = detail
        self.formattedExport = formattedExport
    }

    public var resolvedCrashFingerprint: String {
        if let crashFingerprint, !crashFingerprint.isEmpty {
            return crashFingerprint
        }
        return Self.makeCrashFingerprint(
            slotIndex: slotIndex ?? 0,
            bank: bank ?? 0,
            uptimeMs: uptimeMs ?? 0,
            body: detail
        )
    }

    public static func makeCrashFingerprint(
        slotIndex: Int,
        bank: Int,
        uptimeMs: UInt32,
        body: String
    ) -> String {
        let digest = SHA256.hash(data: Data(body.utf8))
        let bodyHash = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(slotIndex)|\(bank)|\(uptimeMs)|\(bodyHash)"
    }

    public var formattedUptime: String? {
        guard let uptimeMs else { return nil }
        let totalSec = uptimeMs / 1000
        let ms = uptimeMs % 1000
        let hours = totalSec / 3600
        let mins = (totalSec % 3600) / 60
        let secs = totalSec % 60
        return String(format: "%02d:%02d:%02d.%03d", hours, mins, secs, ms)
    }
}

// MARK: - Wave 3 Ecosystem: Multipoint (D1), Fast/Swift Pair (D2), Find-My Siren & Beacons (D3)

public enum MultipointPolicy: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case callPriority = 0
    case lastActiveWins = 1
    case manualLock = 2

    public var id: UInt8 { rawValue }

    public var title: String {
        switch self {
        case .callPriority: return "Call Priority"
        case .lastActiveWins: return "Last Active"
        case .manualLock: return "Manual Lock"
        }
    }
}

public struct MultipointHostSlot: Identifiable, Equatable, Sendable, Codable {
    public let id: Int
    public var name: String
    public var connected: Bool
    public var a2dpStreaming: Bool
    public var hfpCallActive: Bool
    public var activeAudioSource: Bool
    public var rssiDbm: Int

    public init(
        id: Int,
        name: String,
        connected: Bool = false,
        a2dpStreaming: Bool = false,
        hfpCallActive: Bool = false,
        activeAudioSource: Bool = false,
        rssiDbm: Int = 0
    ) {
        self.id = id
        self.name = name
        self.connected = connected
        self.a2dpStreaming = a2dpStreaming
        self.hfpCallActive = hfpCallActive
        self.activeAudioSource = activeAudioSource
        self.rssiDbm = rssiDbm
    }
}

public struct MultipointSettings: Equatable, Sendable, Codable {
    public var enabled: Bool
    public var policy: MultipointPolicy
    public var activeSlot: Int?
    public var hosts: [MultipointHostSlot]

    public init(
        enabled: Bool = true,
        policy: MultipointPolicy = .callPriority,
        activeSlot: Int? = nil,
        hosts: [MultipointHostSlot] = []
    ) {
        self.enabled = enabled
        self.policy = policy
        self.activeSlot = activeSlot
        self.hosts = hosts
    }
}

public struct PairingProtoSettings: Equatable, Sendable, Codable {
    public var fastPairEnabled: Bool
    public var swiftPairEnabled: Bool
    public var fastPairKeyLoaded: Bool
    public var fastPairDiscoverableOnly: Bool
    public var fastPairModelIdHex: String
    public var fastPairTxPowerDbm: Int
    public var swiftPairIntervalMs: Int
    public var swiftPairName: String

    public init(
        fastPairEnabled: Bool = false,
        swiftPairEnabled: Bool = false,
        fastPairKeyLoaded: Bool = false,
        fastPairDiscoverableOnly: Bool = false,
        fastPairModelIdHex: String = "000000",
        fastPairTxPowerDbm: Int = -60,
        swiftPairIntervalMs: Int = 250,
        swiftPairName: String = "Haylou S40"
    ) {
        self.fastPairEnabled = fastPairEnabled
        self.swiftPairEnabled = swiftPairEnabled
        self.fastPairKeyLoaded = fastPairKeyLoaded
        self.fastPairDiscoverableOnly = fastPairDiscoverableOnly
        self.fastPairModelIdHex = fastPairModelIdHex
        self.fastPairTxPowerDbm = min(max(fastPairTxPowerDbm, -100), 20)
        self.swiftPairIntervalMs = min(max(swiftPairIntervalMs, 100), 2000)
        self.swiftPairName = swiftPairName
    }
}

public enum FindMyNetwork: UInt8, CaseIterable, Identifiable, Sendable, Codable {
    case appleHaystack = 0
    case googleFmdn = 1

    public var id: UInt8 { rawValue }

    public var keyByteLength: Int {
        switch self {
        case .appleHaystack: return 28
        case .googleFmdn: return 32
        }
    }

    public var title: String {
        switch self {
        case .appleHaystack: return "MaclessHaystack"
        case .googleFmdn: return "Google FMDN"
        }
    }
}

public struct FindMySettings: Equatable, Sendable, Codable {
    public var sirenActive: Bool
    public var sirenVolumePct: Int
    public var sirenRemainingSec: Int
    public var appleHaystackEnabled: Bool
    public var googleFmdnEnabled: Bool
    public var periodicWakeEnabled: Bool
    public var appleKeyLoaded: Bool
    public var googleKeyLoaded: Bool
    public var wakeIntervalSec: Int
    public var burstDurationSec: Int
    public var beaconTxPowerDbm: Int
    public var keyRotationMin: Int

    public init(
        sirenActive: Bool = false,
        sirenVolumePct: Int = 90,
        sirenRemainingSec: Int = 0,
        appleHaystackEnabled: Bool = false,
        googleFmdnEnabled: Bool = false,
        periodicWakeEnabled: Bool = false,
        appleKeyLoaded: Bool = false,
        googleKeyLoaded: Bool = false,
        wakeIntervalSec: Int = 300,
        burstDurationSec: Int = 3,
        beaconTxPowerDbm: Int = 0,
        keyRotationMin: Int = 15
    ) {
        self.sirenActive = sirenActive
        self.sirenVolumePct = min(max(sirenVolumePct, 10), 100)
        self.sirenRemainingSec = max(sirenRemainingSec, 0)
        self.appleHaystackEnabled = appleHaystackEnabled
        self.googleFmdnEnabled = googleFmdnEnabled
        self.periodicWakeEnabled = periodicWakeEnabled
        self.appleKeyLoaded = appleKeyLoaded
        self.googleKeyLoaded = googleKeyLoaded
        self.wakeIntervalSec = min(max(wakeIntervalSec, 30), 3600)
        self.burstDurationSec = min(max(burstDurationSec, 1), 15)
        self.beaconTxPowerDbm = min(max(beaconTxPowerDbm, -40), 8)
        self.keyRotationMin = keyRotationMin == 0 ? 0 : min(max(keyRotationMin, 15), 240)
    }
}

public enum EcosystemKeyCodec: Sendable {
    public static func parseHex(_ raw: String, expectedBytes: Int) -> Data? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard cleaned.count == expectedBytes * 2 else { return nil }
        var bytes = Data()
        bytes.reserveCapacity(expectedBytes)
        var idx = cleaned.startIndex
        for _ in 0..<expectedBytes {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let b = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        return bytes
    }

    /// Parses standard or URL-safe Base64 (with or without `=` padding) matching `expectedBytes`.
    public static func parseBase64(_ raw: String, expectedBytes: Int) -> Data? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard !cleaned.isEmpty else { return nil }
        let rem = cleaned.count % 4
        if rem != 0 {
            cleaned.append(String(repeating: "=", count: 4 - rem))
        }
        guard let decoded = Data(base64Encoded: cleaned), decoded.count == expectedBytes else {
            return nil
        }
        return decoded
    }

    /// Parses either Hex or Base64 key material matching `expectedBytes`.
    public static func parseKey(_ raw: String, expectedBytes: Int) -> Data? {
        if let hex = parseHex(raw, expectedBytes: expectedBytes) {
            return hex
        }
        return parseBase64(raw, expectedBytes: expectedBytes)
    }

    public static func generateRandomKey(byteCount: Int) -> Data {
        var bytes = Data(count: byteCount)
        for i in 0..<byteCount {
            bytes[i] = UInt8.random(in: 0...255)
        }
        if byteCount > 0 {
            bytes[0] |= 1
        }
        return bytes
    }
}

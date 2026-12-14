// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Persists user-created 10-band Custom Equalizer profiles as local JSON inside Application Support
/// (or a custom file URL during unit testing).
public actor CustomPresetStore {
    private let storageURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.storageURL = base
                .appendingPathComponent("OpenHaylou", isDirectory: true)
                .appendingPathComponent("custom_eq_presets.json", isDirectory: false)
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func loadProfiles() -> [CustomEqualizerProfile] {
        guard FileManager.default.fileExists(atPath: storageURL.path) else {
            return Self.seededProfiles
        }
        do {
            let data = try Data(contentsOf: storageURL)
            let profiles = try decoder.decode([CustomEqualizerProfile].self, from: data)
            return profiles.isEmpty ? Self.seededProfiles : profiles
        } catch {
            return Self.seededProfiles
        }
    }

    @discardableResult
    public func saveProfile(_ profile: CustomEqualizerProfile) throws -> [CustomEqualizerProfile] {
        var current = loadProfiles()
        if let idx = current.firstIndex(where: { $0.id == profile.id }) {
            current[idx] = profile
        } else {
            current.insert(profile, at: 0)
        }
        try persist(current)
        return current
    }

    @discardableResult
    public func deleteProfile(id: UUID) throws -> [CustomEqualizerProfile] {
        var current = loadProfiles()
        current.removeAll { $0.id == id }
        try persist(current)
        return current
    }

    private func persist(_ profiles: [CustomEqualizerProfile]) throws {
        let dir = storageURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try encoder.encode(profiles)
        try data.write(to: storageURL, options: .atomic)
    }

    public static let seededProfiles: [CustomEqualizerProfile] = [
        CustomEqualizerProfile(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Natural Studio",
            gainsDb: [2, 3, 1, -1, -2, -1, 1, 2, 1, 0],
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        ),
        CustomEqualizerProfile(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
            name: "Late Night Acoustic",
            gainsDb: [0, 1, 1, 0, 0, -1, -2, -2, -1, 0],
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
    ]
}

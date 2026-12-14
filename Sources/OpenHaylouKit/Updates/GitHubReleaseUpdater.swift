// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import CryptoKit
import Foundation

/// Parsed semantic version supporting optional `v` prefix and pre-release tags.
public struct SemanticVersion: Comparable, Sendable, Equatable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let preRelease: String?

    public init(major: Int, minor: Int, patch: Int, preRelease: String? = nil) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.preRelease = preRelease?.isEmpty == true ? nil : preRelease
    }

    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        // Strip build metadata (+...)
        if let plusIdx = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plusIdx])
        }

        let preReleasePart: String?
        let corePart: String
        if let dashIdx = trimmed.firstIndex(of: "-") {
            corePart = String(trimmed[..<dashIdx])
            let pre = String(trimmed[trimmed.index(after: dashIdx)...])
            preReleasePart = pre.isEmpty ? nil : pre
        } else {
            corePart = trimmed
            preReleasePart = nil
        }

        let segments = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(segments.count),
              let maj = Int(segments[0]), maj >= 0,
              let min = Int(segments[1]), min >= 0 else {
            return nil
        }
        let pat: Int
        if segments.count == 3 {
            guard let p = Int(segments[2]), p >= 0 else { return nil }
            pat = p
        } else {
            pat = 0
        }
        self.init(major: maj, minor: min, patch: pat, preRelease: preReleasePart)
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.preRelease, rhs.preRelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (let l?, let r?):
            return l.localizedStandardCompare(r) == .orderedAscending
        }
    }
}

/// Configurable background update check frequency persisted in `UserDefaults`.
public enum UpdateCheckInterval: String, CaseIterable, Identifiable, Sendable {
    case onLaunch = "On Launch"
    case daily = "Daily"
    case weekly = "Weekly"
    case manualOnly = "Manual Only"
    case off = "Off"

    public var id: String { rawValue }

    public var allowsAutomaticCheck: Bool {
        switch self {
        case .onLaunch, .daily, .weekly:
            return true
        case .manualOnly, .off:
            return false
        }
    }

    public var minimumIntervalSeconds: TimeInterval? {
        switch self {
        case .onLaunch: return nil
        case .daily: return 24 * 60 * 60
        case .weekly: return 7 * 24 * 60 * 60
        case .manualOnly, .off: return nil
        }
    }
}

public struct GitHubReleaseAsset: Sendable, Equatable, Codable {
    public let name: String
    public let browserDownloadURL: URL
    public let size: Int

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }

    public init(name: String, browserDownloadURL: URL, size: Int = 0) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
    }
}

public struct GitHubReleaseInfo: Sendable, Equatable, Codable {
    public let tagName: String
    public let name: String
    public let body: String
    public let htmlURL: URL
    public let prerelease: Bool
    public let draft: Bool
    public let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case prerelease
        case draft
        case assets
    }

    public init(
        tagName: String,
        name: String,
        body: String,
        htmlURL: URL,
        prerelease: Bool = false,
        draft: Bool = false,
        assets: [GitHubReleaseAsset] = []
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.prerelease = prerelease
        self.draft = draft
        self.assets = assets
    }

    public var semanticVersion: SemanticVersion? {
        SemanticVersion(parsing: tagName)
    }

    public func firmwareAsset(forBoardSlug boardSlug: String?) -> GitHubReleaseAsset? {
        guard let slug = boardSlug?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !slug.isEmpty else {
            return nil
        }
        let prefix = "phon-\(slug)-"
        return assets.first {
            let lower = $0.name.lowercased()
            return lower.hasPrefix(prefix) && lower.hasSuffix(".phonota")
        }
    }

    public var sha256SumsAsset: GitHubReleaseAsset? {
        assets.first { $0.name.caseInsensitiveCompare("SHA256SUMS.txt") == .orderedSame }
    }
}

public struct AvailableUpdatesSummary: Sendable, Equatable {
    public let appRelease: GitHubReleaseInfo?
    public let firmwareRelease: GitHubReleaseInfo?
    public let firmwareBoardSlug: String?
    public let currentAppVersion: String
    public let currentFirmwareVersion: String?
    public let checkedAt: Date

    public var hasAppUpdate: Bool { appRelease != nil }
    public var hasFirmwareUpdate: Bool { firmwareRelease != nil }
    public var hasAnyUpdate: Bool { hasAppUpdate || hasFirmwareUpdate }

    public var skippedKeyPair: (appTag: String?, firmwareTag: String?) {
        (appRelease?.tagName, firmwareRelease?.tagName)
    }

    public init(
        appRelease: GitHubReleaseInfo? = nil,
        firmwareRelease: GitHubReleaseInfo? = nil,
        firmwareBoardSlug: String? = nil,
        currentAppVersion: String,
        currentFirmwareVersion: String? = nil,
        checkedAt: Date = Date()
    ) {
        self.appRelease = appRelease
        self.firmwareRelease = firmwareRelease
        self.firmwareBoardSlug = firmwareBoardSlug
        self.currentAppVersion = currentAppVersion
        self.currentFirmwareVersion = currentFirmwareVersion
        self.checkedAt = checkedAt
    }
}

public enum GitHubUpdaterError: LocalizedError, Sendable, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case missingFirmwareAsset
    case missingSha256Sums
    case missingAssetChecksum(String)
    case checksumMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Couldn't read update information from GitHub."
        case .httpStatus(let code):
            return "Update server returned status \(code)."
        case .missingFirmwareAsset:
            return "This firmware release doesn't contain a .phonota package."
        case .missingSha256Sums:
            return "Update aborted: release is missing SHA256SUMS.txt verification."
        case .missingAssetChecksum(let filename):
            return "Update aborted: SHA256SUMS.txt has no checksum entry for \(filename)."
        case .checksumMismatch:
            return "Update aborted: downloaded firmware failed SHA-256 integrity verification."
        }
    }
}

/// Resolves the `phon-fw` release asset board slug for a connected Phon device, returning `nil` for unknown or stock devices.
public func resolvePhonOtaBoardSlug(modelId: UInt16? = nil, modelName: String? = nil) -> String? {
    GitHubReleaseUpdater.resolvePhonOtaBoardSlug(modelId: modelId, modelName: modelName)
}

/// Checks GitHub Releases for `openhaylou-ios` and `phon-fw`, enforcing strict `SHA256SUMS.txt` verification
/// before any `.phonota` package is accepted for BLE OTA.
public final class GitHubReleaseUpdater: @unchecked Sendable {
    public static func resolvePhonOtaBoardSlug(modelId: UInt16? = nil, modelName: String? = nil) -> String? {
        if let rawName = modelName?.trimmingCharacters(in: .whitespacesAndNewlines), !rawName.isEmpty {
            let normalized = rawName
                .lowercased()
                .split { $0.isWhitespace || $0 == "-" || $0 == "_" }
                .joined(separator: "-")
            if normalized == "generic-br28"
                || normalized == "phon-generic-br28"
                || normalized == "phon-br28"
                || normalized == "phon-br28-le" {
                return "generic-br28"
            }
            if normalized == "s40"
                || normalized == "haylou-s40"
                || normalized == "phon-s40"
                || normalized == "phon-s40-le"
                || normalized == "s40-anc" {
                return "s40"
            }
        }
        if modelId == 18 {
            return "s40"
        }
        return nil
    }
    public static let firmwareLatestReleaseURL = URL(string: "https://api.github.com/repos/TheBakerCat/phon-fw/releases/latest")!
    public static let appLatestReleaseURL = URL(string: "https://api.github.com/repos/TheBakerCat/openhaylou-ios/releases/latest")!

    public enum DefaultsKey {
        public static let checkInterval = "openhaylou.updateCheckInterval"
        public static let lastCheckDate = "openhaylou.lastUpdateCheckDate"
        public static let skippedAppTag = "openhaylou.skippedAppTag"
        public static let skippedFirmwareTag = "openhaylou.skippedFirmwareTag"
    }

    private let session: URLSession
    private let userDefaults: UserDefaults
    private let lock = NSLock()
    private var hasCheckedThisLaunch = false

    public init(session: URLSession = .shared, userDefaults: UserDefaults = .standard) {
        self.session = session
        self.userDefaults = userDefaults
    }

    public var checkInterval: UpdateCheckInterval {
        get {
            guard let raw = userDefaults.string(forKey: DefaultsKey.checkInterval),
                  let parsed = UpdateCheckInterval(rawValue: raw) else {
                return .daily
            }
            return parsed
        }
        set {
            userDefaults.set(newValue.rawValue, forKey: DefaultsKey.checkInterval)
        }
    }

    public var lastCheckDate: Date? {
        userDefaults.object(forKey: DefaultsKey.lastCheckDate) as? Date
    }

    public var skippedAppTag: String? {
        userDefaults.string(forKey: DefaultsKey.skippedAppTag)
    }

    public var skippedFirmwareTag: String? {
        userDefaults.string(forKey: DefaultsKey.skippedFirmwareTag)
    }

    public func markSkipped(appTag: String?, firmwareTag: String?) {
        if let appTag {
            userDefaults.set(appTag, forKey: DefaultsKey.skippedAppTag)
        }
        if let firmwareTag {
            userDefaults.set(firmwareTag, forKey: DefaultsKey.skippedFirmwareTag)
        }
    }

    public func clearSkippedTags() {
        userDefaults.removeObject(forKey: DefaultsKey.skippedAppTag)
        userDefaults.removeObject(forKey: DefaultsKey.skippedFirmwareTag)
    }

    public func isUpdateSkipped(_ summary: AvailableUpdatesSummary) -> Bool {
        let appUnskipped: Bool
        if let appTag = summary.appRelease?.tagName {
            appUnskipped = (skippedAppTag != appTag)
        } else {
            appUnskipped = false
        }
        let fwUnskipped: Bool
        if let fwTag = summary.firmwareRelease?.tagName {
            fwUnskipped = (skippedFirmwareTag != fwTag)
        } else {
            fwUnskipped = false
        }
        return !appUnskipped && !fwUnskipped
    }

    public func shouldRunAutomaticCheck(now: Date = Date()) -> Bool {
        let interval = checkInterval
        guard interval.allowsAutomaticCheck else { return false }

        switch interval {
        case .onLaunch:
            return lock.withLock { !hasCheckedThisLaunch }
        case .daily, .weekly:
            guard let minSec = interval.minimumIntervalSeconds else { return false }
            guard let last = lastCheckDate else { return true }
            return now.timeIntervalSince(last) >= minSec
        case .manualOnly, .off:
            return false
        }
    }

    public func checkForUpdates(
        currentAppVersion: String,
        isPhonConnected: Bool,
        boardSlug: String? = nil,
        currentFirmwareBuildInfo: PhonBuildInfo?,
        currentFirmwareVersionString: String?,
        manual: Bool,
        now: Date = Date()
    ) async throws -> AvailableUpdatesSummary? {
        if !manual && !shouldRunAutomaticCheck(now: now) {
            return nil
        }
        lock.withLock { hasCheckedThisLaunch = true }

        let normalizedSlug = boardSlug?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let effectiveBoardSlug = (normalizedSlug?.isEmpty == false) ? normalizedSlug : nil

        async let appReleaseTask = fetchLatestReleaseIfPresent(from: Self.appLatestReleaseURL)
        async let fwReleaseTask: GitHubReleaseInfo? = (isPhonConnected && effectiveBoardSlug != nil)
            ? fetchLatestReleaseIfPresent(from: Self.firmwareLatestReleaseURL)
            : nil

        let latestApp = try await appReleaseTask
        let latestFw = try await fwReleaseTask
        userDefaults.set(now, forKey: DefaultsKey.lastCheckDate)

        let eligibleApp: GitHubReleaseInfo?
        if let latestApp,
           !latestApp.draft,
           !latestApp.prerelease,
           Self.isRelease(latestApp, newerThanVersionString: currentAppVersion) {
            eligibleApp = latestApp
        } else {
            eligibleApp = nil
        }

        let eligibleFw: GitHubReleaseInfo?
        if isPhonConnected,
           let effectiveBoardSlug,
           let latestFw,
           !latestFw.draft,
           !latestFw.prerelease,
           latestFw.firmwareAsset(forBoardSlug: effectiveBoardSlug) != nil,
           latestFw.sha256SumsAsset != nil,
           Self.isFirmwareRelease(
               latestFw,
               newerThanBuildInfo: currentFirmwareBuildInfo,
               fallbackVersionString: currentFirmwareVersionString
           ) {
            eligibleFw = latestFw
        } else {
            eligibleFw = nil
        }

        let fwLabel: String?
        if let bi = currentFirmwareBuildInfo {
            fwLabel = bi.isRelease ? "v\(bi.versionString)" : bi.versionString
        } else {
            fwLabel = currentFirmwareVersionString
        }

        return AvailableUpdatesSummary(
            appRelease: eligibleApp,
            firmwareRelease: eligibleFw,
            firmwareBoardSlug: eligibleFw != nil ? effectiveBoardSlug : nil,
            currentAppVersion: currentAppVersion,
            currentFirmwareVersion: fwLabel,
            checkedAt: now
        )
    }

    /// Downloads both `SHA256SUMS.txt` and the board-matched `.phonota` asset, verifying `SHA256.hash(data:)`
    /// strictly before returning the firmware bytes for BLE OTA.
    public func downloadAndVerifyFirmware(
        from release: GitHubReleaseInfo,
        boardSlug: String?
    ) async throws -> (fileName: String, data: Data, sha256Hex: String) {
        guard let fwAsset = release.firmwareAsset(forBoardSlug: boardSlug) else {
            throw GitHubUpdaterError.missingFirmwareAsset
        }
        guard let sumsAsset = release.sha256SumsAsset else {
            throw GitHubUpdaterError.missingSha256Sums
        }

        let sumsData = try await downloadData(from: sumsAsset.browserDownloadURL)
        let sumsText = String(decoding: sumsData, as: UTF8.self)
        guard let expectedHash = Self.parseSha256(forAssetNamed: fwAsset.name, inSha256Sums: sumsText) else {
            throw GitHubUpdaterError.missingAssetChecksum(fwAsset.name)
        }

        let firmwareData = try await downloadData(from: fwAsset.browserDownloadURL)
        let actualHash = Self.sha256Hex(for: firmwareData)
        guard actualHash == expectedHash else {
            throw GitHubUpdaterError.checksumMismatch(expected: expectedHash, actual: actualHash)
        }

        return (fwAsset.name, firmwareData, actualHash)
    }

    public static func sha256Hex(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Parses standard `sha256sum` output (`<64-hex>  <filename>` or `<64-hex> *<filename>`).
    public static func parseSha256(forAssetNamed assetName: String, inSha256Sums content: String) -> String? {
        let targetBase = URL(fileURLWithPath: assetName).lastPathComponent
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let hash = String(parts[0]).lowercased()
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
            var filePart = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if filePart.hasPrefix("*") {
                filePart.removeFirst()
            }
            let entryBase = URL(fileURLWithPath: filePart).lastPathComponent
            if filePart == assetName || entryBase == targetBase {
                return hash
            }
        }
        return nil
    }

    public static func isRelease(_ release: GitHubReleaseInfo, newerThanVersionString current: String) -> Bool {
        guard let remote = release.semanticVersion,
              let local = SemanticVersion(parsing: current) else {
            return false
        }
        return remote > local
    }

    public static func isFirmwareRelease(
        _ release: GitHubReleaseInfo,
        newerThanBuildInfo buildInfo: PhonBuildInfo?,
        fallbackVersionString: String?
    ) -> Bool {
        guard let remote = release.semanticVersion else { return false }
        if let buildInfo {
            if let parsed = SemanticVersion(parsing: buildInfo.versionString), buildInfo.isRelease {
                return remote > parsed
            }
            let currentTuple = SemanticVersion(
                major: Int(buildInfo.major),
                minor: Int(buildInfo.minor),
                patch: Int(buildInfo.patch),
                preRelease: buildInfo.isRelease ? nil : "dev"
            )
            return remote > currentTuple
        }
        if let fallbackVersionString, let local = SemanticVersion(parsing: fallbackVersionString) {
            return remote > local
        }
        return false
    }

    private func fetchLatestReleaseIfPresent(from url: URL) async throws -> GitHubReleaseInfo? {
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("OpenHaylou-iOS", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubUpdaterError.invalidResponse
        }
        if http.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GitHubUpdaterError.httpStatus(http.statusCode)
        }
        return try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
    }

    private func downloadData(from url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        req.setValue("OpenHaylou-iOS", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 60

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubUpdaterError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GitHubUpdaterError.httpStatus(http.statusCode)
        }
        return data
    }
}

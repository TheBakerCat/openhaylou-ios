// Copyright (c) 2026 Oleg Mishlanov
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// Enforces strict Zero-PII redaction for Bluetooth hardware addresses and identifiers.
/// Any MAC-like 6-octet sequence or JieLi partial MAC is normalized to `XX:XX:XX:XX:XX:XX`.
public enum PiiRedactor: Sendable {
    public static let redactedMac = "XX:XX:XX:XX:XX:XX"

    /// Redacts any colon- or hyphen-delimited 6-byte hexadecimal MAC address in arbitrary text.
    public static func redact(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        // Match full 6-octet MAC addresses (colon or hyphen separated)
        let macPattern = #"(?i)\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b"#
        var output = input.replacingOccurrences(
            of: macPattern,
            with: redactedMac,
            options: .regularExpression
        )
        // Also catch partially masked MAC forms like XX:XX:XX:XX:1A:2B
        let partialPattern = #"(?i)\b(?:xx[:-]){2,5}[0-9a-f]{2}(?:[:-][0-9a-fxx]{2})*\b"#
        output = output.replacingOccurrences(
            of: partialPattern,
            with: redactedMac,
            options: .regularExpression
        )
        return output
    }

    /// Formats raw 6-byte peer address bytes strictly as redacted placeholder `XX:XX:XX:XX:XX:XX`.
    public static func redactedAddressLabel(slotIndex: Int? = nil) -> String {
        if let slotIndex {
            return "\(redactedMac) (Slot \(slotIndex + 1))"
        }
        return redactedMac
    }
}

import Foundation

public enum Formatters {
    public static func formatSpeed(bps: Double?) -> String {
        guard let bps = bps, bps >= 0 else { return "--" }
        if bps >= 1_000_000_000 {
            return String(format: "%.2f Gbps", bps / 1_000_000_000)
        } else if bps >= 1_000_000 {
            return String(format: "%.2f Mbps", bps / 1_000_000)
        } else if bps >= 1_000 {
            return String(format: "%.1f Kbps", bps / 1_000)
        } else {
            return String(format: "%.0f bps", bps)
        }
    }

    public static func formatSpeedParts(bps: Double?) -> (value: String, unit: String) {
        guard let bps = bps, bps >= 0 else { return ("--", "") }
        if bps >= 1_000_000_000 {
            return (String(format: "%.2f", bps / 1_000_000_000), "Gbps")
        } else if bps >= 1_000_000 {
            return (String(format: "%.2f", bps / 1_000_000), "Mbps")
        } else if bps >= 1_000 {
            return (String(format: "%.1f", bps / 1_000), "Kbps")
        } else {
            return (String(format: "%.0f", bps), "bps")
        }
    }

    public static func formatBytes(_ bytes: Int64?) -> String {
        guard let bytes = bytes, bytes >= 0 else { return "--" }
        let d = Double(bytes)
        if d >= 1_073_741_824 * 1024 {
            return String(format: "%.2f TB", d / (1_073_741_824 * 1024))
        } else if d >= 1_073_741_824 {
            return String(format: "%.2f GB", d / 1_073_741_824)
        } else if d >= 1_048_576 {
            return String(format: "%.2f MB", d / 1_048_576)
        } else if d >= 1024 {
            return String(format: "%.1f KB", d / 1024)
        } else {
            return "\(bytes) B"
        }
    }

    public static func formatDuration(seconds: Int64?) -> String {
        guard let seconds = seconds, seconds > 0 else { return "--" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%dh %02dm %02ds", hours, minutes, secs)
        } else if minutes > 0 {
            return String(format: "%02dm %02ds", minutes, secs)
        } else {
            return String(format: "%02ds", secs)
        }
    }

    /// Returns a trimmed value or `fallback` when the telemetry field is nil or whitespace-only.
    public static func displayText(_ value: String?, fallback: String = "--") -> String {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return fallback
        }
        return trimmed
    }

    /// Returns the radio/network type label without fabricating a default generation like "4G" or "LTE".
    public static func networkTypeLabel(_ value: String?, fallback: String = "--") -> String {
        displayText(value, fallback: fallback)
    }

    /// Builds a Turkish window label for sparklines and MIN/AVG/MAX summaries over recent successful samples.
    public static func sampleWindowLabel(count: Int, maxSamples: Int = 50) -> String {
        let clampedCount = max(0, min(count, maxSamples))
        guard clampedCount > 0 else {
            return "Son \(maxSamples) örnek"
        }
        return "Son \(maxSamples) örnek (\(clampedCount)/\(maxSamples))"
    }

    /// Builds the menu bar status label without inventing a default radio type when missing.
    public static func menuBarStatusLabel(networkType: String?, sinr: Double?, cellId: String?) -> String {
        let net = networkTypeLabel(networkType, fallback: "--")
        let snr = sinr.map { String(format: "%.1f dB", $0) } ?? "-- dB"
        let cid = displayText(cellId, fallback: "--")
        return "🌐 \(net)   ⚡ \(snr)   📍 CID \(cid)"
    }
}

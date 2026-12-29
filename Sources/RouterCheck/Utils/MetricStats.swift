import Foundation

/// Aggregated summary over a series of telemetry samples.
public struct MetricSummary: Equatable, Sendable {
    public let min: Double
    public let avg: Double
    public let max: Double

    public init(min: Double, avg: Double, max: Double) {
        self.min = min
        self.avg = avg
        self.max = max
    }
}

/// Shared pure metric and history calculations used across dashboard cards and popover views.
public enum MetricStats {
    /// Computes min/avg/max for a non-empty sample series, or `nil` when empty.
    public static func summary(for samples: [Double]) -> MetricSummary? {
        guard let first = samples.first else { return nil }
        var minValue = first
        var maxValue = first
        var sum = 0.0
        for sample in samples {
            if sample < minValue { minValue = sample }
            if sample > maxValue { maxValue = sample }
            sum += sample
        }
        return MetricSummary(min: minValue, avg: sum / Double(samples.count), max: maxValue)
    }

    /// Maps RSRP dBm (-120...-60) onto a clamped 0...1 gauge percentage.
    public static func rsrpPercentage(for rsrp: Int?) -> Double {
        guard let rsrp else { return 0 }
        return max(0, min(1, Double(rsrp + 120) / 60.0))
    }

    /// Maps SINR dB (0...20) onto a clamped 0...1 gauge percentage.
    public static func sinrPercentage(for sinr: Double?) -> Double {
        guard let sinr else { return 0 }
        return max(0, min(1, sinr / 20.0))
    }

    /// Maps current throughput (bps) onto a clamped 0...1 gauge percentage relative to peak history or `floorPeak`.
    public static func speedPercentage(for speedBps: Double?, history: [Double], floorPeak: Double) -> Double {
        guard let speed = speedBps, speed > 0 else { return 0 }
        let peak = max(history.max() ?? 0, floorPeak)
        guard peak > 0 else { return 0 }
        return min(1.0, speed / peak)
    }
}

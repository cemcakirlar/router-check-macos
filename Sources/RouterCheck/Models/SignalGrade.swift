import Foundation

/// Pure domain classification for cellular signal strength (RSRP) and quality (SINR).
public enum SignalGrade: String, Sendable {
    case excellent = "Excellent"
    case good = "Good"
    case fair = "Fair"
    case poor = "Poor"
    case unknown = "--"

    public static func forRsrp(_ value: Int?) -> SignalGrade {
        guard let v = value else { return .unknown }
        if v >= -80 { return .excellent }
        if v >= -90 { return .good }
        if v >= -105 { return .fair }
        return .poor
    }

    public static func forSinr(_ value: Double?) -> SignalGrade {
        guard let v = value else { return .unknown }
        if v >= 15.0 { return .excellent }
        if v >= 10.0 { return .good }
        if v >= 5.0 { return .fair }
        return .poor
    }
}

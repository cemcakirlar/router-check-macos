import SwiftUI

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

    public var color: Color {
        switch self {
        case .excellent:
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(red: 0.18, green: 0.84, blue: 0.45, alpha: 1.0)
                    : NSColor(red: 0.09, green: 0.54, blue: 0.25, alpha: 1.0)
            })
        case .good:
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(red: 0.0, green: 0.78, blue: 0.99, alpha: 1.0)
                    : NSColor(red: 0.0, green: 0.44, blue: 0.68, alpha: 1.0)
            })
        case .fair:
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(red: 0.98, green: 0.75, blue: 0.18, alpha: 1.0)
                    : NSColor(red: 0.66, green: 0.42, blue: 0.0, alpha: 1.0)
            })
        case .poor:
            return Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(red: 0.96, green: 0.26, blue: 0.35, alpha: 1.0)
                    : NSColor(red: 0.76, green: 0.12, blue: 0.20, alpha: 1.0)
            })
        case .unknown:
            return Color.secondary
        }
    }
}

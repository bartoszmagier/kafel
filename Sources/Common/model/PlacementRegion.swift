import Foundation

public enum PlacementRegion: Equatable, Sendable, Codable, CustomStringConvertible {
    case named(NamedPlacementRegion)
    /// Fractions of the monitor's visible area, top-left origin
    case fraction(x: Double, y: Double, width: Double, height: Double)
    /// A window of a fixed size in points, pushed against the monitor edges that the region touches
    indirect case sized(PlacementRegion, width: Double, height: Double)

    public static func parse(_ raw: String) -> ResOrStr<PlacementRegion> {
        if let named = NamedPlacementRegion(rawValue: raw) {
            return .success(.named(named))
        }
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else {
            return .failure("Can't parse region '\(raw)'.\nPossible values: \(NamedPlacementRegion.unionLiteral) or <x>,<y>,<width>,<height>")
        }
        let numbers = parts.compactMap(parseFraction)
        guard numbers.count == 4 else {
            return .failure("Can't parse region '\(raw)'. Each of <x>,<y>,<width>,<height> must be a percentage (25%) or a fraction (0.25)")
        }
        let (x, y, width, height) = (numbers[0], numbers[1], numbers[2], numbers[3])
        let epsilon = 0.0001
        guard width > 0, height > 0, x >= 0, y >= 0, x + width <= 1 + epsilon, y + height <= 1 + epsilon else {
            return .failure("Region '\(raw)' doesn't fit on the monitor. Width and height must be positive and x+width, y+height must not exceed 100%")
        }
        return .success(.fraction(x: x, y: y, width: width, height: height))
    }

    /// nil means the region keeps the window's size (center)
    public var fractions: (x: Double, y: Double, width: Double, height: Double)? {
        switch self {
            case .fraction(let x, let y, let width, let height): (x, y, width, height)
            case .named(let named): named.fractions
            case .sized: nil
        }
    }

    public var description: String {
        switch self {
            case .named(let named): named.rawValue
            case .fraction(let x, let y, let width, let height):
                [x, y, width, height].map(formatAsPercent).joined(separator: ",")
            case .sized(let region, let width, let height):
                "\(region) (\(PlacementSize(width: width, height: height)))"
        }
    }
}

public struct PlacementSize: Equatable, Sendable, CustomStringConvertible {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public static func parse(_ raw: String) -> ResOrStr<PlacementSize> {
        let parts = raw.lowercased().split(separator: "x", omittingEmptySubsequences: false).compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else {
            return .failure("Can't parse size '\(raw)'. Use <width>x<height> in points, e.g. 363x363")
        }
        return .success(PlacementSize(width: parts[0], height: parts[1]))
    }

    public var description: String {
        [width, height].map { $0 == $0.rounded() ? String(Int($0)) : String($0) }.joined(separator: "x")
    }
}

public enum NamedPlacementRegion: String, CaseIterable, Equatable, Sendable, Codable {
    case leftHalf = "left-half", rightHalf = "right-half", topHalf = "top-half", bottomHalf = "bottom-half"
    case leftThird = "left-third", centerThird = "center-third", rightThird = "right-third"
    case leftTwoThirds = "left-two-thirds", rightTwoThirds = "right-two-thirds"
    case topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"
    case maximize, center

    var fractions: (x: Double, y: Double, width: Double, height: Double)? {
        switch self {
            case .leftHalf: (0, 0, 1.0 / 2, 1)
            case .rightHalf: (1.0 / 2, 0, 1.0 / 2, 1)
            case .topHalf: (0, 0, 1, 1.0 / 2)
            case .bottomHalf: (0, 1.0 / 2, 1, 1.0 / 2)
            case .leftThird: (0, 0, 1.0 / 3, 1)
            case .centerThird: (1.0 / 3, 0, 1.0 / 3, 1)
            case .rightThird: (2.0 / 3, 0, 1.0 / 3, 1)
            case .leftTwoThirds: (0, 0, 2.0 / 3, 1)
            case .rightTwoThirds: (1.0 / 3, 0, 2.0 / 3, 1)
            case .topLeft: (0, 0, 1.0 / 2, 1.0 / 2)
            case .topRight: (1.0 / 2, 0, 1.0 / 2, 1.0 / 2)
            case .bottomLeft: (0, 1.0 / 2, 1.0 / 2, 1.0 / 2)
            case .bottomRight: (1.0 / 2, 1.0 / 2, 1.0 / 2, 1.0 / 2)
            case .maximize: (0, 0, 1, 1)
            case .center: nil
        }
    }
}

public func parseFraction(_ raw: String) -> Double? {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.hasSuffix("%") {
        return Double(trimmed.dropLast()).map { $0 / 100 }
    }
    return Double(trimmed)
}

public func formatAsPercent(_ fraction: Double) -> String {
    let percent = (fraction * 100 * 100).rounded() / 100
    return (percent == percent.rounded() ? String(Int(percent)) : String(percent)) + "%"
}

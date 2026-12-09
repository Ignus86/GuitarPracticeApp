/// Exact rational number, used for musical positions and durations (in whole notes),
/// so that tuplets and dotted notes never accumulate floating-point error.
///
/// Values coming from files are range-checked by importers (see `Duration`, `TimeSignature`),
/// so musical arithmetic stays far from `Int` overflow.
public struct Fraction: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let numerator: Int
    public let denominator: Int

    public init(_ numerator: Int, _ denominator: Int = 1) {
        precondition(denominator != 0, "Fraction denominator must not be zero")
        let sign = denominator < 0 ? -1 : 1
        let divisor = Fraction.gcd(abs(numerator), abs(denominator))
        self.numerator = sign * numerator / max(divisor, 1)
        self.denominator = sign * denominator / max(divisor, 1)
    }

    public static let zero = Fraction(0)
    public static let one = Fraction(1)

    public var doubleValue: Double { Double(numerator) / Double(denominator) }
    public var description: String { denominator == 1 ? "\(numerator)" : "\(numerator)/\(denominator)" }

    // Arithmetic never traps: if an exact result would overflow `Int` (only possible with absurd
    // tuplet combinations from a corrupt file), it falls back to a close approximation.

    public static func + (lhs: Fraction, rhs: Fraction) -> Fraction {
        exact(lhs, rhs, { $0 + $1 }) {
            let (a, o1) = lhs.numerator.multipliedReportingOverflow(by: rhs.denominator)
            let (b, o2) = rhs.numerator.multipliedReportingOverflow(by: lhs.denominator)
            let (n, o3) = a.addingReportingOverflow(b)
            let (d, o4) = lhs.denominator.multipliedReportingOverflow(by: rhs.denominator)
            return o1 || o2 || o3 || o4 ? nil : (n, d)
        }
    }

    public static func - (lhs: Fraction, rhs: Fraction) -> Fraction {
        lhs + Fraction(-rhs.numerator, rhs.denominator)
    }

    public static func * (lhs: Fraction, rhs: Fraction) -> Fraction {
        exact(lhs, rhs, { $0 * $1 }) {
            // Cross-cancel first to keep numbers small.
            let g1 = max(gcd(abs(lhs.numerator), rhs.denominator), 1)
            let g2 = max(gcd(abs(rhs.numerator), lhs.denominator), 1)
            let (n, o1) = (lhs.numerator / g1).multipliedReportingOverflow(by: rhs.numerator / g2)
            let (d, o2) = (lhs.denominator / g2).multipliedReportingOverflow(by: rhs.denominator / g1)
            return o1 || o2 ? nil : (n, d)
        }
    }

    public static func / (lhs: Fraction, rhs: Fraction) -> Fraction {
        precondition(rhs.numerator != 0, "Division by zero fraction")
        return lhs * Fraction(rhs.denominator, rhs.numerator)
    }

    public static func += (lhs: inout Fraction, rhs: Fraction) { lhs = lhs + rhs }

    public static func < (lhs: Fraction, rhs: Fraction) -> Bool {
        let (a, o1) = lhs.numerator.multipliedReportingOverflow(by: rhs.denominator)
        let (b, o2) = rhs.numerator.multipliedReportingOverflow(by: lhs.denominator)
        return o1 || o2 ? lhs.doubleValue < rhs.doubleValue : a < b
    }

    /// Closest fraction with denominator 2^20 (sub-microsecond at any musical tempo).
    public static func approximating(_ value: Double) -> Fraction {
        let scale = 1 << 20
        let clamped = min(max(value, -Double(1 << 40)), Double(1 << 40))
        return Fraction(Int((clamped * Double(scale)).rounded()), scale)
    }

    private static func exact(_ lhs: Fraction, _ rhs: Fraction, _ approx: (Double, Double) -> Double,
                              _ compute: () -> (Int, Int)?) -> Fraction {
        if let (n, d) = compute(), d != 0 { return Fraction(n, d) }
        return approximating(approx(lhs.doubleValue, rhs.doubleValue))
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }
}

extension Fraction: Codable {
    private enum CodingKeys: String, CodingKey { case numerator, denominator }

    /// Validates stored data instead of trusting it: a damaged file must not crash the app.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let numerator = try c.decode(Int.self, forKey: .numerator)
        let denominator = try c.decode(Int.self, forKey: .denominator)
        let limit = 1 << 40
        guard denominator != 0, abs(denominator) < limit, abs(numerator) < limit else {
            throw DecodingError.dataCorruptedError(forKey: .denominator, in: c, debugDescription: "invalid fraction \(numerator)/\(denominator)")
        }
        self.init(numerator, denominator)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(numerator, forKey: .numerator)
        try c.encode(denominator, forKey: .denominator)
    }
}

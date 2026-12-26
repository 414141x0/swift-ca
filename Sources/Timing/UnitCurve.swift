// Timing/UnitCurve.swift
// How far along something is, as a function of how much time has gone by.

/// A cubic Bézier curve from (0, 0) to (1, 1): time goes in, progress comes out.
public struct UnitCurve: Hashable, BitwiseCopyable, Sendable {
    /// The two points that pull at the curve.
    public var startControlPoint: SIMD2<Double>, endControlPoint: SIMD2<Double>

    @inlinable public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        startControlPoint = SIMD2(min(max(x1, 0), 1), y1); endControlPoint = SIMD2(min(max(x2, 0), 1), y2)
    }
    public static let linear = UnitCurve(0, 0, 1, 1), easeIn = UnitCurve(0.42, 0, 1, 1), easeOut = UnitCurve(0, 0, 0.58, 1)
    public static let easeInOut = UnitCurve(0.42, 0, 0.58, 1)
    /// Starts quickly and ends slowly: what a layer does by itself.
    public static let standard = UnitCurve(0.25, 0.1, 0.25, 1)

    /// The curve as polynomials: the factors of t, t² and t³, for time and for progress.
    @inline(__always) private var factors: (SIMD2<Double>, SIMD2<Double>, SIMD2<Double>) {
        let a = 3 * startControlPoint, b = 3 * (endControlPoint - startControlPoint) - a
        return (a, b, 1 - a - b)
    }
    /// Where on the curve a time is.
    private func parameter(_ x: Double) -> Double {
        let (a, b, c) = factors
        var t = x, low = 0.0, high = 1.0
        // Newton's method, and halves where it would leave the curve.
        for _ in 0..<24 {
            let d = ((c.x * t + b.x) * t + a.x) * t - x
            if d.magnitude < 1e-9 { break }
            if d > 0 { high = t } else { low = t }
            let slope = (3 * c.x * t + 2 * b.x) * t + a.x, next = t - d / slope
            t = slope.magnitude > 1e-9 && next > low && next < high ? next : (low + high) / 2
        }
        return t
    }
    /// - Parameter x: How much of the time has gone by, from 0 to 1.
    public func value(at x: Double) -> Double {
        if startControlPoint.x == startControlPoint.y && endControlPoint.x == endControlPoint.y { return min(max(x, 0), 1) }
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let (a, b, c) = factors, t = parameter(x)
        return ((c.y * t + b.y) * t + a.y) * t
    }
    /// How fast it goes at a time, where 1 is as fast as on a straight line.
    public func velocity(at x: Double) -> Double {
        let (a, b, c) = factors, t = parameter(min(max(x, 0), 1)), v = (3 * c * t + 2 * b) * t + a
        return v.x.magnitude > 1e-9 ? v.y / v.x : v.y > 0 ? .infinity : 0
    }
}

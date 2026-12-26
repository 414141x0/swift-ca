// Timing/Maths.swift
// The standard library has none of these in Embedded Swift.

package func exponential(_ x: Double) -> Double {
    if x < -700 { return 0 }
    let k = (x * 1.4426950408889634).rounded(), r = x - k * 0.6931471805599453
    var sum = 1.0, term = 1.0
    for i in 1...13 { term *= r / Double(i); sum += term }
    return Double(sign: .plus, exponent: Int(k), significand: sum)
}

package func logarithm(_ x: Double) -> Double {
    if x <= 0 { return -.infinity }
    var m = x.significand, e = Double(x.exponent)
    if m > 1.4142135623730951 { m /= 2; e += 1 }
    let z = (m - 1) / (m + 1), q = z * z
    var sum = 0.0, term = z
    for i in 0..<14 { sum += term / Double(2 * i + 1); term *= q }
    return 2 * sum + e * 0.6931471805599453
}

package func sineAndCosine(_ x: Double) -> (sine: Double, cosine: Double) {
    guard x.isFinite, x.magnitude < 1e15 else { return (0, 1) }
    let k = (x / (Double.pi / 2)).rounded(), r = x - k * (Double.pi / 2), q = r * r
    var s = r, c = 1.0, ts = r, tc = 1.0
    for i in 1...9 {
        let n = Double(2 * i)
        tc *= -q / (n * (n - 1)); c += tc
        ts *= -q / (n * (n + 1)); s += ts
    }
    switch Int(k) & 3 { case 0: return (s, c); case 1: return (c, -s); case 2: return (-s, -c); default: return (-c, s) }
}

/// The angle of a place, from -π to π.
package func angle(x: Double, y: Double) -> Double {
    let r = (x * x + y * y).squareRoot()
    if r == 0 { return 0 }
    let c = x / r, s = y / r, a = min(c.magnitude, s.magnitude) / max(c.magnitude, s.magnitude), q = a * a
    var g = a * (0.9998660 + q * (-0.3302995 + q * (0.1801410 + q * (-0.0851330 + q * 0.0208351))))
    if s.magnitude > c.magnitude { g = .pi / 2 - g }
    if c < 0 { g = .pi - g }
    if s < 0 { g = -g }
    // Each step of Newton's method triples the digits.
    for _ in 0..<2 { let (sg, cg) = sineAndCosine(g); g += s * cg - c * sg }
    return g
}

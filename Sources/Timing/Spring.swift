// Timing/Spring.swift
// Motion that goes on from any place at any speed.

/// A weight on a spring with friction.
///
/// Where it is at a time is computed, not simulated. So frames that are late or missing change nothing, and any thread can ask.
public struct Spring: Hashable, BitwiseCopyable, Sendable {
    public var mass: Double, stiffness: Double, damping: Double

    public init(mass: Double = 1, stiffness: Double, damping: Double) { self.mass = max(mass, 1e-9); self.stiffness = max(stiffness, 1e-9); self.damping = max(damping, 0) }
    /// - Parameters:
    ///   - duration: About how long it seems to take, in seconds.
    ///   - bounce: How much it swings: 0 is not at all, 1 is forever, and less than 0 is as in honey.
    public init(duration: Double = 0.5, bounce: Double = 0) {
        let w = 2 * Double.pi / max(duration, 1e-3), b = min(max(bounce, -0.99), 1)
        self.init(stiffness: w * w, damping: 2 * w * (b >= 0 ? 1 - b : 1 / (1 + b)))
    }
    public static let smooth = Spring(), snappy = Spring(bounce: 0.15), bouncy = Spring(bounce: 0.3)

    /// How often it would swing without friction, in radians a second, and how much of that friction takes: 1 is just enough to stop it.
    @inlinable public var frequency: Double { (stiffness / mass).squareRoot() }
    @inlinable public var dampingRatio: Double { damping / (2 * (stiffness * mass).squareRoot()) }
    /// About how long it seems to take, and how much it swings, as in ``init(duration:bounce:)``.
    @inlinable public var duration: Double { 2 * .pi / frequency }
    @inlinable public var bounce: Double { let z = dampingRatio; return z <= 1 ? 1 - z : 1 / z - 1 }

    /// How far it is from where it rests, and how fast it goes.
    /// - Parameters:
    ///   - distance: How far it is at the beginning.
    ///   - velocity: How fast it goes there, a second. Less than 0 is towards the rest, if the distance is more than 0.
    public func displacement(from distance: Double, velocity: Double = 0, time t: Double) -> (value: Double, velocity: Double) {
        if t <= 0 { return (distance, velocity) }
        let w = frequency, z = dampingRatio
        if (z - 1).magnitude < 1e-6 {
            let c = velocity + w * distance, e = exponential(-w * t)
            return ((distance + c * t) * e, (c - w * (distance + c * t)) * e)
        }
        if z < 1 {
            let f = w * (1 - z * z).squareRoot(), e = exponential(-z * w * t), b = (velocity + z * w * distance) / f, (s, c) = sineAndCosine(f * t)
            let now = e * (distance * c + b * s)
            return (now, e * f * (b * c - distance * s) - z * w * now)
        }
        // Two ways to creep back, one fast and one slow.
        let r = w * (z * z - 1).squareRoot(), slow = -z * w + r, fast = -z * w - r
        let b = (velocity - slow * distance) / (fast - slow), a = distance - b, p = a * exponential(slow * t), q = b * exponential(fast * t)
        return (p + q, p * slow + q * fast)
    }
    /// Where it is on its way from 0 to 1.
    public func value(initialVelocity: Double = 0, time: Double) -> Double { 1 - displacement(from: 1, velocity: -initialVelocity, time: time).value }

    /// After how long nobody sees any more that it moves: from then on, it stays within a thousandth of where it rests.
    public func settlingDuration(initialVelocity v: Double = 0, within limit: Double = 0.001) -> Double {
        let w = frequency, z = dampingRatio
        // How fast what is left of it gets less, and how much there is at the beginning.
        let rate = z > 1 ? z * w - w * (z * z - 1).squareRoot() : z * w
        if rate < 1e-9 { return .infinity }
        let most = z < 1 ? (1 + ((z * w - v) / (w * (1 - z * z).squareRoot())).squared).squareRoot() : 1 + (w - v).magnitude / w
        var t = max(logarithm(most / limit), 0) / rate
        // The formula for just enough friction has a factor t.
        if z >= 1 { for _ in 0..<4 { t = max(logarithm(most * (1 + w * t) / limit), 0) / rate } }
        return t
    }
}

extension Double { fileprivate var squared: Double { self * self } }

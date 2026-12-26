// CA/Timing.swift
// When something happens.

public import CG
public import Timing

nonisolated public struct CAMediaTimingFillMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// What an animation shows before it starts and after it has ended: nothing, its last value, its first value, or both.
    public static let removed = Self(rawValue: "removed"), forwards = Self(rawValue: "forwards"), backwards = Self(rawValue: "backwards"), both = Self(rawValue: "both")
}

/// Something that has a time of its own, within that of what it belongs to.
public protocol CAMediaTiming {
    var beginTime: Double { get set }
    var duration: Double { get set }
    var speed: Float { get set }
    var timeOffset: Double { get set }
    var repeatCount: Float { get set }
    var repeatDuration: Double { get set }
    var autoreverses: Bool { get set }
    var fillMode: CAMediaTimingFillMode { get set }
}

/// The values of `CAMediaTiming`.
nonisolated package struct Clock: Equatable, Sendable {
    package var begin = 0.0, duration = 0.0, speed = 1.0, offset = 0.0, count = 0.0, total = 0.0, reverses = false, fill = CAMediaTimingFillMode.removed
    package init() {}

    /// The own time, for one of what it belongs to.
    package func local(_ t: Double) -> Double { (t - begin) * speed + offset }
    /// How long it goes on, with all repetitions, in its own time.
    var active: Double { total > 0 ? total : duration * (reverses ? 2 : 1) * (count > 0 ? count : 1) }
    /// When it is over, in the time of what it belongs to.
    var end: Double { speed > 0 ? begin + (active - offset) / speed : speed < 0 ? begin - offset / speed : .infinity }

    /// How far along it is, and how often it has been there. `nil` if it has no effect at that time.
    func progress(at t: Double) -> (share: Double, turn: Double)? {
        var x = local(t)
        let active = active
        if x < 0 { if fill != .backwards && fill != .both { return nil }; x = 0 }
        if x >= active { if fill != .forwards && fill != .both { return nil }; x = active }
        if duration <= 0 { return (1, 0) }
        let cycle = duration * (reverses ? 2 : 1)
        var n = (x / cycle).rounded(.down), r = x - n * cycle
        if x == active && r < 1e-9 * cycle && n > 0 { n -= 1; r = cycle }
        let share = r / duration
        return (share > 1 ? max(2 - share, 0) : share, n)
    }
}

/// How the pace of an animation changes.
nonisolated public struct CAMediaTimingFunctionName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let linear = Self(rawValue: "linear"), easeIn = Self(rawValue: "easeIn"), easeOut = Self(rawValue: "easeOut")
    public static let easeInEaseOut = Self(rawValue: "easeInEaseOut"), `default` = Self(rawValue: "default")
}
nonisolated public final class CAMediaTimingFunction: Equatable, Sendable {
    public let curve: UnitCurve
    public init(_ curve: UnitCurve) { self.curve = curve }
    public convenience init(name: CAMediaTimingFunctionName) {
        self.init(name == .linear ? .linear : name == .easeIn ? .easeIn : name == .easeOut ? .easeOut : name == .easeInEaseOut ? .easeInOut : .standard)
    }
    public convenience init(controlPoints x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) { self.init(UnitCurve(Double(x1), Double(y1), Double(x2), Double(y2))) }
    /// One of the four points of the curve, from (0, 0) to (1, 1).
    public func controlPoint(at index: Int) -> CGPoint {
        index == 0 ? .zero : index == 1 ? CGPoint(x: curve.startControlPoint.x, y: curve.startControlPoint.y) : index == 2 ? CGPoint(x: curve.endControlPoint.x, y: curve.endControlPoint.y) : CGPoint(x: 1.0, y: 1.0)
    }
    public static func == (a: CAMediaTimingFunction, b: CAMediaTimingFunction) -> Bool { a.curve == b.curve }
}

/// Now, in seconds. It goes on while nothing happens, and stands still while the machine sleeps.
#if !hasFeature(Embedded)
nonisolated public func CACurrentMediaTime() -> Double {
    let t = SuspendingClock().systemEpoch.duration(to: .now)
    return Double(t.components.seconds) + Double(t.components.attoseconds) / 1e18
}
#endif

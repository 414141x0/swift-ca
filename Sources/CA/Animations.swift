// CA/Animations.swift
// Animations, as they are written.

public import CG
public import Timing

/// Is told when an animation starts and when it has ended.
public protocol CAAnimationDelegate: AnyObject {
    func animationDidStart(_ animation: CAAnimation)
    /// - Parameter finished: Whether it has ended by itself, and wasn't removed before.
    func animationDidStop(_ animation: CAAnimation, finished: Bool)
}
extension CAAnimationDelegate {
    public func animationDidStart(_ animation: CAAnimation) {}
    public func animationDidStop(_ animation: CAAnimation, finished: Bool) {}
}

/// Changes how a layer is shown over time, and nothing about the layer itself.
///
///     let animation = CABasicAnimation(keyPath: "position.x")
///     animation.fromValue = 20
///     animation.toValue = 200
///     animation.duration = 0.4
///     layer.add(animation, forKey: nil)
///
/// Once it is added, a layer keeps a copy: changing the object later changes nothing.
open class CAAnimation: CAMediaTiming {
    public final var beginTime = 0.0
    /// In seconds. 0 stands for what the transaction says, which is a quarter of a second most of the time.
    public final var duration = 0.0
    public final var speed: Float = 1
    public final var timeOffset = 0.0
    public final var repeatCount: Float = 0
    public final var repeatDuration = 0.0
    public final var autoreverses = false
    public final var fillMode = CAMediaTimingFillMode.removed
    /// The pace. `nil` is even.
    public final var timingFunction: CAMediaTimingFunction?
    /// Kept for as long as the animation.
    public final var delegate: (any CAAnimationDelegate)?
    public final var isRemovedOnCompletion = true

    public init() {}

    var action: Track.Action { .nothing }
    var function: CAValueFunction? { nil }
    /// The time it takes if nobody says one.
    var ownDuration: Double { 0 }

    final var track: Track {
        var c = Clock()
        c.begin = beginTime; c.speed = Double(speed); c.offset = timeOffset; c.count = Double(repeatCount); c.total = repeatDuration
        c.duration = duration > 0 ? duration : ownDuration; c.reverses = autoreverses; c.fill = fillMode
        return Track(clock: c, curve: timingFunction?.curve, action: action, key: nil, isRemoved: isRemovedOnCompletion, function: function)
    }
}

/// An animation of one property.
open class CAPropertyAnimation: CAAnimation {
    /// The property, for instance `opacity`, `position.x`, `bounds.size.width` or `transform.rotation.z`.
    public final var keyPath: String?
    /// Whether it is added to what the layer has, so that several can be on their way at the same time.
    public final var isAdditive = false
    /// Whether each repetition starts where the last one has ended.
    public final var isCumulative = false
    public init(keyPath: String? = nil) { super.init(); self.keyPath = keyPath }
    /// What the numbers of the animation stand for, if `keyPath` leads to a transform: an angle, a factor or a way.
    public final var valueFunction: CAValueFunction?
    final var target: Target? { keyPath.flatMap { Target($0) } }
    override var function: CAValueFunction? { valueFunction }
}

/// From one value to another.
open class CABasicAnimation: CAPropertyAnimation {
    public final var fromValue: (any CAAnimatable)?
    public final var toValue: (any CAAnimatable)?
    public final var byValue: (any CAAnimatable)?

    final var ends: Track.Ends {
        Track.Ends(from: fromValue?.animatableValue, to: toValue?.animatableValue, by: byValue?.animatableValue, isAdditive: isAdditive, isCumulative: isCumulative)
    }
    override var action: Track.Action { target.map { .ends($0, ends, nil, velocity: 0) } ?? .nothing }
}

/// From one value to another as if pulled by a spring.
open class CASpringAnimation: CABasicAnimation {
    public final var mass: CGFloat = 1
    public final var stiffness: CGFloat = 100
    public final var damping: CGFloat = 10
    /// How fast it goes at the beginning: 1 is the whole way in a second.
    public final var initialVelocity: CGFloat = 0
    public override init(keyPath: String? = nil) { super.init(keyPath: keyPath) }
    /// - Parameters:
    ///   - perceptualDuration: About how long it seems to take.
    ///   - bounce: From 0, not at all, to 1. Less than 0 is as in honey.
    public convenience init(perceptualDuration: Double, bounce: CGFloat = 0) {
        self.init(keyPath: nil)
        let s = Spring(duration: perceptualDuration, bounce: bounce)
        stiffness = s.stiffness; damping = s.damping; allowsOverdamping = true
    }
    /// Whether more friction than it takes to stop makes it slower. Otherwise that much is the most there is.
    public final var allowsOverdamping = false
    /// About how long it seems to take, and how much it swings.
    public final var perceptualDuration: Double { spring.duration }
    public final var bounce: CGFloat { Spring(mass: mass, stiffness: stiffness, damping: damping).bounce }
    /// How it moves.
    public final var spring: Spring {
        let most = 2 * (stiffness * mass).squareRoot()
        return Spring(mass: mass, stiffness: stiffness, damping: allowsOverdamping ? damping : min(damping, most))
    }
    /// About how long it takes until it rests.
    public final var settlingDuration: Double { min(spring.settlingDuration(initialVelocity: initialVelocity), 1000) }
    override var ownDuration: Double { settlingDuration }
    override var action: Track.Action { target.map { .ends($0, ends, spring, velocity: initialVelocity) } ?? .nothing }
}

/// Makes transforms of numbers.
nonisolated public struct CAValueFunctionName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let rotateX = Self(rawValue: "rotateX"), rotateY = Self(rawValue: "rotateY"), rotateZ = Self(rawValue: "rotateZ")
    public static let scale = Self(rawValue: "scale"), scaleX = Self(rawValue: "scaleX"), scaleY = Self(rawValue: "scaleY"), scaleZ = Self(rawValue: "scaleZ")
    public static let translate = Self(rawValue: "translate"), translateX = Self(rawValue: "translateX"), translateY = Self(rawValue: "translateY"), translateZ = Self(rawValue: "translateZ")
}
nonisolated public final class CAValueFunction: Sendable {
    public let name: CAValueFunctionName
    public init(name: CAValueFunctionName) { self.name = name }
    func transform(_ v: CAValue) -> CAValue {
        guard let a = v.vector ?? { if case .numbers(let n) = v { SIMD4(n.first ?? 0, n.count > 1 ? n[1] : 0, n.count > 2 ? n[2] : 0, 0) } else { nil } }() else { return v }
        let t: CATransform3D = switch name {
        case .rotateX: .rotation(a.x, x: 1, y: 0, z: 0)
        case .rotateY: .rotation(a.x, x: 0, y: 1, z: 0)
        case .rotateZ: .rotation(a.x, x: 0, y: 0, z: 1)
        case .scale: .scale(x: a.x, y: a.y, z: a.z)
        case .scaleX: .scale(x: a.x, y: 1)
        case .scaleY: .scale(x: 1, y: a.x)
        case .scaleZ: .scale(x: 1, y: 1, z: a.x)
        case .translate: .translation(x: a.x, y: a.y, z: a.z)
        case .translateX: .translation(x: a.x, y: 0)
        case .translateY: .translation(x: 0, y: a.x)
        default: .translation(x: 0, y: 0, z: a.x)
        }
        return .transform(t)
    }
}

nonisolated public struct CAAnimationCalculationMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let linear = Self(rawValue: "linear"), discrete = Self(rawValue: "discrete"), paced = Self(rawValue: "paced"), cubic = Self(rawValue: "cubic"), cubicPaced = Self(rawValue: "cubicPaced")
}
nonisolated public struct CAAnimationRotationMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let rotateAuto = Self(rawValue: "auto"), rotateAutoReverse = Self(rawValue: "autoReverse")
}

/// Through several values, or along a path.
open class CAKeyframeAnimation: CAPropertyAnimation {
    public final var values: [any CAAnimatable]?
    /// Instead of values, for points.
    public final var path: CGPath?
    /// When each value is reached, from 0 to 1.
    public final var keyTimes: [Double]?
    /// The pace between two values each.
    public final var timingFunctions: [CAMediaTimingFunction]?
    public final var calculationMode = CAAnimationCalculationMode.linear
    public final var tensionValues: [Double]?, continuityValues: [Double]?, biasValues: [Double]?
    public final var rotationMode: CAAnimationRotationMode?

    override var action: Track.Action {
        guard let target else { return .nothing }
        let isPaced = calculationMode == .paced || calculationMode == .cubicPaced
        var k = Track.Keyframes(values: [], times: [], isAdditive: isAdditive, isCumulative: isCumulative)
        if let path {
            // Pieces short enough to be lines. Each part of the path has its time, however long it is.
            let (points, parts) = Self.pieces(of: CAPath(path))
            k.values = points.map { .vector(SIMD4($0.x, $0.y, 0, 0)) }
            let count = Double((parts.last ?? 0).rounded(.up))
            if isPaced { k.times = Self.paced(k.values) } else if calculationMode == .discrete {
                let ends = parts.indices.filter { parts[$0] == parts[$0].rounded() }
                k.values = ends.map { k.values[$0] }; k.mode = .discrete
                k.times = keyTimes ?? k.values.indices.map { Double($0) / Double(max(k.values.count, 1)) }
            } else {
                let curves = timingFunctions ?? [], given = keyTimes ?? []
                k.times = parts.map { p in
                    let i = min(Int(p), max(Int(count) - 1, 0)), t = p - Double(i)
                    // Where a pace is given, it is turned around: the time at which a place is reached.
                    let x = i < curves.count ? Self.time(of: t, in: curves[i].curve) : t
                    if given.count > Int(count) { return given[i] + (given[i + 1] - given[i]) * x }
                    return count > 0 ? (Double(i) + x) / count : 0
                }
            }
            if rotationMode != nil && k.mode != .discrete {
                var last = 0.0
                for i in points.indices {
                    let a = points[max(i - 1, 0)], b = points[min(i + 1, points.count - 1)]
                    var g = angle(x: b.x - a.x, y: b.y - a.y) + (rotationMode == .rotateAutoReverse ? .pi : 0)
                    if i > 0 { while g - last > .pi { g -= 2 * .pi }; while g - last < -.pi { g += 2 * .pi } }
                    k.angles.append(g); last = g
                }
            }
            return .values(target, k)
        }
        guard let all = values, !all.isEmpty else { return .nothing }
        k.values = all.map { $0.animatableValue }
        k.mode = calculationMode == .discrete ? .discrete : calculationMode == .cubic || calculationMode == .cubicPaced ? .cubic : .linear
        let n = all.count
        if isPaced {
            k.times = Self.paced(k.values)
        } else {
            k.curves = (timingFunctions ?? []).map { $0.curve }
            if let t = keyTimes, t.count >= n { k.times = Array(t.prefix(n)) } else { k.times = (0..<n).map { Double($0) / Double(max(k.mode == .discrete ? n : n - 1, 1)) } }
        }
        k.tension = tensionValues ?? []; k.continuity = continuityValues ?? []; k.bias = biasValues ?? []
        return .values(target, k)
    }

    /// Times that make it go equally fast everywhere.
    private static func paced(_ values: [CAValue]) -> [Double] {
        var sums = [0.0]
        for i in values.indices.dropFirst() { sums.append(sums[i - 1] + values[i - 1].distance(to: values[i])) }
        let all = max(sums.last ?? 0, 1e-12)
        return sums.map { $0 / all }
    }
    private static func time(of progress: Double, in c: UnitCurve) -> Double {
        var low = 0.0, high = 1.0
        for _ in 0..<30 { let m = (low + high) / 2; if c.value(at: m) < progress { low = m } else { high = m } }
        return (low + high) / 2
    }
    /// Points on a path, and for each the number of the piece it is on, with how far along that it is.
    private static func pieces(of path: CAPath) -> ([SIMD2<Double>], [Double]) {
        var points: [SIMD2<Double>] = [], parts: [Double] = [], start = SIMD2<Double>.zero, now = SIMD2<Double>.zero, n = 0.0, i = 0
        func next() -> SIMD2<Double> { i += 1; return path.points[i - 1] }
        func add(_ p: SIMD2<Double>, _ t: Double) { points.append(p); parts.append(n + t) }
        for v in path.verbs {
            switch v {
            case .move: now = next(); start = now; if points.isEmpty { add(now, 0) }
            case .line: now = next(); add(now, 1); n += 1
            case .close: if now != start { now = start; add(now, 1); n += 1 }
            case .quad:
                let a = now, b = next(), c = next()
                for j in 1...24 { let t = Double(j) / 24, u = 1 - t; add(a * (u * u) + b * (2 * u * t) + c * (t * t), t) }
                now = c; n += 1
            case .cubic:
                let a = now, b = next(), c = next(), d = next()
                for j in 1...32 { let t = Double(j) / 32, u = 1 - t; var p = a * (u * u * u); p += b * (3 * u * u * t); p += c * (3 * u * t * t); p += d * (t * t * t); add(p, t) }
                now = d; n += 1
            }
        }
        return (points, parts)
    }
}

/// Several at the same time. What lasts longer than the group is cut off.
open class CAAnimationGroup: CAAnimation {
    public final var animations: [CAAnimation]?
    override var action: Track.Action {
        let length = duration
        return .group((animations ?? []).map { a in
            var t = a.track
            if t.clock.duration <= 0 { t.clock.duration = length > 0 ? length : 0.25 }
            return t
        })
    }
}

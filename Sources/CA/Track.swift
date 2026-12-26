// CA/Track.swift
// Animations as plain values: what they do at a time.

internal import CG
internal import Timing

/// An animation that nobody can change any more. What it shows depends on nothing but the time, so any thread can ask.
nonisolated package struct Track: Sendable {
    var clock: Clock
    var curve: UnitCurve?
    var action: Action
    /// The name it was added with, and whether it goes away when it is over.
    var key: String?, isRemoved = true
    /// Whether it starts from what is seen when it is added, and not from a value of its own.
    var isImplicit = false
    /// Which one of those a layer has had, to find who has made it.
    var number = 0
    /// Makes a transform of its numbers.
    var function: CAValueFunction?

    enum Action: Sendable {
        case values(Target, Keyframes)
        case ends(Target, Ends, Spring?, velocity: Double)
        case group([Track])
        case transition(Transition)
        case nothing
    }
    /// From where to where. What isn't said is what the layer has.
    struct Ends: Sendable {
        var from: CAValue?, to: CAValue?, by: CAValue?, isAdditive = false, isCumulative = false

        func at(_ x: Double, turn: Double, over now: CAValue) -> CAValue {
            let a, b: CAValue
            switch (from, to, by) {
            case (let f?, let t?, _): (a, b) = (f, t)
            case (let f?, nil, let d?): (a, b) = (f, f.adding(d))
            case (nil, let t?, let d?): (a, b) = (t.adding(d, times: -1), t)
            case (let f?, nil, nil): (a, b) = (f, now)
            case (nil, let t?, nil): (a, b) = (now, t)
            case (nil, nil, let d?): (a, b) = (now, now.adding(d))
            default: return now
            }
            var v = CAValue.between(a, b, x)
            if isCumulative && turn > 0 { v = v.adding(b, times: turn) }
            return isAdditive ? now.adding(v) : v
        }
    }
    struct Keyframes: Sendable {
        enum Mode: Sendable { case linear, discrete, cubic }
        var values: [CAValue], times: [Double], curves: [UnitCurve] = [], mode = Mode.linear, isAdditive = false, isCumulative = false
        /// How tightly a curve goes around each value, how much it goes beyond it, and to which side it leans.
        var tension: [Double] = [], continuity: [Double] = [], bias: [Double] = []
        /// The directions of the path at each value, if what moves along it turns with it.
        var angles: [Double] = []

        func at(_ x: Double) -> (value: CAValue, angle: Double)? {
            guard let first = values.first, let last = values.last else { return nil }
            if mode == .discrete {
                // Each value stands until the next one's time.
                let i = max(times.lastIndex { $0 <= x } ?? 0, 0)
                return (values[min(i, values.count - 1)], 0)
            }
            if values.count == 1 || x <= times[0] { return (first, angles.first ?? 0) }
            var low = 0, high = times.count - 1
            if x >= times[high] { return (last, angles.last ?? 0) }
            while high - low > 1 { let m = (low + high) / 2; if times[m] <= x { low = m } else { high = m } }
            let i = low, span = times[i + 1] - times[i]
            var t = span > 0 ? (x - times[i]) / span : 1
            if i < curves.count { t = curves[i].value(at: t) }
            let angle = angles.isEmpty ? 0 : angles[i] + (angles[i + 1] - angles[i]) * t
            if mode == .cubic, case .vector(let b) = values[i], case .vector(let c) = values[i + 1] {
                let a = i > 0 ? values[i - 1].vector ?? b : b, d = i + 2 < values.count ? values[i + 2].vector ?? c : c
                func part(_ all: [Double], _ i: Int) -> Double { i < all.count ? all[i] : 0 }
                func out(_ i: Int, _ before: SIMD4<Double>, _ after: SIMD4<Double>, arrives: Bool) -> SIMD4<Double> {
                    let k = (1 - part(tension, i)) / 2, c = part(continuity, i) * (arrives ? -1 : 1), b = part(bias, i)
                    return before * (k * (1 + b) * (1 + c)) + after * (k * (1 - b) * (1 - c))
                }
                // The first and the last value have a neighbour on one side only.
                let u = i > 0 ? out(i, b - a, c - b, arrives: false) : (c - b), v = i + 2 < values.count ? out(i + 1, c - b, d - c, arrives: true) : (c - b)
                let t2 = t * t, t3 = t2 * t
                var r = b * (2 * t3 - 3 * t2 + 1); r += u * (t3 - 2 * t2 + t); r += c * (3 * t2 - 2 * t3); r += v * (t3 - t2)
                return (.vector(r), angle)
            }
            return (.between(values[i], values[i + 1], t), angle)
        }
    }

    /// Whether it changes the picture of a shape itself.
    var changesShape: Bool {
        switch action {
        case .values(let t, _): t.property.changesShape
        case .ends(let t, _, _, _): t.property.changesShape
        case .group(let all): all.contains { $0.changesShape }
        case .nothing, .transition: false
        }
    }
    /// Whether the layer only goes somewhere else, or fades.
    package var onlyMoves: Bool {
        switch action {
        case .values(let t, _): t.property.moves
        case .ends(let t, _, _, _): t.property.moves
        case .group(let all): all.allSatisfy { $0.onlyMoves }
        case .transition: false
        case .nothing: true
        }
    }
    /// Whether it changes a property.
    func concerns(_ p: Property) -> Bool {
        switch action {
        case .values(let t, _): t.property == p
        case .ends(let t, _, _, _): t.property == p
        case .group(let all): all.contains { $0.concerns(p) }
        case .nothing, .transition: false
        }
    }

    /// Changes values to what they are at a time.
    func apply(at t: Double, to v: inout LayerValues) {
        guard let p = clock.progress(at: t) else { return }
        var x = p.share; let turn = p.turn
        if let curve { x = curve.value(at: x) }
        switch action {
        case .nothing, .transition: break
        case .group(let all): for a in all { a.apply(at: x * clock.duration, to: &v) }
        case .ends(let target, let ends, let spring, let velocity):
            if let spring { x = spring.value(initialVelocity: velocity, time: x * clock.duration) }
            if let function {
                var e = ends
                e.isAdditive = false
                let made = function.transform(e.at(x, turn: turn, over: .vector(.zero)))
                target.set(ends.isAdditive ? target.value(in: v).adding(made) : made, in: &v)
            } else { target.set(ends.at(x, turn: turn, over: target.value(in: v)), in: &v) }
        case .values(let target, let frames):
            guard let f = frames.at(x) else { return }
            var now = f.value; let angle = f.angle
            if frames.isCumulative, turn > 0, let last = frames.values.last { now = now.adding(last, times: turn) }
            if let function { now = function.transform(now) }
            target.set(frames.isAdditive ? target.value(in: v).adding(now) : now, in: &v)
            if !frames.angles.isEmpty { v.transform = CATransform3D.rotation(angle, x: 0, y: 0, z: 1).concatenating(v.transform) }
        }
    }
    /// Until when there is something new to see, in the time of the layer.
    var end: Double { clock.end }
}

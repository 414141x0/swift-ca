// CA/Emitter.swift
// Many small things that fly.

public import CG

nonisolated public struct CAEmitterLayerEmitterShape: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let point = Self(rawValue: "point"), line = Self(rawValue: "line"), rectangle = Self(rawValue: "rectangle"), cuboid = Self(rawValue: "cuboid"), circle = Self(rawValue: "circle"), sphere = Self(rawValue: "sphere")
}
nonisolated public struct CAEmitterLayerEmitterMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// From where on the shape they come: its corners or middle, its edge, or anywhere in it.
    public static let points = Self(rawValue: "points"), outline = Self(rawValue: "outline"), surface = Self(rawValue: "surface"), volume = Self(rawValue: "volume")
}
nonisolated public struct CAEmitterLayerRenderMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let unordered = Self(rawValue: "unordered"), oldestFirst = Self(rawValue: "oldestFirst"), oldestLast = Self(rawValue: "oldestLast"), backToFront = Self(rawValue: "backToFront")
    /// Their light adds up.
    public static let additive = Self(rawValue: "additive")
}

/// A kind of thing that flies. Whatever has a range is anywhere within half of that to both sides.
///
/// A layer takes what it says when it is given to one. Give it the cells again after changing one.
open class CAEmitterCell {
    public final var name: String?, isEnabled = true
    /// What it looks like. One without a picture shows nothing, but those that come out of it do.
    public final var contents: CGImage?, contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1), contentsScale: CGFloat = 1
    /// How many there are in a second, and for how long each is there.
    public final var birthRate: Float = 0, lifetime: Float = 0, lifetimeRange: Float = 0
    /// Where they go: an angle from the right towards the bottom, one out of the layer, and how far apart they go.
    public final var emissionLongitude: CGFloat = 0, emissionLatitude: CGFloat = 0, emissionRange: CGFloat = 0
    public final var velocity: CGFloat = 0, velocityRange: CGFloat = 0, xAcceleration: CGFloat = 0, yAcceleration: CGFloat = 0, zAcceleration: CGFloat = 0
    public final var scale: CGFloat = 1, scaleRange: CGFloat = 0, scaleSpeed: CGFloat = 0, spin: CGFloat = 0, spinRange: CGFloat = 0
    /// The picture is multiplied by this. Each speed is a change in a second.
    public final var color: CGColor? = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    public final var redRange: Float = 0, greenRange: Float = 0, blueRange: Float = 0, alphaRange: Float = 0
    public final var redSpeed: Float = 0, greenSpeed: Float = 0, blueSpeed: Float = 0, alphaSpeed: Float = 0
    /// Those that each of them leaves behind on its way.
    public final var emitterCells: [CAEmitterCell]?
    public init() {}
}

/// Lets particles fly, such as sparks, snow or confetti.
///
/// Where each one is follows from its number and the time, so nothing has to be kept or counted from one frame to the next: any moment can be painted, and looks the same every time.
/// The first one starts at the layer's time 0. Set ``CAMediaTiming/beginTime`` to now to see how it begins.
open class CAEmitterLayer: CALayer {
    public override init() { super.init(); node.values.kind = .emitter(.init()) }
    private final var emitter: LayerValues.EmitterValues { get { node.values.emitter } set { node.values.emitter = newValue; node.mark(.values) } }

    public final var emitterCells: [CAEmitterCell]? { didSet { emitter.cells = (emitterCells ?? []).map { .init($0) } } }
    /// How many times as many. 0 lets no more come, and those that are there live on.
    public final var birthRate: Float { get { Float(emitter.rate) } set { emitter.rate = Double(max(newValue, 0)) } }
    public final var lifetime: Float { get { Float(emitter.life) } set { emitter.life = Double(max(newValue, 0)) } }
    public final var velocity: Float { get { Float(emitter.velocity) } set { emitter.velocity = Double(newValue) } }
    public final var scale: Float { get { Float(emitter.scale) } set { emitter.scale = Double(newValue) } }
    public final var spin: Float { get { Float(emitter.spin) } set { emitter.spin = Double(newValue) } }
    /// Another one for other numbers wherever something is left to chance.
    public final var seed: UInt32 { get { emitter.seed } set { emitter.seed = newValue } }
    public final var emitterPosition: CGPoint { get { CGPoint(x: emitter.position.x, y: emitter.position.y) } set { change(.emitterPosition) { $0.emitter.position = SIMD2(newValue.x, newValue.y) } } }
    public final var emitterZPosition: CGFloat { get { emitter.z } set { change(.emitterZPosition) { $0.emitter.z = newValue } } }
    public final var emitterSize: CGSize { get { CGSize(width: emitter.size.x, height: emitter.size.y) } set { change(.emitterSize) { $0.emitter.size = SIMD2(newValue.width, newValue.height) } } }
    public final var emitterDepth: CGFloat { get { emitter.depth } set { change(.emitterDepth) { $0.emitter.depth = newValue } } }
    public final var emitterShape: CAEmitterLayerEmitterShape { get { emitter.shape } set { emitter.shape = newValue } }
    public final var emitterMode: CAEmitterLayerEmitterMode { get { emitter.mode } set { emitter.mode = newValue } }
    public final var renderMode: CAEmitterLayerRenderMode { get { emitter.order } set { emitter.order = newValue } }
}

nonisolated extension LayerValues {
    package struct EmitterValues: Sendable {
        package var cells: [Cell] = [], rate = 1.0, life = 1.0, velocity = 1.0, scale = 1.0, spin = 1.0, seed: UInt32 = 0
        package var position = SIMD2<Double>.zero, z = 0.0, size = SIMD2<Double>.zero, depth = 0.0
        package var shape = CAEmitterLayerEmitterShape.point, mode = CAEmitterLayerEmitterMode.volume, order = CAEmitterLayerRenderMode.unordered
        /// Since when there have been how many times as many. What was born before stays as it was.
        var past: [(from: Double, rate: Double)] = [(0, 1)]

        /// The numbers of a cell, ready to be used.
        package struct Cell: Sendable {
            var rate, life, lifeRange, longitude, latitude, spread, velocity, velocityRange, scale, scaleRange, scaleSpeed, spin, spinRange: Double
            var pull: SIMD3<Double>, color, colorRange, colorSpeed: SIMD4<Double>, cells: [Cell], look: Look?
            /// The longest that one of them and those that come out of it are there.
            var longest: Double { life + lifeRange / 2 + cells.longest }
        }
        /// A picture, and which part of it, and how large.
        package final class Look: Sendable {
            package let contents: CGImage, from: SIMD4<Double>, size: SIMD2<Double>
            init(_ i: CGImage, _ from: SIMD4<Double>, _ size: SIMD2<Double>) { contents = i; self.from = from; self.size = size }
        }
        /// One that flies, at a moment.
        package struct Particle: Sendable { package var look: Look, at: SIMD3<Double>, angle: Double, scale: Double, color: SIMD4<Double>, age: Double }

        /// How long there is something to see after no more come.
        var longest: Double { cells.longest * life }

        /// All that are there at a time.
        package func particles(at t: Double) -> [Particle] {
            var all: [Particle] = []
            for (i, c) in cells.enumerated() {
                for (k, p) in past.enumerated() where p.rate > 0 {
                    let end = k + 1 < past.count ? past[k + 1].from : .infinity
                    emit(c, UInt64(seed) << 32 ^ p.from.bitPattern &+ UInt64(i), from: p.from, to: min(end, t), rate: c.rate * p.rate, at: t, angle: 0, start: nil, &all)
                }
            }
            if order == .oldestFirst || order == .oldestLast || order == .backToFront {
                all.sort { order == .oldestFirst ? $0.age > $1.age : order == .oldestLast ? $0.age < $1.age : $0.at.z < $1.at.z }
            }
            return all
        }
        private func emit(_ c: Cell, _ seed: UInt64, from: Double, to: Double, rate: Double, at t: Double, angle: Double, start: ((Double) -> SIMD3<Double>)?, _ all: inout [Particle]) {
            let longest = (c.life + c.lifeRange / 2) * life
            guard rate > 0, longest > 0, to >= from else { return }
            // Those of a cell come at the same distance in time. Which is the first that can still be there?
            let first = max(((max(from, t - longest - c.cells.longest * life) - from) * rate).rounded(.up), 0), last = ((to - from) * rate).rounded(.down)
            var n = first
            while n <= last && all.count < 1 << 17 {
                var r = Chance(seed &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(n))
                let born = from + n / rate, age = t - born
                n += 1
                let life = max(c.life + c.lifeRange * r.next(), 0) * life, speed = (c.velocity + c.velocityRange * r.next()) * velocity
                let way = c.longitude + angle + c.spread * r.next(), up = c.latitude, side = Self.direction(way), tilt = Self.direction(up)
                let origin = place(&r), v = SIMD3(side.x * tilt.x, side.y * tilt.x, tilt.y) * speed
                let begin = start.map { $0(born) } ?? origin
                func at(_ age: Double) -> SIMD3<Double> { begin + v * age + c.pull * (age * age / 2) }
                let size = c.scale + c.scaleRange * r.next(), spin = (c.spin + c.spinRange * r.next()) * spin
                let tone = c.color + c.colorRange * SIMD4(r.next(), r.next(), r.next(), r.next()), sub = r.state
                for (i, k) in c.cells.enumerated() {
                    emit(k, sub &+ UInt64(i), from: born, to: min(born + life, t), rate: k.rate, at: t, angle: way, start: { at($0 - born) }, &all)
                }
                guard let look = c.look, age >= 0, age < life else { continue }
                let s = (size + c.scaleSpeed * age) * scale, color = pointwiseMin(pointwiseMax(tone + c.colorSpeed * age, .zero), SIMD4(repeating: 1))
                if s > 0 && color.w > 0 { all.append(Particle(look: look, at: at(age), angle: spin * age, scale: s, color: color, age: age)) }
            }
        }
        /// Somewhere on the shape.
        private func place(_ r: inout Chance) -> SIMD3<Double> {
            let middle = SIMD3(position.x, position.y, z), a = r.next(), b = r.next(), c = r.next()
            switch shape {
            case .line:
                return middle + SIMD3(mode == .points ? (a < 0 ? -0.5 : 0.5) * size.x : a * size.x, 0, 0)
            case .rectangle, .cuboid:
                var p = SIMD3(a, b, shape == .cuboid ? c : 0)
                if mode == .points { p = SIMD3(a < 0 ? -0.5 : 0.5, b < 0 ? -0.5 : 0.5, shape == .cuboid ? c < 0 ? -0.5 : 0.5 : 0) }
                // Along the edge, every place is as likely.
                if mode == .outline { let k = (c + 0.5) * (size.x + size.y); if k < size.x { p.y = b < 0 ? -0.5 : 0.5 } else { p.x = a < 0 ? -0.5 : 0.5 }; p.z = 0 }
                return middle + p * SIMD3(size.x, size.y, depth)
            case .circle, .sphere:
                let far = mode == .points ? 0 : mode == .volume || mode == .surface && shape == .circle ? (b + 0.5).squareRoot() : 1, d = Self.direction(a * 2 * .pi) * (size.x / 2 * far)
                return middle + SIMD3(d.x, d.y, 0)
            default: return middle
            }
        }
        private static func direction(_ a: Double) -> SIMD2<Double> { let t = CATransform3D.rotation(a, x: 0, y: 0, z: 1); return SIMD2(t.m11, t.m12) }
    }
    /// Numbers that nobody could guess, and that are the same every time.
    private struct Chance {
        var state: UInt64
        init(_ s: UInt64) { state = s }
        /// From -0.5 to 0.5.
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ z >> 31) >> 11) * 0x1p-53 - 0.5
        }
    }
    var isEmitter: Bool { if case .emitter = kind { true } else { false } }
    package var emitter: EmitterValues { get { if case .emitter(let e) = kind { e } else { EmitterValues() } } set { if case .emitter = kind { kind = .emitter(newValue) } } }
}

nonisolated extension [LayerValues.EmitterValues.Cell] {
    var longest: Double { reduce(0) { Swift.max($0, $1.longest) } }
}
extension LayerValues.EmitterValues.Cell {
    init(_ c: CAEmitterCell) {
        rate = c.isEnabled ? Double(c.birthRate) : 0; life = Double(c.lifetime); lifeRange = Double(c.lifetimeRange)
        longitude = c.emissionLongitude; latitude = c.emissionLatitude; spread = c.emissionRange; velocity = c.velocity; velocityRange = c.velocityRange
        scale = c.scale; scaleRange = c.scaleRange; scaleSpeed = c.scaleSpeed; spin = c.spin; spinRange = c.spinRange
        pull = SIMD3(c.xAcceleration, c.yAcceleration, c.zAcceleration); color = c.color?.parts ?? .zero
        colorRange = SIMD4<Double>(SIMD4(c.redRange, c.greenRange, c.blueRange, c.alphaRange)); colorSpeed = SIMD4<Double>(SIMD4(c.redSpeed, c.greenSpeed, c.blueSpeed, c.alphaSpeed))
        cells = (c.emitterCells ?? []).map { .init($0) }
        look = c.contents.map { i in
            let w = Double(i.width), h = Double(i.height), r = c.contentsRect.vector * SIMD4(w, h, w, h)
            return .init(i, r, r.highHalf / max(c.contentsScale, 1e-6))
        }
    }
}

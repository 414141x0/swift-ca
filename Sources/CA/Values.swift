// CA/Values.swift
// What a layer looks like, and what of it can be animated.

public import CG
package import Raster

/// Something that can be somewhere between two others.
nonisolated public protocol CAAnimatable {
    var animatableValue: CAValue { get }
    /// Several of them, which change together.
    static func animatableValue(of all: [Self]) -> CAValue
}
nonisolated extension CAAnimatable {
    public static func animatableValue(of all: [Self]) -> CAValue { .numbers(all.map { $0.animatableValue.vector?.x ?? 0 }) }
}
/// A value of a layer's property.
nonisolated public enum CAValue: CAAnimatable, Sendable {
    /// A number, a point, a size or a rectangle: up to four numbers.
    case vector(SIMD4<Double>)
    /// Red, green, blue and opacity.
    case color(SIMD4<Double>)
    /// Apart, so that the others stay small: most of what is animated is one of them.
    indirect case transform(CATransform3D)
    case path(CAPath)
    case colors([SIMD4<Double>])
    case numbers([Double])
    case contents(CGImage?)
    case filters([CAFilter])
    public var animatableValue: CAValue { self }

    static func number(_ v: Double) -> CAValue { .vector(SIMD4(v, 0, 0, 0)) }
    var vector: SIMD4<Double>? { if case .vector(let v) = self { v } else { nil } }

    /// Between two values. What can't be in between changes in the middle.
    static func between(_ a: CAValue, _ b: CAValue, _ t: Double) -> CAValue {
        switch (a, b) {
        case (.vector(let a), .vector(let b)): .vector(a + (b - a) * t)
        case (.color(let a), .color(let b)): .color(mixed(a, b, t))
        case (.numbers(let a), .numbers(let b)) where a.count == b.count: .numbers(zip(a, b).map { $0 + ($1 - $0) * t })
        case (.colors(let a), .colors(let b)) where a.count == b.count: .colors(zip(a, b).map { mixed($0, $1, t) })
        case (.path(let a), .path(let b)): a.toward(b, t).map { .path($0) } ?? (t < 0.5 ? .path(a) : .path(b))
        case (.transform(let a), .transform(let b)):
            if let p = Parts(a), let q = Parts(b) { .transform(Parts.between(p, q, t).transform) } else { t < 0.5 ? .transform(a) : .transform(b) }
        case (.filters(let a), .filters(let b)):
            // One that isn't there yet, or not any more, is one that does nothing.
            CAFilter.between(a.isEmpty ? b.map { $0.neutral } : a, b.isEmpty ? a.map { $0.neutral } : b, t).map { .filters($0) } ?? (t < 0.5 ? .filters(a) : .filters(b))
        default: t < 0.5 ? a : b
        }
    }
    /// What is nearly clear has little to say about the colour.
    private static func mixed(_ a: SIMD4<Double>, _ b: SIMD4<Double>, _ t: Double) -> SIMD4<Double> {
        let k = a.w + (b.w - a.w) * t
        if k <= 0 { return a + (b - a) * t }
        var c = (a * (a.w * (1 - t)) + b * (b.w * t)) / k
        c.w = k
        return c
    }
    /// One added to the other, `times` times. For transforms that is one after the other.
    func adding(_ b: CAValue, times k: Double = 1) -> CAValue {
        switch (self, b) {
        case (.vector(let a), .vector(let b)): return .vector(a + b * k)
        case (.color(let a), .color(let b)): return .color(a + b * k)
        case (.numbers(let a), .numbers(let b)) where a.count == b.count: return .numbers(zip(a, b).map { $0 + $1 * k })
        case (.colors(let a), .colors(let b)) where a.count == b.count: return .colors(zip(a, b).map { $0 + $1 * k })
        case (.path(let a), .path(let b)): return .path(a.adding(b, k) ?? a)
        case (.transform(var a), .transform(let b)):
            var n = k
            while n >= 1 { a = b.concatenating(a); n -= 1 }
            return .transform(a)
        default: return self
        }
    }
    func distance(to b: CAValue) -> Double {
        if case .vector(let v) = self, case .vector(let w) = b { return ((v - w) * (v - w)).sum().squareRoot() }
        return 1
    }
}
nonisolated extension Double: CAAnimatable { public var animatableValue: CAValue { .number(self) } }
nonisolated extension Float: CAAnimatable { public var animatableValue: CAValue { .number(Double(self)) } }
nonisolated extension Int: CAAnimatable { public var animatableValue: CAValue { .number(Double(self)) } }
nonisolated extension Bool: CAAnimatable { public var animatableValue: CAValue { .number(self ? 1 : 0) } }
nonisolated extension CGPoint: CAAnimatable { public var animatableValue: CAValue { .vector(SIMD4(x, y, 0, 0)) } }
nonisolated extension CGSize: CAAnimatable { public var animatableValue: CAValue { .vector(SIMD4(width, height, 0, 0)) } }
nonisolated extension CGRect: CAAnimatable { public var animatableValue: CAValue { .vector(vector) } }
nonisolated extension CATransform3D: CAAnimatable { public var animatableValue: CAValue { .transform(self) } }
nonisolated extension CGColor: CAAnimatable {
    public var animatableValue: CAValue { .color(parts) }
    public static func animatableValue(of all: [CGColor]) -> CAValue { .colors(all.map { $0.parts }) }
}
nonisolated extension CGPath: CAAnimatable { public var animatableValue: CAValue { .path(CAPath(self)) } }
nonisolated extension CGImage: CAAnimatable { public var animatableValue: CAValue { .contents(self) } }
nonisolated extension Array: CAAnimatable where Element: CAAnimatable { public var animatableValue: CAValue { Element.animatableValue(of: self) } }

nonisolated extension CGRect {
    var vector: SIMD4<Double> { SIMD4(origin.x, origin.y, size.width, size.height) }
    init(_ v: SIMD4<Double>) { self.init(x: v.x, y: v.y, width: v.z, height: v.w) }
}
nonisolated extension CGColor {
    /// Red, green, blue and opacity in sRGB.
    var parts: SIMD4<Double> {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = converted(to: space, intent: .defaultIntent, options: nil)?.components, c.count == 4 else { return .zero }
        return SIMD4(c[0], c[1], c[2], c[3])
    }
    static func of(_ v: SIMD4<Double>) -> CGColor { CGColor(srgbRed: v.x, green: v.y, blue: v.z, alpha: v.w) }
}

/// A path that nobody can change any more.
nonisolated public struct CAPath: Equatable, Sendable {
    package enum Verb: UInt8, BitwiseCopyable, Sendable { case move, line, quad, cubic, close }
    package var verbs: [Verb] = [], points: [SIMD2<Double>] = []
    package init() {}
    public init(_ p: CGPath) {
        p.applyWithBlock { e in
            let (verb, count): (Verb, Int) = switch e.type {
            case .moveToPoint: (.move, 1)
            case .addLineToPoint: (.line, 1)
            case .addQuadCurveToPoint: (.quad, 2)
            case .addCurveToPoint: (.cubic, 3)
            case .closeSubpath: (.close, 0)
            }
            verbs.append(verb)
            for i in 0..<count { points.append(SIMD2(e.points[i].x, e.points[i].y)) }
        }
    }
    /// Only paths with the same kinds of pieces can become each other.
    private func combined(_ b: CAPath, _ f: (SIMD2<Double>, SIMD2<Double>) -> SIMD2<Double>) -> CAPath? {
        guard verbs == b.verbs else { return nil }
        var p = self
        for i in points.indices { p.points[i] = f(points[i], b.points[i]) }
        return p
    }
    func toward(_ b: CAPath, _ t: Double) -> CAPath? { combined(b) { $0 + ($1 - $0) * t } }
    func adding(_ b: CAPath, _ k: Double) -> CAPath? { combined(b) { $0 + $1 * k } }
    /// The shape in a form that can be drawn.
    package var path: Path {
        var p = Path(), i = 0
        func next() -> Point2D { let v = points[i]; i += 1; return Point2D(x: Float(v.x), y: Float(v.y)) }
        for v in verbs {
            switch v {
            case .move: p.moveTo(next())
            case .line: p.lineTo(next())
            case .quad: let c = next(); p.quadTo(control: c, to: next())
            case .cubic: let c = next(), d = next(); p.cubicTo(c1: c, c2: d, to: next())
            case .close: p.close()
            }
        }
        return p
    }
}

/// How a corner is rounded.
nonisolated public struct CALayerCornerCurve: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// A part of a circle.
    public static let circular = Self(rawValue: "circular")
    /// Bends slowly, as the corners of Apple's devices do.
    public static let continuous = Self(rawValue: "continuous")
}
nonisolated public struct CACornerMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let layerMinXMinYCorner = Self(rawValue: 1), layerMaxXMinYCorner = Self(rawValue: 2)
    public static let layerMinXMaxYCorner = Self(rawValue: 4), layerMaxXMaxYCorner = Self(rawValue: 8)
    static let all = Self(rawValue: 15)
}
/// Edges of a layer. The bottom is where y is least, as in Core Animation.
nonisolated public struct CAEdgeAntialiasingMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let layerLeftEdge = Self(rawValue: 1), layerRightEdge = Self(rawValue: 2), layerBottomEdge = Self(rawValue: 4), layerTopEdge = Self(rawValue: 8)
    static let all = Self(rawValue: 15)
}
/// Where in a layer its picture goes.
nonisolated public struct CALayerContentsGravity: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let center = Self(rawValue: "center"), top = Self(rawValue: "top"), bottom = Self(rawValue: "bottom"), left = Self(rawValue: "left"), right = Self(rawValue: "right")
    public static let topLeft = Self(rawValue: "topLeft"), topRight = Self(rawValue: "topRight"), bottomLeft = Self(rawValue: "bottomLeft"), bottomRight = Self(rawValue: "bottomRight")
    public static let resize = Self(rawValue: "resize"), resizeAspect = Self(rawValue: "resizeAspect"), resizeAspectFill = Self(rawValue: "resizeAspectFill")
}
nonisolated public struct CALayerContentsFilter: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let nearest = Self(rawValue: "nearest"), linear = Self(rawValue: "linear"), trilinear = Self(rawValue: "trilinear")
}

/// Everything that decides what a layer looks like, as plain values.
nonisolated package struct LayerValues: Sendable {
    package var position = SIMD2<Double>.zero, z = 0.0, bounds = SIMD4<Double>.zero, anchor = SIMD2(0.5, 0.5), anchorZ = 0.0
    package var transform = CATransform3D.identity, sublayerTransform = CATransform3D.identity
    package var opacity = 1.0, isHidden = false, isDoubleSided = true, groupsOpacity = true
    package var background = SIMD4<Double>.zero, border = SIMD4<Double>(0, 0, 0, 1), borderWidth = 0.0
    package var radius = 0.0, corners = CACornerMask.all, isContinuous = false, clips = false, isFlipped = false, softEdges = CAEdgeAntialiasingMask.all
    package var shadow = SIMD4<Double>(0, 0, 0, 1), shadowOpacity = 0.0, shadowOffset = SIMD2(0.0, -3.0), shadowRadius = 3.0, shadowPath: CAPath?
    package var contents: CGImage?, contentsRect = SIMD4<Double>(0, 0, 1, 1), contentsCenter = SIMD4<Double>(0, 0, 1, 1), contentsScale = 1.0
    package var gravity = CALayerContentsGravity.resize, isSharp = false, isSharpSmaller = false
    package var kind = Kind.plain, effects: Effects?

    package enum Kind: Sendable {
        case plain
        /// Its layers are in space, and not flat on it.
        case space
        case shape(ShapeValues), gradient(GradientValues), copies(CopyValues), emitter(EmitterValues)
        /// A texture that the program paints itself, by its number.
        case surface(texture: UInt32, address: UInt64, size: SIMD2<Double>)
    }
    package struct ShapeValues: Sendable {
        package var path: CAPath?, fill = SIMD4<Double>(0, 0, 0, 1), isEvenOdd = false, stroke = SIMD4<Double>.zero
        package var start = 0.0, end = 1.0, width = 1.0, miterLimit = 10.0, cap = StrokeStyle.Cap.butt, join = StrokeStyle.Join.miter, phase = 0.0, dashes: [Double] = []
    }
    package struct GradientValues: Sendable {
        package enum Shape: Sendable { case axial, radial, conic }
        package var colors: [SIMD4<Double>] = [], locations: [Double] = [], start = SIMD2(0.5, 0), end = SIMD2(0.5, 1), shape = Shape.axial
    }
    package struct CopyValues: Sendable {
        package var count = 1, delay = 0.0, transform = CATransform3D.identity, color = SIMD4<Double>(repeating: 1), step = SIMD4<Double>.zero, keepsDepth = false
    }

    var shape: ShapeValues { get { if case .shape(let s) = kind { s } else { ShapeValues() } } set { if case .shape = kind { kind = .shape(newValue) } } }
    var gradient: GradientValues { get { if case .gradient(let s) = kind { s } else { GradientValues() } } set { if case .gradient = kind { kind = .gradient(newValue) } } }
    var copies: CopyValues { get { if case .copies(let s) = kind { s } else { CopyValues() } } set { if case .copies = kind { kind = .copies(newValue) } } }

    /// Where the anchor is, in the layer's own coordinates.
    package var pivot: SIMD2<Double> { bounds.lowHalf + bounds.highHalf * anchor }
    /// From its own coordinates to those of the layer it is in.
    package var placed: CATransform3D {
        if isFlipped { return over.concatenating(unflipped) }
        return unflipped
    }
    /// The same place with top and bottom exchanged.
    package var over: CATransform3D { .init(rows: SIMD4(1, 0, 0, 0), SIMD4(0, -1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 2 * bounds.y + bounds.w, 0, 1)) }
    private var unflipped: CATransform3D {
        let a = pivot
        let t = transform
        if t.isIdentity && anchorZ == 0 { return .translation(x: position.x - a.x, y: position.y - a.y, z: z) }
        return CATransform3D.translation(x: -a.x, y: -a.y, z: -anchorZ).concatenating(t).concatenating(.translation(x: position.x, y: position.y, z: z + anchorZ))
    }
    /// What it does to the layers in it, or `nil` for nothing.
    package var inner: CATransform3D? {
        if sublayerTransform.isIdentity { return nil }
        let a = pivot
        return CATransform3D.translation(x: -a.x, y: -a.y, z: 0).concatenating(sublayerTransform).concatenating(.translation(x: a.x, y: a.y))
    }
}

/// A property that can be animated.
nonisolated enum Property: String, Sendable {
    case position, zPosition, bounds, anchorPoint, anchorPointZ, transform, sublayerTransform, opacity, hidden, doubleSided
    case backgroundColor, borderColor, borderWidth, cornerRadius, masksToBounds, shadowColor, shadowOpacity, shadowOffset, shadowRadius, shadowPath
    case contents, contentsRect, contentsCenter, contentsScale
    case filters, backgroundFilters, emitterPosition, emitterZPosition, emitterSize, emitterDepth
    case path, fillColor, strokeColor, strokeStart, strokeEnd, lineWidth, miterLimit, lineDashPhase, lineDashPattern
    case colors, locations, startPoint, endPoint
    case instanceCount, instanceDelay, instanceTransform, instanceColor, instanceRedOffset, instanceGreenOffset, instanceBlueOffset, instanceAlphaOffset

    /// Whether the layer stays what it is, somewhere else.
    var moves: Bool { switch self { case .position, .zPosition, .anchorPoint, .anchorPointZ, .transform, .opacity, .hidden: true; default: false } }
    /// Whether another value of it is another picture of the shape itself, and not only the same one somewhere else.
    var changesShape: Bool { switch self { case .path, .strokeStart, .strokeEnd, .lineWidth, .miterLimit, .lineDashPhase, .lineDashPattern, .shadowPath, .shadowRadius: true; default: false } }
}

/// A property, or a part of one: what a key path such as `transform.rotation.z` leads to.
nonisolated struct Target: Hashable, Sendable {
    enum Part: Hashable, Sendable { case all, lane(UInt8), pair(UInt8), turn(UInt8), scale(UInt8), scales, move(UInt8), moves, named(UInt32) }
    var property: Property, part = Part.all

    init(_ p: Property) { property = p }
    /// `nil` for a path that leads nowhere.
    init?(_ keyPath: String) {
        let words = keyPath.split(separator: "."), rest = words.dropFirst()
        guard let first = words.first else { return nil }
        guard let p = Property(rawValue: first == "isHidden" ? "hidden" : String(first)) else { return nil }
        property = p
        guard let a = rest.first else { return }
        if p == .filters || p == .backgroundFilters { part = .named(CAFilter.code(a)); return }
        let b = rest.dropFirst().first
        func axis(_ s: Substring?) -> UInt8? { s == "x" ? 0 : s == "y" ? 1 : s == "z" ? 2 : nil }
        switch a {
        case "x", "width": part = .lane(0)
        case "y", "height": part = .lane(1)
        case "origin": part = axis(b).map { .lane($0) } ?? .pair(0)
        case "size": part = b == "width" ? .lane(2) : b == "height" ? .lane(3) : .pair(2)
        case "rotation": part = .turn(axis(b) ?? 2)
        case "scale": part = axis(b).map { .scale($0) } ?? .scales
        case "translation": part = axis(b).map { .move($0) } ?? .moves
        default: return nil
        }
    }

    func value(in v: LayerValues) -> CAValue {
        let whole = v[property]
        switch part {
        case .all: return whole
        case .lane(let i): return .number(whole.vector?[Int(i)] ?? 0)
        case .named(let n): if case .filters(let all) = whole, let f = all.first(where: { CAFilter.code($0.name) == n }) { return .number(f.value) }; return .number(0)
        case .pair(let i): let w = whole.vector ?? .zero; return .vector(SIMD4(w[Int(i)], w[Int(i) + 1], 0, 0))
        default:
            guard case .transform(let t) = whole, let p = Parts(t) else { return .number(0) }
            switch part {
            case .turn(let i): return .number(p.angles[Int(i)])
            case .scale(let i): return .number(p.scale[Int(i)])
            case .scales: return .number(p.scale.sum() / 3)
            case .move(let i): return .number(p.translation[Int(i)])
            default: return .vector(SIMD4(p.translation.x, p.translation.y, 0, 0))
            }
        }
    }
    func set(_ new: CAValue, in v: inout LayerValues) {
        if part == .all { v[property] = new; return }
        guard let n = new.vector else { return }
        let whole = v[property]
        if case .filters(var all) = whole, case .named(let k) = part {
            for i in all.indices where CAFilter.code(all[i].name) == k { all[i].value = n.x }
            v[property] = .filters(all); return
        }
        if case .vector(var w) = whole {
            if case .lane(let i) = part { w[Int(i)] = n.x }
            if case .pair(let i) = part { w[Int(i)] = n.x; w[Int(i) + 1] = n.y }
            v[property] = .vector(w); return
        }
        guard case .transform(let t) = whole, var p = Parts(t) else { return }
        switch part {
        case .turn(let i): var a = p.angles; a[Int(i)] = n.x; p.turn(to: a)
        case .scale(let i): p.scale[Int(i)] = n.x
        case .scales: p.scale = SIMD3(repeating: n.x)
        case .move(let i): p.translation[Int(i)] = n.x
        default: p.translation.x = n.x; p.translation.y = n.y
        }
        v[property] = .transform(p.transform)
    }
}

nonisolated extension LayerValues {
    subscript(p: Property) -> CAValue {
        get {
            func two(_ v: SIMD2<Double>) -> CAValue { .vector(SIMD4(v.x, v.y, 0, 0)) }
            func flag(_ v: Bool) -> CAValue { .number(v ? 1 : 0) }
            switch p {
            case .position: return two(position)
            case .zPosition: return .number(z)
            case .bounds: return .vector(bounds)
            case .anchorPoint: return two(anchor)
            case .anchorPointZ: return .number(anchorZ)
            case .transform: return .transform(transform)
            case .sublayerTransform: return .transform(sublayerTransform)
            case .opacity: return .number(opacity)
            case .hidden: return flag(isHidden)
            case .doubleSided: return flag(isDoubleSided)
            case .backgroundColor: return .color(background)
            case .borderColor: return .color(border)
            case .borderWidth: return .number(borderWidth)
            case .cornerRadius: return .number(radius)
            case .masksToBounds: return flag(clips)
            case .shadowColor: return .color(shadow)
            case .shadowOpacity: return .number(shadowOpacity)
            case .shadowOffset: return two(shadowOffset)
            case .shadowRadius: return .number(shadowRadius)
            case .shadowPath: return shadowPath.map { .path($0) } ?? .contents(nil)
            case .contents: return .contents(contents)
            case .contentsRect: return .vector(contentsRect)
            case .contentsCenter: return .vector(contentsCenter)
            case .contentsScale: return .number(contentsScale)
            case .filters: return .filters(effects?.filters ?? [])
            case .backgroundFilters: return .filters(effects?.backgroundFilters ?? [])
            case .emitterPosition: return two(emitter.position)
            case .emitterZPosition: return .number(emitter.z)
            case .emitterSize: return two(emitter.size)
            case .emitterDepth: return .number(emitter.depth)
            case .path: return shape.path.map { .path($0) } ?? .contents(nil)
            case .fillColor: return .color(shape.fill)
            case .strokeColor: return .color(shape.stroke)
            case .strokeStart: return .number(shape.start)
            case .strokeEnd: return .number(shape.end)
            case .lineWidth: return .number(shape.width)
            case .miterLimit: return .number(shape.miterLimit)
            case .lineDashPhase: return .number(shape.phase)
            case .lineDashPattern: return .numbers(shape.dashes)
            case .colors: return .colors(gradient.colors)
            case .locations: return .numbers(gradient.locations)
            case .startPoint: return two(gradient.start)
            case .endPoint: return two(gradient.end)
            case .instanceCount: return .number(Double(copies.count))
            case .instanceDelay: return .number(copies.delay)
            case .instanceTransform: return .transform(copies.transform)
            case .instanceColor: return .color(copies.color)
            case .instanceRedOffset: return .number(copies.step.x)
            case .instanceGreenOffset: return .number(copies.step.y)
            case .instanceBlueOffset: return .number(copies.step.z)
            case .instanceAlphaOffset: return .number(copies.step.w)
            }
        }
        set {
            switch newValue {
            case .vector(let v):
                switch p {
                case .position: position = v.lowHalf
                case .zPosition: z = v.x
                case .bounds: bounds = v
                case .anchorPoint: anchor = v.lowHalf
                case .anchorPointZ: anchorZ = v.x
                case .opacity: opacity = v.x
                case .hidden: isHidden = v.x >= 0.5
                case .doubleSided: isDoubleSided = v.x >= 0.5
                case .borderWidth: borderWidth = v.x
                case .cornerRadius: radius = v.x
                case .masksToBounds: clips = v.x >= 0.5
                case .shadowOpacity: shadowOpacity = v.x
                case .shadowOffset: shadowOffset = v.lowHalf
                case .shadowRadius: shadowRadius = v.x
                case .contentsRect: contentsRect = v
                case .contentsCenter: contentsCenter = v
                case .contentsScale: contentsScale = v.x
                case .strokeStart: shape.start = v.x
                case .strokeEnd: shape.end = v.x
                case .lineWidth: shape.width = v.x
                case .miterLimit: shape.miterLimit = v.x
                case .lineDashPhase: shape.phase = v.x
                case .startPoint: gradient.start = v.lowHalf
                case .endPoint: gradient.end = v.lowHalf
                case .instanceCount: copies.count = Int(min(max(v.x, 0), 1e6))
                case .instanceDelay: copies.delay = v.x
                case .emitterPosition: emitter.position = v.lowHalf
                case .emitterZPosition: emitter.z = v.x
                case .emitterSize: emitter.size = v.lowHalf
                case .emitterDepth: emitter.depth = v.x
                case .instanceRedOffset: copies.step.x = v.x
                case .instanceGreenOffset: copies.step.y = v.x
                case .instanceBlueOffset: copies.step.z = v.x
                case .instanceAlphaOffset: copies.step.w = v.x
                default: break
                }
            case .color(let v):
                switch p {
                case .backgroundColor: background = v
                case .borderColor: border = v
                case .shadowColor: shadow = v
                case .fillColor: shape.fill = v
                case .strokeColor: shape.stroke = v
                case .instanceColor: copies.color = v
                default: break
                }
            case .transform(let t):
                if p == .transform { transform = t } else if p == .sublayerTransform { sublayerTransform = t } else if p == .instanceTransform { copies.transform = t }
            case .path(let v): if p == .path { shape.path = v } else if p == .shadowPath { shadowPath = v }
            case .colors(let v): if p == .colors { gradient.colors = v }
            case .numbers(let v): if p == .locations { gradient.locations = v } else if p == .lineDashPattern { shape.dashes = v }
            case .filters(let v): if p == .filters { effects = .with(effects, filters: v) } else if p == .backgroundFilters { effects = .with(effects, background: v) }
            case .contents(let v): if p == .contents { contents = v } else if p == .path { shape.path = nil } else if p == .shadowPath { shadowPath = nil }
            }
        }
    }
}

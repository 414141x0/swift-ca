// CA/Transform3D.swift
// Turning, moving and scaling in space.

public import CG
internal import Timing

/// A matrix that a point (x, y, z, 1) is multiplied with from the left.
nonisolated public struct CATransform3D: Equatable, BitwiseCopyable, Sendable {
    public var m11, m12, m13, m14: CGFloat
    public var m21, m22, m23, m24: CGFloat
    public var m31, m32, m33, m34: CGFloat
    public var m41, m42, m43, m44: CGFloat

    /// All zeros, as in C. Start from ``identity``.
    @inlinable public init() { self.init(rows: .zero, .zero, .zero, .zero) }
    @inlinable public init(
        m11: CGFloat, m12: CGFloat, m13: CGFloat, m14: CGFloat, m21: CGFloat, m22: CGFloat, m23: CGFloat, m24: CGFloat,
        m31: CGFloat, m32: CGFloat, m33: CGFloat, m34: CGFloat, m41: CGFloat, m42: CGFloat, m43: CGFloat, m44: CGFloat
    ) {
        self.init(rows: SIMD4(m11, m12, m13, m14), SIMD4(m21, m22, m23, m24), SIMD4(m31, m32, m33, m34), SIMD4(m41, m42, m43, m44))
    }
    @inlinable init(rows a: SIMD4<Double>, _ b: SIMD4<Double>, _ c: SIMD4<Double>, _ d: SIMD4<Double>) {
        m11 = a.x; m12 = a.y; m13 = a.z; m14 = a.w; m21 = b.x; m22 = b.y; m23 = b.z; m24 = b.w
        m31 = c.x; m32 = c.y; m33 = c.z; m34 = c.w; m41 = d.x; m42 = d.y; m43 = d.z; m44 = d.w
    }
    @inlinable var rows: (SIMD4<Double>, SIMD4<Double>, SIMD4<Double>, SIMD4<Double>) {
        (SIMD4(m11, m12, m13, m14), SIMD4(m21, m22, m23, m24), SIMD4(m31, m32, m33, m34), SIMD4(m41, m42, m43, m44))
    }

    public static let identity = CATransform3D(rows: SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
    @inlinable public var isIdentity: Bool { self == .identity }

    @inlinable public static func translation(x: CGFloat, y: CGFloat, z: CGFloat = 0) -> Self { var t = identity; t.m41 = x; t.m42 = y; t.m43 = z; return t }
    @inlinable public static func scale(x: CGFloat, y: CGFloat, z: CGFloat = 1) -> Self { var t = identity; t.m11 = x; t.m22 = y; t.m33 = z; return t }
    /// Turned around an axis, in radians. An axis without a length turns nothing.
    public static func rotation(_ angle: CGFloat, x: CGFloat, y: CGFloat, z: CGFloat) -> Self {
        let length = (x * x + y * y + z * z).squareRoot()
        if length == 0 { return .identity }
        let (s, c) = sineAndCosine(angle), a = x / length, b = y / length, d = z / length, k = 1 - c
        return CATransform3D(
            rows: SIMD4(a * a * k + c, a * b * k + d * s, a * d * k - b * s, 0), SIMD4(a * b * k - d * s, b * b * k + c, b * d * k + a * s, 0),
            SIMD4(a * d * k + b * s, b * d * k - a * s, d * d * k + c, 0), SIMD4(0, 0, 0, 1))
    }

    /// First this one, then the other.
    public func concatenating(_ t: Self) -> Self {
        let (a, b, c, d) = t.rows
        // Term by term: as one expression, this takes the compiler forever.
        @inline(__always) func times(_ r: SIMD4<Double>) -> SIMD4<Double> { var v = a * r.x; v += b * r.y; v += c * r.z; v += d * r.w; return v }
        let r = rows
        return CATransform3D(rows: times(r.0), times(r.1), times(r.2), times(r.3))
    }
    /// The way back, or itself if there is none.
    public var inverted: Self {
        var a = [rows.0, rows.1, rows.2, rows.3], b = [Self.identity.rows.0, Self.identity.rows.1, Self.identity.rows.2, Self.identity.rows.3]
        for c in 0..<4 {
            var p = c
            for i in c..<4 where a[i][c].magnitude > a[p][c].magnitude { p = i }
            if a[p][c].magnitude < 1e-12 { return self }
            a.swapAt(p, c); b.swapAt(p, c)
            let f = 1 / a[c][c]
            a[c] *= f; b[c] *= f
            for i in 0..<4 where i != c { let k = a[i][c]; a[i] -= a[c] * k; b[i] -= b[c] * k }
        }
        return CATransform3D(rows: b[0], b[1], b[2], b[3])
    }

    /// Whether it stays within the plane.
    public var isAffine: Bool { m13 == 0 && m14 == 0 && m23 == 0 && m24 == 0 && m31 == 0 && m32 == 0 && m33 == 1 && m34 == 0 && m43 == 0 && m44 == 1 }
    public init(_ t: CGAffineTransform) { self.init(rows: SIMD4(t.a, t.b, 0, 0), SIMD4(t.c, t.d, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(t.tx, t.ty, 0, 1)) }
    /// What it does within the plane.
    public var affineTransform: CGAffineTransform { CGAffineTransform(a: m11, b: m12, c: m21, d: m22, tx: m41, ty: m42) }
}

// The same as functions, as in C.
nonisolated public let CATransform3DIdentity = CATransform3D.identity
nonisolated public func CATransform3DIsIdentity(_ t: CATransform3D) -> Bool { t.isIdentity }
nonisolated public func CATransform3DEqualToTransform(_ a: CATransform3D, _ b: CATransform3D) -> Bool { a == b }
nonisolated public func CATransform3DMakeTranslation(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { .translation(x: x, y: y, z: z) }
nonisolated public func CATransform3DMakeScale(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { .scale(x: x, y: y, z: z) }
nonisolated public func CATransform3DMakeRotation(_ angle: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { .rotation(angle, x: x, y: y, z: z) }
nonisolated public func CATransform3DTranslate(_ t: CATransform3D, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { CATransform3D.translation(x: x, y: y, z: z).concatenating(t) }
nonisolated public func CATransform3DScale(_ t: CATransform3D, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { CATransform3D.scale(x: x, y: y, z: z).concatenating(t) }
nonisolated public func CATransform3DRotate(_ t: CATransform3D, _ angle: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D { CATransform3D.rotation(angle, x: x, y: y, z: z).concatenating(t) }
nonisolated public func CATransform3DConcat(_ a: CATransform3D, _ b: CATransform3D) -> CATransform3D { a.concatenating(b) }
nonisolated public func CATransform3DInvert(_ t: CATransform3D) -> CATransform3D { t.inverted }
nonisolated public func CATransform3DMakeAffineTransform(_ m: CGAffineTransform) -> CATransform3D { CATransform3D(m) }
nonisolated public func CATransform3DIsAffine(_ t: CATransform3D) -> Bool { t.isAffine }
nonisolated public func CATransform3DGetAffineTransform(_ t: CATransform3D) -> CGAffineTransform { t.affineTransform }

/// What a transform is made of. Between two transforms, these are what changes evenly: halfway between two angles is an angle, and not something flat.
nonisolated struct Parts {
    var translation = SIMD3<Double>.zero, scale = SIMD3<Double>(repeating: 1)
    /// How much x follows y, x follows z, and y follows z.
    var skew = SIMD3<Double>.zero
    var perspective = SIMD4<Double>(0, 0, 0, 1)
    /// How it is turned, as a quaternion.
    var turn = SIMD4<Double>(0, 0, 0, 1)

    init?(_ t: CATransform3D) {
        guard t.m44 != 0 else { return nil }
        let r = t.rows, k = 1 / t.m44
        if t.m14 != 0 || t.m24 != 0 || t.m34 != 0 {
            var plain = t
            plain.m14 = 0; plain.m24 = 0; plain.m34 = 0; plain.m44 = 1
            let back = plain.inverted, w = SIMD4(t.m14, t.m24, t.m34, t.m44) * k, b = back.rows
            perspective = SIMD4((b.0 * w).sum(), (b.1 * w).sum(), (b.2 * w).sum(), (b.3 * w).sum())
        }
        translation = SIMD3(t.m41, t.m42, t.m43) * k
        var x = SIMD3(r.0.x, r.0.y, r.0.z) * k, y = SIMD3(r.1.x, r.1.y, r.1.z) * k, z = SIMD3(r.2.x, r.2.y, r.2.z) * k
        func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
        // Upright on each other, one after the other. What that takes is the skew.
        scale.x = length(x); if scale.x == 0 { return nil }
        x /= scale.x
        skew.x = (x * y).sum(); y -= x * skew.x
        scale.y = length(y); if scale.y == 0 { return nil }
        y /= scale.y; skew.x /= scale.y
        skew.y = (x * z).sum(); z -= x * skew.y; skew.z = (y * z).sum(); z -= y * skew.z
        scale.z = length(z); if scale.z == 0 { return nil }
        z /= scale.z; skew.y /= scale.z; skew.z /= scale.z
        let across = SIMD3(y.y * z.z - y.z * z.y, y.z * z.x - y.x * z.z, y.x * z.y - y.y * z.x)
        if (x * across).sum() < 0 { scale = -scale; x = -x; y = -y; z = -z }
        let trace = x.x + y.y + z.z
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            turn = SIMD4((y.z - z.y) / s, (z.x - x.z) / s, (x.y - y.x) / s, s / 4)
        } else if x.x > y.y && x.x > z.z {
            let s = (1 + x.x - y.y - z.z).squareRoot() * 2
            turn = SIMD4(s / 4, (y.x + x.y) / s, (z.x + x.z) / s, (y.z - z.y) / s)
        } else if y.y > z.z {
            let s = (1 + y.y - x.x - z.z).squareRoot() * 2
            turn = SIMD4((y.x + x.y) / s, s / 4, (z.y + y.z) / s, (z.x - x.z) / s)
        } else {
            let s = (1 + z.z - x.x - y.y).squareRoot() * 2
            turn = SIMD4((z.x + x.z) / s, (z.y + y.z) / s, s / 4, (x.y - y.x) / s)
        }
    }

    var transform: CATransform3D {
        let q = turn, a = q.x * q.x, b = q.y * q.y, c = q.z * q.z, ab = q.x * q.y, ac = q.x * q.z, bc = q.y * q.z, aw = q.x * q.w, bw = q.y * q.w, cw = q.z * q.w
        var t = CATransform3D(
            rows: SIMD4(1 - 2 * (b + c), 2 * (ab + cw), 2 * (ac - bw), 0), SIMD4(2 * (ab - cw), 1 - 2 * (a + c), 2 * (bc + aw), 0),
            SIMD4(2 * (ac + bw), 2 * (bc - aw), 1 - 2 * (a + b), 0), SIMD4(0, 0, 0, 1))
        var shear = CATransform3D.identity
        shear.m21 = skew.x; shear.m31 = skew.y; shear.m32 = skew.z
        t = CATransform3D.scale(x: scale.x, y: scale.y, z: scale.z).concatenating(shear.concatenating(t))
        t.m41 = translation.x; t.m42 = translation.y; t.m43 = translation.z
        if perspective != SIMD4(0, 0, 0, 1) {
            var p = CATransform3D.identity
            p.m14 = perspective.x; p.m24 = perspective.y; p.m34 = perspective.z; p.m44 = perspective.w
            t = t.concatenating(p)
        }
        return t
    }

    /// The angles around x, y and z that turn it this way, one after the other in the order z, y, x.
    var angles: SIMD3<Double> {
        let q = turn, s = 2 * (q.w * q.y - q.z * q.x)
        return SIMD3(
            angle(x: 1 - 2 * (q.x * q.x + q.y * q.y), y: 2 * (q.w * q.x + q.y * q.z)), angle(x: max(1 - s * s, 0).squareRoot(), y: s),
            angle(x: 1 - 2 * (q.y * q.y + q.z * q.z), y: 2 * (q.w * q.z + q.x * q.y)))
    }
    mutating func turn(to a: SIMD3<Double>) {
        let (sx, cx) = sineAndCosine(a.x / 2), (sy, cy) = sineAndCosine(a.y / 2), (sz, cz) = sineAndCosine(a.z / 2)
        turn = SIMD4(sx * cy * cz - cx * sy * sz, cx * sy * cz + sx * cy * sz, cx * cy * sz - sx * sy * cz, cx * cy * cz + sx * sy * sz)
    }

    static func between(_ a: Parts, _ b: Parts, _ t: Double) -> Parts {
        var r = a
        r.translation += (b.translation - a.translation) * t; r.scale += (b.scale - a.scale) * t
        r.skew += (b.skew - a.skew) * t; r.perspective += (b.perspective - a.perspective) * t
        // The short way around.
        let d = (a.turn * b.turn).sum(), to = d < 0 ? -b.turn : b.turn, c = min(d.magnitude, 1)
        if c > 0.9999 {
            r.turn += (to - a.turn) * t
        } else {
            let o = angle(x: c, y: (1 - c * c).squareRoot()), s = sineAndCosine(o).sine
            r.turn = a.turn * (sineAndCosine((1 - t) * o).sine / s) + to * (sineAndCosine(t * o).sine / s)
        }
        r.turn /= (r.turn * r.turn).sum().squareRoot()
        return r
    }
}

/// What a transform does to the plane of a layer, seen from the front: (x, y, 1) times this is (x, y, w).
nonisolated package struct Plane: Equatable, BitwiseCopyable, Sendable {
    package var x: SIMD3<Double>, y: SIMD3<Double>, o: SIMD3<Double>
    package init(x: SIMD3<Double>, y: SIMD3<Double>, o: SIMD3<Double>) { self.x = x; self.y = y; self.o = o }
    package init(_ t: CATransform3D) { x = SIMD3(t.m11, t.m12, t.m14); y = SIMD3(t.m21, t.m22, t.m24); o = SIMD3(t.m41, t.m42, t.m44) }
    package static let identity = Plane(x: SIMD3(1, 0, 0), y: SIMD3(0, 1, 0), o: SIMD3(0, 0, 1))
    package static func scale(_ k: Double) -> Plane { Plane(x: SIMD3(k, 0, 0), y: SIMD3(0, k, 0), o: SIMD3(0, 0, 1)) }

    package func concatenating(_ p: Plane) -> Plane {
        @inline(__always) func times(_ v: SIMD3<Double>) -> SIMD3<Double> { var r = p.x * v.x; r += p.y * v.y; r += p.o * v.z; return r }
        return Plane(x: times(x), y: times(y), o: times(o))
    }
    /// `nil` for what is seen from the edge.
    package var inverted: Plane? {
        func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
        let a = cross(y, o), b = cross(o, x), c = cross(x, y), d = (x * a).sum()
        if d.magnitude < 1e-12 || !d.isFinite { return nil }
        return Plane(x: SIMD3(a.x, b.x, c.x) / d, y: SIMD3(a.y, b.y, c.y) / d, o: SIMD3(a.z, b.z, c.z) / d)
    }
    package func apply(_ px: Double, _ py: Double) -> SIMD3<Double> { x * px + y * py + o }
    package func apply(_ p: CGPoint) -> CGPoint { let v = apply(p.x, p.y); return CGPoint(x: v.x / v.z, y: v.y / v.z) }
    /// Whether what is upright stays upright, and nothing gets smaller with the distance.
    package var isUpright: Bool { x.y == 0 && y.x == 0 && x.z == 0 && y.z == 0 && o.z == 1 }
    /// About how many units there are in one, at a place.
    package func scale(at p: SIMD2<Double>) -> Double {
        let v = apply(p.x, p.y), w = v.z == 0 ? 1 : v.z, q = SIMD2(v.x, v.y) / w
        let a = (SIMD2(x.x, x.y) - q * x.z) / w, b = (SIMD2(y.x, y.y) - q * y.z) / w
        return (a.x * b.y - a.y * b.x).magnitude.squareRoot()
    }
}

// CA/Effects.swift
// What happens to the picture of a layer before it is seen.

public import CG

/// What becomes of a colour: each new number is a sum of the old ones, times a row, and then `bias`. Colours aren't multiplied by their opacity.
nonisolated public struct CAColorMatrix: Equatable, Sendable {
    public var red = SIMD4<Double>(1, 0, 0, 0), green = SIMD4<Double>(0, 1, 0, 0), blue = SIMD4<Double>(0, 0, 1, 0), alpha = SIMD4<Double>(0, 0, 0, 1), bias = SIMD4<Double>.zero
    public init() {}
    public init(red: SIMD4<Double>, green: SIMD4<Double>, blue: SIMD4<Double>, alpha: SIMD4<Double> = SIMD4(0, 0, 0, 1), bias: SIMD4<Double> = .zero) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha; self.bias = bias
    }
    /// This one first, and then another.
    public func concatenating(_ o: CAColorMatrix) -> CAColorMatrix {
        func row(_ r: SIMD4<Double>) -> SIMD4<Double> { red * r.x + green * r.y + blue * r.z + alpha * r.w }
        func sum(_ r: SIMD4<Double>) -> Double { (bias * r).sum() }
        return CAColorMatrix(red: row(o.red), green: row(o.green), blue: row(o.blue), alpha: row(o.alpha), bias: o.bias + SIMD4(sum(o.red), sum(o.green), sum(o.blue), sum(o.alpha)))
    }
}

/// Changes the picture of a layer, or of what is behind it.
///
///     layer.backgroundFilters = [.gaussianBlur(radius: 20), .saturation(1.8)]
///
/// The value of a filter can be animated by its name: `backgroundFilters.gaussianBlur`.
nonisolated public struct CAFilter: Equatable, Sendable {
    package enum Kind: Equatable, Sendable {
        case blur, saturation, brightness, contrast, hue, invert
        case matrix(CAColorMatrix)
    }
    package var kind: Kind
    /// How much of it there is: a radius in points, an angle, or a factor.
    public var value: Double
    /// To find it in a key path.
    public var name: String
    private init(_ kind: Kind, _ value: Double, _ name: String) { self.kind = kind; self.value = value; self.name = name }

    /// Everything runs into what is around it. `radius` is the standard deviation, as with shadows.
    public static func gaussianBlur(radius: Double) -> CAFilter { CAFilter(.blur, radius, "gaussianBlur") }
    /// 0 is grey, 1 is as before.
    public static func saturation(_ amount: Double) -> CAFilter { CAFilter(.saturation, amount, "saturation") }
    /// Added to every colour.
    public static func brightness(_ amount: Double) -> CAFilter { CAFilter(.brightness, amount, "brightness") }
    /// How far colours are from the middle, where 1 is as before.
    public static func contrast(_ amount: Double) -> CAFilter { CAFilter(.contrast, amount, "contrast") }
    public static func hueRotation(angle: Double) -> CAFilter { CAFilter(.hue, angle, "hueRotation") }
    /// Every colour becomes its opposite, as far as `amount` says.
    public static func invert(_ amount: Double = 1) -> CAFilter { CAFilter(.invert, amount, "invert") }
    public static func multiply(_ color: CGColor) -> CAFilter {
        let c = color.parts
        return CAFilter(.matrix(CAColorMatrix(red: SIMD4(c.x, 0, 0, 0), green: SIMD4(0, c.y, 0, 0), blue: SIMD4(0, 0, c.z, 0), alpha: SIMD4(0, 0, 0, c.w))), 1, "multiply")
    }
    /// Any other change of colours. `value` says how much of it there is.
    public static func colorMatrix(_ m: CAColorMatrix) -> CAFilter { CAFilter(.matrix(m), 1, "colorMatrix") }

    /// What it does to colours, or `nil` if it needs more than one of them.
    package var matrix: CAColorMatrix? {
        let v = value
        func grey(_ w: SIMD3<Double>, _ k: Double) -> CAColorMatrix {
            CAColorMatrix(red: SIMD4(w * (1 - k), 0) + SIMD4(k, 0, 0, 0), green: SIMD4(w * (1 - k), 0) + SIMD4(0, k, 0, 0), blue: SIMD4(w * (1 - k), 0) + SIMD4(0, 0, k, 0))
        }
        switch kind {
        case .blur: return nil
        case .saturation: return grey(SIMD3(0.2126, 0.7152, 0.0722), v)
        case .brightness: var m = CAColorMatrix(); m.bias = SIMD4(v, v, v, 0); return m
        case .contrast: return CAColorMatrix(red: SIMD4(v, 0, 0, 0), green: SIMD4(0, v, 0, 0), blue: SIMD4(0, 0, v, 0), bias: SIMD4(SIMD3(repeating: 0.5 - v / 2), 0))
        case .invert: let k = 1 - 2 * v; return CAColorMatrix(red: SIMD4(k, 0, 0, 0), green: SIMD4(0, k, 0, 0), blue: SIMD4(0, 0, k, 0), bias: SIMD4(v, v, v, 0))
        case .hue:
            // Around the axis of greys, so that they stay what they are.
            let t = CATransform3D.rotation(v, x: 0, y: 0, z: 1), c = t.m11, s = t.m12, w = SIMD3(0.213, 0.715, 0.072)
            func row(_ e: SIMD3<Double>, _ q: SIMD3<Double>) -> SIMD4<Double> { SIMD4(w + (e - w) * c + q * s, 0) }
            return CAColorMatrix(red: row(SIMD3(1, 0, 0), SIMD3(-0.213, -0.715, 0.928)), green: row(SIMD3(0, 1, 0), SIMD3(0.143, 0.140, -0.283)), blue: row(SIMD3(0, 0, 1), SIMD3(-0.787, 0.715, 0.072)))
        case .matrix(let m):
            let e = CAColorMatrix()
            func part(_ a: SIMD4<Double>, _ b: SIMD4<Double>) -> SIMD4<Double> { a + (b - a) * v }
            return CAColorMatrix(red: part(e.red, m.red), green: part(e.green, m.green), blue: part(e.blue, m.blue), alpha: part(e.alpha, m.alpha), bias: m.bias * v)
        }
    }
    /// The same, doing nothing.
    var neutral: CAFilter { var f = self; switch kind { case .saturation, .contrast: f.value = 1; default: f.value = 0 }; return f }
    /// `nil` if they aren't the same kinds of filters.
    static func between(_ a: [CAFilter], _ b: [CAFilter], _ t: Double) -> [CAFilter]? {
        guard a.count == b.count, zip(a, b).allSatisfy({ $0.kind == $1.kind }) else { return nil }
        var out = b
        for i in out.indices { out[i].value = a[i].value + (b[i].value - a[i].value) * t }
        return out
    }
    /// A short number for a name.
    static func code(_ name: some StringProtocol) -> UInt32 { name.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }
}

/// How the colours of a layer go together with those behind it.
nonisolated public struct CACompositingFilter: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    private static let all = [multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight, difference, exclusion, hue, saturation, color, luminosity, plusLighter, plusDarker]
    package var number: UInt8 { UInt8((Self.all.firstIndex(of: self) ?? -1) + 1) }
    init?(number: UInt8) { if number == 0 || number > Self.all.count { return nil }; self = Self.all[Int(number) - 1] }

    public static let multiply = Self(rawValue: "multiplyBlendMode"), screen = Self(rawValue: "screenBlendMode"), overlay = Self(rawValue: "overlayBlendMode")
    public static let darken = Self(rawValue: "darkenBlendMode"), lighten = Self(rawValue: "lightenBlendMode"), colorDodge = Self(rawValue: "colorDodgeBlendMode")
    public static let colorBurn = Self(rawValue: "colorBurnBlendMode"), softLight = Self(rawValue: "softLightBlendMode"), hardLight = Self(rawValue: "hardLightBlendMode")
    public static let difference = Self(rawValue: "differenceBlendMode"), exclusion = Self(rawValue: "exclusionBlendMode"), hue = Self(rawValue: "hueBlendMode")
    public static let saturation = Self(rawValue: "saturationBlendMode"), color = Self(rawValue: "colorBlendMode"), luminosity = Self(rawValue: "luminosityBlendMode")
    public static let plusLighter = Self(rawValue: "plusL"), plusDarker = Self(rawValue: "plusD")
}

/// What few layers have. The others need only room to say that they don't.
nonisolated package final class Effects: Sendable {
    package let filters: [CAFilter], backgroundFilters: [CAFilter], blend: UInt8, isRasterized: Bool, rasterizationScale: Double
    init(_ f: [CAFilter] = [], _ b: [CAFilter] = [], _ blend: UInt8 = 0, _ isRasterized: Bool = false, _ scale: Double = 1) {
        filters = f; backgroundFilters = b; self.blend = blend; self.isRasterized = isRasterized; rasterizationScale = scale
    }
    static func with(_ e: Effects?, filters: [CAFilter]? = nil, background: [CAFilter]? = nil, blend: UInt8? = nil, isRasterized: Bool? = nil, scale: Double? = nil) -> Effects {
        Effects(filters ?? e?.filters ?? [], background ?? e?.backgroundFilters ?? [], blend ?? e?.blend ?? 0, isRasterized ?? e?.isRasterized ?? false, scale ?? e?.rasterizationScale ?? 1)
    }
}

extension CALayer {
    /// What is done to the picture of the layer and of those in it, one after the other.
    public final var filters: [CAFilter]? {
        get { let f = node.values.effects?.filters ?? []; return f.isEmpty ? nil : f }
        set { change(.filters) { $0.effects = .with($0.effects, filters: newValue ?? []) } }
    }
    /// What is done to the picture of everything behind the layer, where the layer is. That is what is in the same tree, and in the same group if the layer it is in is translucent.
    public final var backgroundFilters: [CAFilter]? {
        get { let f = node.values.effects?.backgroundFilters ?? []; return f.isEmpty ? nil : f }
        set { change(.backgroundFilters) { $0.effects = .with($0.effects, background: newValue ?? []) } }
    }
    /// How it goes together with what is behind it. `nil` simply lies on top.
    public final var compositingFilter: CACompositingFilter? {
        get { CACompositingFilter(number: node.values.effects?.blend ?? 0) }
        set { node.values.effects = .with(node.values.effects, blend: newValue?.number ?? 0); node.mark(.values) }
    }
    /// Whether the layer and all in it are painted once and kept as a picture, for as long as nothing in it changes. It is worth it for many layers that move together.
    public final var shouldRasterize: Bool {
        get { node.values.effects?.isRasterized ?? false }
        set { node.values.effects = .with(node.values.effects, isRasterized: newValue); node.mark(.values) }
    }
    /// How many pixels that picture has in a point.
    public final var rasterizationScale: CGFloat {
        get { node.values.effects?.rasterizationScale ?? 1 }
        set { node.values.effects = .with(node.values.effects, scale: max(newValue, 1e-3)); node.mark(.values) }
    }
}

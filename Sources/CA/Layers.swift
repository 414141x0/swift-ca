// CA/Layers.swift
// Layers that show something of their own.

public import CG
internal import Raster

nonisolated public struct CAShapeLayerFillRule: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let nonZero = Self(rawValue: "non-zero"), evenOdd = Self(rawValue: "even-odd")
}
nonisolated public struct CAShapeLayerLineCap: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let butt = Self(rawValue: "butt"), round = Self(rawValue: "round"), square = Self(rawValue: "square")
}
nonisolated public struct CAShapeLayerLineJoin: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let miter = Self(rawValue: "miter"), round = Self(rawValue: "round"), bevel = Self(rawValue: "bevel")
}

/// Shows a path, sharp at any size.
open class CAShapeLayer: CALayer {
    public override init() { super.init(); node.values.kind = .shape(.init()) }
    private final var shape: LayerValues.ShapeValues { get { node.values.shape } set { node.values.shape = newValue; node.mark(.values) } }

    public final var path: CGPath? { didSet { change(.path) { $0.shape.path = path.map { CAPath($0) } } } }
    public final var fillColor: CGColor? { get { .of(shape.fill) } set { change(.fillColor) { $0.shape.fill = newValue?.parts ?? .zero } } }
    public final var strokeColor: CGColor? { get { shape.stroke.w == 0 ? nil : .of(shape.stroke) } set { change(.strokeColor) { $0.shape.stroke = newValue?.parts ?? .zero } } }
    /// Which part of the line is drawn, from 0 to 1.
    public final var strokeStart: CGFloat { get { shape.start } set { change(.strokeStart) { $0.shape.start = newValue } } }
    public final var strokeEnd: CGFloat { get { shape.end } set { change(.strokeEnd) { $0.shape.end = newValue } } }
    public final var lineWidth: CGFloat { get { shape.width } set { change(.lineWidth) { $0.shape.width = newValue } } }
    public final var miterLimit: CGFloat { get { shape.miterLimit } set { change(.miterLimit) { $0.shape.miterLimit = newValue } } }
    public final var lineDashPhase: CGFloat { get { shape.phase } set { change(.lineDashPhase) { $0.shape.phase = newValue } } }
    public final var lineDashPattern: [Double]? { get { shape.dashes.isEmpty ? nil : shape.dashes } set { shape.dashes = newValue ?? [] } }
    public final var fillRule: CAShapeLayerFillRule { get { shape.isEvenOdd ? .evenOdd : .nonZero } set { shape.isEvenOdd = newValue == .evenOdd } }
    public final var lineCap: CAShapeLayerLineCap {
        get { shape.cap == .round ? .round : shape.cap == .square ? .square : .butt }
        set { shape.cap = newValue == .round ? .round : newValue == .square ? .square : .butt }
    }
    public final var lineJoin: CAShapeLayerLineJoin {
        get { shape.join == .round ? .round : shape.join == .bevel ? .bevel : .miter }
        set { shape.join = newValue == .round ? .round : newValue == .bevel ? .bevel : .miter }
    }
}

nonisolated public struct CAGradientLayerType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let axial = Self(rawValue: "axial"), radial = Self(rawValue: "radial"), conic = Self(rawValue: "conic")
}
/// Shows colours that run into each other.
open class CAGradientLayer: CALayer {
    public override init() { super.init(); node.values.kind = .gradient(.init()) }
    public final var colors: [CGColor]? {
        get { let c = node.values.gradient.colors; return c.isEmpty ? nil : c.map { .of($0) } }
        set { change(.colors) { $0.gradient.colors = (newValue ?? []).map { $0.parts } } }
    }
    /// Where each colour is, from 0 to 1. Without them, they are equally far from each other.
    public final var locations: [Double]? {
        get { let l = node.values.gradient.locations; return l.isEmpty ? nil : l }
        set { change(.locations) { $0.gradient.locations = newValue ?? [] } }
    }
    /// From where to where it goes, from 0 to 1 in the layer.
    public final var startPoint: CGPoint { get { CGPoint(x: node.values.gradient.start.x, y: node.values.gradient.start.y) } set { change(.startPoint) { $0.gradient.start = SIMD2(newValue.x, newValue.y) } } }
    public final var endPoint: CGPoint { get { CGPoint(x: node.values.gradient.end.x, y: node.values.gradient.end.y) } set { change(.endPoint) { $0.gradient.end = SIMD2(newValue.x, newValue.y) } } }
    public final var type: CAGradientLayerType {
        get { switch node.values.gradient.shape { case .axial: .axial; case .radial: .radial; case .conic: .conic } }
        set { node.values.gradient.shape = newValue == .radial ? .radial : newValue == .conic ? .conic : .axial; node.mark(.values) }
    }
}

/// Shows what is in it several times, each a little farther, later and in another colour.
open class CAReplicatorLayer: CALayer {
    public override init() { super.init(); node.values.kind = .copies(.init()) }
    private final var copies: LayerValues.CopyValues { get { node.values.copies } set { node.values.copies = newValue; node.mark(.values) } }
    public final var instanceCount: Int { get { copies.count } set { copies.count = max(newValue, 0) } }
    public final var instanceDelay: Double { get { copies.delay } set { change(.instanceDelay) { $0.copies.delay = newValue } } }
    /// From one copy to the next, around the anchor.
    public final var instanceTransform: CATransform3D { get { copies.transform } set { change(.instanceTransform) { $0.copies.transform = newValue } } }
    public final var instanceColor: CGColor? { get { .of(copies.color) } set { change(.instanceColor) { $0.copies.color = newValue?.parts ?? SIMD4(repeating: 1) } } }
    public final var instanceRedOffset: Float { get { Float(copies.step.x) } set { change(.instanceRedOffset) { $0.copies.step.x = Double(newValue) } } }
    public final var instanceGreenOffset: Float { get { Float(copies.step.y) } set { change(.instanceGreenOffset) { $0.copies.step.y = Double(newValue) } } }
    public final var instanceBlueOffset: Float { get { Float(copies.step.z) } set { change(.instanceBlueOffset) { $0.copies.step.z = Double(newValue) } } }
    public final var instanceAlphaOffset: Float { get { Float(copies.step.w) } set { change(.instanceAlphaOffset) { $0.copies.step.w = Double(newValue) } } }
}

/// Lets the layers in it be in space, instead of flat on it. It shows nothing itself.
open class CATransformLayer: CALayer {
    public override init() { super.init(); node.values.kind = .space }
}

nonisolated public struct CAScrollLayerScrollMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let none = Self(rawValue: "none"), vertically = Self(rawValue: "vertically"), horizontally = Self(rawValue: "horizontally"), both = Self(rawValue: "both")
}
/// Shows a part of something larger.
open class CAScrollLayer: CALayer {
    public override init() { super.init(); node.values.clips = true }
    /// In which directions it can go.
    public final var scrollMode = CAScrollLayerScrollMode.both
    public final func scroll(to p: CGPoint) {
        let isX = scrollMode == .both || scrollMode == .horizontally, isY = scrollMode == .both || scrollMode == .vertically
        bounds = CGRect(origin: CGPoint(x: isX ? p.x : bounds.minX, y: isY ? p.y : bounds.minY), size: bounds.size)
    }
    /// As far as it takes to see a rectangle.
    public final func scroll(to r: CGRect) {
        let b = bounds
        scroll(to: CGPoint(x: max(min(b.minX, r.minX), r.maxX - b.width), y: max(min(b.minY, r.minY), r.maxY - b.height)))
    }
}

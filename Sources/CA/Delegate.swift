// CA/Delegate.swift
// Those who decide for a layer, without being one.

public import CG

/// What happens when something of a layer is changed.
public enum CALayerAction {
    /// What would happen if nobody had been asked.
    case standard
    /// It changes at once.
    case none
    case animation(CAAnimation)
}

/// Does for a layer what a class of its own could do.
public protocol CALayerDelegate: AnyObject {
    /// Gives the layer its picture. Without this, ``draw(_:in:)`` draws one.
    /// - Returns: Whether that has been done.
    func display(_ layer: CALayer) -> Bool
    func draw(_ layer: CALayer, in context: CGContext)
    func layoutSublayers(of layer: CALayer)
    func action(for layer: CALayer, forKey event: String) -> CALayerAction
}
extension CALayerDelegate {
    public func display(_ layer: CALayer) -> Bool { false }
    public func draw(_ layer: CALayer, in context: CGContext) {}
    public func layoutSublayers(of layer: CALayer) {}
    public func action(for layer: CALayer, forKey event: String) -> CALayerAction { .standard }
}

/// What of a layer changes with the one it is in. What isn't said stays as it is.
nonisolated public struct CAAutoresizingMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let layerMinXMargin = Self(rawValue: 1), layerWidthSizable = Self(rawValue: 2), layerMaxXMargin = Self(rawValue: 4)
    public static let layerMinYMargin = Self(rawValue: 8), layerHeightSizable = Self(rawValue: 16), layerMaxYMargin = Self(rawValue: 32)
}

/// What few layers have, and is only for the program.
final class Rare {
    var name: String?, actions: [String: CALayerAction] = [:], resizing = CAAutoresizingMask(), redrawsWhenResized = false
    var constraints: [CAConstraint] = [], layoutManager: (any CALayoutManager)?
    #if hasFeature(Embedded)
    var delegate: (any CALayerDelegate)?
    #else
    weak var delegate: (any CALayerDelegate)?
    #endif
}

extension CALayer {
    private final var rare: Rare { if let r = node.rare { return r }; let r = Rare(); node.rare = r; return r }

    public final var name: String? { get { node.rare?.name } set { rare.name = newValue } }
    /// Isn't kept by the layer, but in Embedded Swift, which has no weak references.
    public final var delegate: (any CALayerDelegate)? { get { node.rare?.delegate } set { rare.delegate = newValue } }
    /// What happens when these properties are changed, by their names.
    public final var actions: [String: CALayerAction]? { get { node.rare.flatMap { $0.actions.isEmpty ? nil : $0.actions } } set { rare.actions = newValue ?? [:] } }
    public final var needsDisplayOnBoundsChange: Bool { get { node.rare?.redrawsWhenResized ?? false } set { rare.redrawsWhenResized = newValue } }

    /// Gives the layers in it their places, after the delegate.
    public final var layoutManager: (any CALayoutManager)? { get { node.rare?.layoutManager } set { rare.layoutManager = newValue; setNeedsLayout() } }
    /// What a ``CAConstraintLayoutManager`` of the layer it is in goes by.
    public final var constraints: [CAConstraint]? {
        get { node.rare.flatMap { $0.constraints.isEmpty ? nil : $0.constraints } }
        set { rare.constraints = newValue ?? []; node.parent?.mark(.layout) }
    }
    public final func addConstraint(_ c: CAConstraint) { rare.constraints.append(c); node.parent?.mark(.layout) }

    public final var autoresizingMask: CAAutoresizingMask { get { node.rare?.resizing ?? [] } set { rare.resizing = newValue } }
    /// Called when the layer has another size.
    public final func resizeSublayers(withOldSize size: CGSize) { for c in node.children where !c.autoresizingMask.isEmpty { c.resize(withOldSuperlayerSize: size) } }
    /// Goes along with the layer that it is in, as ``autoresizingMask`` says. Several parts that can change share that by how large they are.
    public final func resize(withOldSuperlayerSize old: CGSize) {
        guard let p = node.parent else { return }
        let m = autoresizingMask, f = frame, size = p.values.bounds.highHalf
        func part(_ low: Double, _ mid: Double, _ all: Double, _ more: Double, _ flags: (Bool, Bool, Bool)) -> (Double, Double) {
            let high = all - low - mid, sum = (flags.0 ? low : 0) + (flags.1 ? mid : 0) + (flags.2 ? high : 0), n = Double((flags.0 ? 1 : 0) + (flags.1 ? 1 : 0) + (flags.2 ? 1 : 0))
            func share(_ isIn: Bool, _ v: Double) -> Double { isIn ? more * (sum != 0 ? v / sum : 1 / n) : 0 }
            return (low + share(flags.0, low), max(mid + share(flags.1, mid), 0))
        }
        let x = part(f.minX, f.width, old.width, size.x - old.width, (m.contains(.layerMinXMargin), m.contains(.layerWidthSizable), m.contains(.layerMaxXMargin)))
        let y = part(f.minY, f.height, old.height, size.y - old.height, (m.contains(.layerMinYMargin), m.contains(.layerHeightSizable), m.contains(.layerMaxYMargin)))
        frame = CGRect(x: x.0, y: y.0, width: x.1, height: y.1)
    }

    // MARK: Scrolling

    /// Which part of it is seen in the layers around it, if they end at their edges.
    public final var visibleRect: CGRect {
        var r = bounds, n = node.parent, l = [node]
        while let p = n {
            if p.values.clips {
                // From there down to here.
                var q = CGRect(p.values.bounds)
                for d in l.reversed() { q = d.fromOutside(q) }
                r = r.intersection(q)
            }
            l.append(p); n = p.parent
        }
        return r.isNull ? .zero : r
    }
    #if !hasFeature(Embedded)
    /// Scrolls the nearest ``CAScrollLayer`` around it so that a point is at its top left.
    public final func scroll(_ p: CGPoint) { if let s = scroller { s.scroll(to: convert(p, to: s)) } }
    /// Scrolls the nearest ``CAScrollLayer`` around it as far as it takes to see a rectangle.
    public final func scrollRectToVisible(_ r: CGRect) { if let s = scroller { s.scroll(to: convert(r, to: s)) } }
    private final var scroller: CAScrollLayer? {
        var l = superlayer
        while let s = l { if let found = s as? CAScrollLayer { return found }; l = s.superlayer }
        return nil
    }
    #endif
}

extension Node {
    /// From the layer around it to its own coordinates.
    func fromOutside(_ r: CGRect) -> CGRect { Self.around(Plane(parent?.values.inner.map { values.placed.concatenating($0) } ?? values.placed).inverted ?? .identity, r) }
    private static func around(_ p: Plane, _ r: CGRect) -> CGRect {
        let a = p.apply(CGPoint(x: r.minX, y: r.minY)), b = p.apply(CGPoint(x: r.maxX, y: r.minY)), c = p.apply(CGPoint(x: r.minX, y: r.maxY)), d = p.apply(CGPoint(x: r.maxX, y: r.maxY))
        let x = min(a.x, b.x, c.x, d.x), y = min(a.y, b.y, c.y, d.y)
        return CGRect(x: x, y: y, width: max(a.x, b.x, c.x, d.x) - x, height: max(a.y, b.y, c.y, d.y) - y)
    }
}

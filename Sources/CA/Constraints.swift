// CA/Constraints.swift
// Places that depend on each other.

public import CG

/// Gives the layers in a layer their places, for a layer that has no class or delegate for that.
public protocol CALayoutManager: AnyObject {
    func layoutSublayers(of layer: CALayer)
    /// The size a layer would like to have so that everything in it fits.
    func preferredSize(of layer: CALayer) -> CGSize
    /// Called when a layer needs another layout, to forget what is known about the last one.
    func invalidateLayout(of layer: CALayer)
}
extension CALayoutManager {
    public func preferredSize(of layer: CALayer) -> CGSize { layer.bounds.size }
    public func invalidateLayout(of layer: CALayer) {}
}

/// An edge, a middle or a length of a layer.
nonisolated public enum CAConstraintAttribute: Int32, Sendable {
    case minX, midX, maxX, width, minY, midY, maxY, height
}
/// Says what one attribute of a layer has to be, compared with one of another layer.
///
///     root.layoutManager = CAConstraintLayoutManager()
///     label.addConstraint(CAConstraint(attribute: .midX, relativeTo: "superlayer", attribute: .midX))
///     label.addConstraint(CAConstraint(attribute: .minY, relativeTo: "picture", attribute: .maxY, offset: 8))
nonisolated public struct CAConstraint: Hashable, Sendable {
    public let attribute: CAConstraintAttribute, sourceName: String, sourceAttribute: CAConstraintAttribute, scale: CGFloat, offset: CGFloat
    /// - Parameters:
    ///   - name: That of a layer next to this one, or `superlayer` for the one both are in.
    ///   - scale: The attribute there is multiplied by this before `offset` is added.
    public init(attribute: CAConstraintAttribute, relativeTo name: String, attribute source: CAConstraintAttribute, scale: CGFloat = 1, offset: CGFloat = 0) {
        self.attribute = attribute; sourceName = name; sourceAttribute = source; self.scale = scale; self.offset = offset
    }
}

/// Places layers as their ``CALayer/constraints`` say.
///
/// Along each axis, one constraint moves a layer, and two decide its size as well. Of more than two, the first two count. Layers that wait for each other in a
/// circle keep what they have.
public final class CAConstraintLayoutManager: CALayoutManager {
    public init() {}

    /// From where to where a layer reaches along an axis.
    private struct Extent {
        var low: Double, size: Double
        func value(_ a: Int32) -> Double { switch a & 3 { case 0: low; case 1: low + size / 2; case 2: low + size; default: size } }

        /// - Parameter known: Two attributes at most, which are different ones.
        mutating func meet(_ known: [(attribute: Int32, value: Double)]) {
            guard let a = known.first else { return }
            guard known.count > 1 else {
                switch a.attribute & 3 { case 0: low = a.value; case 1: low = a.value - size / 2; case 2: low = a.value - size; default: size = a.value }
                return
            }
            // Each attribute but the length is `low + part * size`.
            let b = known[1]
            func part(_ k: Int32) -> Double { Double(k & 3) / 2 }
            if a.attribute & 3 == 3 || b.attribute & 3 == 3 {
                let (length, other) = a.attribute & 3 == 3 ? (a, b) : (b, a)
                size = length.value; low = other.value - part(other.attribute) * size
            } else {
                size = (b.value - a.value) / (part(b.attribute) - part(a.attribute)); low = a.value - part(a.attribute) * size
            }
            if size < 0 { low += size; size = -size }
        }
    }

    public func layoutSublayers(of layer: CALayer) {
        let all = layer.node.children, b = layer.bounds
        guard all.contains(where: { !($0.constraints ?? []).isEmpty }) else { return }
        var names: [String: Int] = [:]
        for (i, l) in all.enumerated().reversed() { if let n = l.name { names[n] = i } }
        for axis: Int32 in [0, 4] {
            let outer = axis == 0 ? Extent(low: b.minX, size: b.width) : Extent(low: b.minY, size: b.height)
            var extents = all.map { l in let f = l.frame; return axis == 0 ? Extent(low: f.minX, size: f.width) : Extent(low: f.minY, size: f.height) }
            var states = [UInt8](repeating: 0, count: all.count)
            /// Finds a layer's place, after those of all it depends on.
            func place(_ i: Int) {
                if states[i] != 0 { return }
                states[i] = 1
                defer { states[i] = 2 }
                var known: [(attribute: Int32, value: Double)] = []
                for c in all[i].constraints ?? [] where c.attribute.rawValue & 4 == axis && known.count < 2 && !known.contains(where: { $0.attribute == c.attribute.rawValue }) {
                    var source: Extent
                    if c.sourceName == "superlayer" { source = outer; if c.sourceAttribute.rawValue & 4 != axis { source = axis == 0 ? Extent(low: b.minY, size: b.height) : Extent(low: b.minX, size: b.width) } } else {
                        guard let k = names[c.sourceName] else { continue }
                        if c.sourceAttribute.rawValue & 4 == axis { place(k); source = extents[k] } else { let f = all[k].frame; source = axis == 0 ? Extent(low: f.minY, size: f.height) : Extent(low: f.minX, size: f.width) }
                    }
                    known.append((c.attribute.rawValue, source.value(c.sourceAttribute.rawValue) * c.scale + c.offset))
                }
                extents[i].meet(known)
            }
            for i in all.indices {
                place(i)
                var f = all[i].frame
                if axis == 0 { f.origin.x = extents[i].low; f.size.width = extents[i].size } else { f.origin.y = extents[i].low; f.size.height = extents[i].size }
                if f != all[i].frame { all[i].frame = f }
            }
        }
    }
    public func preferredSize(of layer: CALayer) -> CGSize {
        let all = layer.node.children.map { $0.frame }, b = layer.bounds
        return CGSize(width: (all.map { $0.maxX }.max() ?? b.minX) - b.minX, height: (all.map { $0.maxY }.max() ?? b.minY) - b.minY)
    }
}

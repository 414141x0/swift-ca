// CA/TiledLayer.swift
// Pictures that are too large to be drawn at once.

public import CG

/// Draws only what is seen of it, in tiles, and again with more detail when it gets larger.
///
/// ``CALayer/draw(in:)`` is called once for each tile, with a clip around it, and a context whose matrix says how large everything becomes. A commit draws no more
/// tiles than ``CAContext/tilesPerCommit`` says, those in the middle first. What was there before stays until everything that is seen has been drawn.
open class CATiledLayer: CALayer {
    public override init() { super.init(); node.isTiled = true }

    /// How long a new tile takes to appear, in seconds.
    open class func fadeDuration() -> Double { 0.25 }
    /// How large a tile is at most, in pixels.
    public final var tileSize = CGSize(width: 256, height: 256) { didSet { if tileSize != oldValue { forget() } } }
    /// How many sizes it is drawn in, each half as large as the one before.
    public final var levelsOfDetail = 1 { didSet { node.mark(.values) } }
    /// How many of these are larger than the layer itself, each twice as large as the one before.
    public final var levelsOfDetailBias = 0 { didSet { node.mark(.values) } }

    private struct Key: Hashable { var level: Int, x: Int, y: Int }
    private final var tiles: [Key: CALayer] = [:], stale: Set<Key> = []
    /// When the last tile will be there entirely.
    private final var ready = -Double.infinity

    private final func forget() { node.backing?.sublayers = nil; tiles = [:]; stale = []; node.mark(.values) }
    /// Draws all tiles again.
    open override func display() { stale = Set(tiles.keys) }
    open override func setNeedsDisplay(_ r: CGRect) {
        for (k, t) in tiles where !t.frame.intersection(r).isEmpty { stale.insert(k) }
        if !stale.isEmpty { node.mark(.values) }
    }

    /// How many pixels there are in a point at a level.
    private final func scale(_ level: Int) -> Double { var s = Double(contentsScale); for _ in 0..<level.magnitude { s *= level > 0 ? 2 : 0.5 }; return s }

    final override func prepare(in root: CALayer, _ time: Double, _ rest: inout Int) -> Bool {
        let b = bounds, area = visibleRect.intersection(convert(root.bounds, from: root)).intersection(b)
        guard !area.isNull, !area.isEmpty, tileSize.width >= 1, tileSize.height >= 1 else { return true }
        // The smallest pictures that are still sharp.
        let need = node.plane.scale(at: SIMD2(area.midX, area.midY)) / root.node.plane.scale(at: SIMD2(root.bounds.midX, root.bounds.midY)), most = min(max(levelsOfDetailBias, 0), 24), least = most - min(max(levelsOfDetail, 1) - 1, 48)
        var level = least, power = scale(least) / Double(contentsScale)
        while level < most, power < need * 0.999 { level += 1; power *= 2 }
        let k = scale(level), side = SIMD2(tileSize.width, tileSize.height) / k
        let low = (SIMD2(area.minX, area.minY) / side).rounded(.down), high = (SIMD2(area.maxX, area.maxY) / side).rounded(.up)
        guard ((high - low).x * (high - low).y) <= 4096, low.min() > -1e9, high.max() < 1e9 else { return true }
        let xs = Int(low.x)..<Int(high.x), ys = Int(low.y)..<Int(high.y)

        let ground: CALayer
        if let have = node.backing { ground = have } else { ground = CALayer(); node.backing = ground; ground.node.parent = node; ground.node.marks.formUnion([.values, .tree]); node.mark(.tree) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if ground.bounds != b { ground.bounds = b; ground.anchorPoint = .zero; ground.position = b.origin }

        // From the middle to the edges.
        let middle = (low + high - 1) / 2
        var missing: [(key: Key, far: Double)] = []
        for y in ys { for x in xs { let key = Key(level: level, x: x, y: y); if tiles[key] == nil || stale.contains(key) { let d = SIMD2(Double(x), Double(y)) - middle; missing.append((key, (d * d).sum())) } } }
        missing.sort { $0.far < $1.far }
        for (key, _) in missing.prefix(max(rest, 0)) {
            rest -= 1
            let r = CGRect(x: Double(key.x) * side.x, y: Double(key.y) * side.y, width: side.x, height: side.y).intersection(b)
            stale.remove(key)
            let old = tiles[key], t = old ?? CALayer()
            tiles[key] = t
            t.frame = r; t.contentsScale = k
            // Next to another tile there is no soft edge, or one would see through both.
            t.edgeAntialiasingMask = [r.minX <= b.minX ? .layerLeftEdge : [], r.maxX >= b.maxX ? .layerRightEdge : [], r.minY <= b.minY ? .layerBottomEdge : [], r.maxY >= b.maxY ? .layerTopEdge : []]
            let size = SIMD2(r.width, r.height) * k, whole = size.rounded(.up)
            // What doesn't fill its last pixels.
            t.contentsRect = CGRect(x: 0, y: contentsAreFlipped() ? 1 - size.y / whole.y : 0, width: size.x / whole.x, height: size.y / whole.y)
            t.contents = picture(of: r, scale: k)
            if old == nil {
                ground.addSublayer(t)
                let fade = Self.fadeDuration()
                if fade > 0 { let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = fade; t.add(a, forKey: "fade"); ready = max(ready, time + fade) }
            }
        }
        let isComplete = missing.count <= rest || missing.allSatisfy { tiles[$0.key] != nil && !stale.contains($0.key) }, near = area.insetBy(dx: -side.x, dy: -side.y)
        // One tile around what is seen is kept, and other levels until this one is there.
        for (key, t) in tiles where key.level == level ? t.frame.intersection(near).isEmpty : isComplete && time >= ready || t.frame.intersection(area).isEmpty { t.removeFromSuperlayer(); tiles[key] = nil; stale.remove(key) }
        return isComplete
    }
}

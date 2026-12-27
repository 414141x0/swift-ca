// CA/Layer.swift
// The tree of layers.

public import CG
internal import Timing

/// What a layer is made of. Layers point at those in them and never at the one they are in, since that would keep both forever.
/// Instead these point at each other, until the layer goes away.
final class Node {
    struct Marks: OptionSet {
        let rawValue: UInt8
        /// What is new: values, which layers there are, and what has to be laid out or drawn, here or below.
        static let values = Marks(rawValue: 1), tree = Marks(rawValue: 2), layout = Marks(rawValue: 4), display = Marks(rawValue: 8), below = Marks(rawValue: 16)
    }
    var values = LayerValues(), clock = Clock(), tracks: [Track] = []
    var children: [CALayer] = [], mask: CALayer?, parent: Node?
    /// A layer behind those in it that nobody else knows of, for what is drawn in tiles.
    var backing: CALayer?, isTiled = false
    var marks: Marks = [.values, .tree]
    /// Its place in the lists of a context, and which one.
    var slot = -1, context = 0, rare: Rare?
    /// Who has made the animations, by their numbers.
    var makers: [Int: (animation: CAAnimation, completion: CATransaction.Completion?, hasStarted: Bool)] = [:], numbers = 0
    #if !hasFeature(Embedded)
    weak var layer: CALayer?
    #endif

    /// Where it is in the layer it is in, or -1 for its mask and -2 for its backing, as of the last commit. Which of those in it have something new, by that number.
    var index = 0, news: [Int] = []
    /// Whether something has changed besides its place.
    var isOther = true

    func mark(_ m: Marks, moves: Bool = false) {
        if m.contains(.values) && !moves { isOther = true }
        var n = self, m = m
        while true {
            let wasClean = n.marks.isEmpty
            n.marks.formUnion(m)
            guard wasClean, let p = n.parent else { return }
            p.news.append(n.index); n = p; m = .below
        }
    }
    /// Goes through the layers in it that have something new. All of them, if there are others than before.
    func eachNew(_ f: (CALayer) -> Void) {
        if marks.contains(.tree) {
            for c in children { f(c) }
            if let mask { f(mask) }
            if let backing { f(backing) }
        } else {
            var i = 0
            while i < news.count { if news[i] == -1 { if let mask { f(mask) } } else if news[i] == -2 { if let backing { f(backing) } } else if news[i] < children.count { f(children[news[i]]) }; i += 1 }
        }
    }
    /// From its own coordinates to those of the outermost layer's parent.
    var plane: Plane {
        var plane = Plane.identity, t = values.placed, p = parent
        while let n = p {
            if let s = n.values.inner { t = t.concatenating(s) }
            if case .space = n.values.kind { t = t.concatenating(n.values.placed) } else { plane = plane.concatenating(Plane(t)); t = n.values.placed }
            p = n.parent
        }
        return plane.concatenating(Plane(t))
    }
}

/// A rectangle that shows something, and the layers in it.
///
/// Layers are the model: they always have the values they were given last. What is seen on the way there is computed from a copy, for any time
/// and on any thread, see ``CAScene``.
///
/// Coordinates start at the top left, and y points down.
open class CALayer: CAMediaTiming {
    final let node = Node()

    public init() {
        #if !hasFeature(Embedded)
        node.layer = self
        #endif
    }
    isolated deinit { sever() }
    private final func sever() {
        for c in node.children { c.node.parent = nil }
        node.mask?.node.parent = nil; node.backing?.node.parent = nil
    }

    // MARK: Values

    /// Changes a value, and animates that if the layer is shown and nobody has forbidden it.
    final func change(_ p: Property, _ edit: (inout LayerValues) -> Void) {
        let state = CATransaction.state, isShown = node.slot >= 0 && !state.isDisabled, old = isShown ? node.values[p] : nil
        let size = p == .bounds ? bounds.size : .zero
        edit(&node.values)
        node.mark(p == .zPosition ? [.values, .tree] : p == .bounds ? [.values, .layout] : .values, moves: p.moves)
        if p == .bounds, bounds.size != size {
            if !node.children.isEmpty { resizeSublayers(withOldSize: size) }
            if needsDisplayOnBoundsChange { setNeedsDisplay() }
        }
        guard let old, let a = action(forKey: p.rawValue) else { return }
        if a.duration <= 0 { a.duration = state.duration ?? a.ownDuration; if a.duration <= 0 { a.duration = 0.25 } }
        if a.timingFunction == nil, !(a is CASpringAnimation) { a.timingFunction = state.curve ?? CAMediaTimingFunction(.standard) }
        add(a, key: p.rawValue, from: old, to: node.values[p])
    }
    /// The animation for a property that was changed. `nil` changes it at once.
    ///
    /// Its values are filled in, unless it has some. This one lets everything fade and move over a quarter of a second.
    open func action(forKey key: String) -> CAAnimation? {
        if let r = node.rare {
            for a in [r.delegate?.action(for: self, forKey: key), r.actions[key]] { switch a { case .animation(let a): return a; case CALayerAction.none?: return nil; default: break } }
        }
        return Self.defaultAction(forKey: key)
    }
    /// What a key path of a new layer leads to.
    open class func defaultValue(forKey key: String) -> CAValue? { Target(key)?.value(in: LayerValues()) }
    /// The animation for a property that nobody has said anything about.
    open class func defaultAction(forKey key: String) -> CAAnimation? {
        switch Property(rawValue: key) {
        case nil, .contents, .contentsScale, .masksToBounds, .doubleSided, .instanceCount: nil
        default: CABasicAnimation(keyPath: key)
        }
    }

    public final var bounds: CGRect { get { CGRect(node.values.bounds) } set { if newValue != bounds { change(.bounds) { $0.bounds = newValue.standardized.vector } } } }
    /// Where the anchor is, in the layer that this one is in.
    public final var position: CGPoint { get { CGPoint(x: node.values.position.x, y: node.values.position.y) } set { if newValue != position { change(.position) { $0.position = SIMD2(newValue.x, newValue.y) } } } }
    public final var zPosition: CGFloat { get { node.values.z } set { change(.zPosition) { $0.z = newValue } } }
    /// The point that stays where it is when the layer is turned or gets larger, from 0 to 1.
    public final var anchorPoint: CGPoint { get { CGPoint(x: node.values.anchor.x, y: node.values.anchor.y) } set { change(.anchorPoint) { $0.anchor = SIMD2(newValue.x, newValue.y) } } }
    public final var anchorPointZ: CGFloat { get { node.values.anchorZ } set { change(.anchorPointZ) { $0.anchorZ = newValue } } }
    public final var transform: CATransform3D { get { node.values.transform } set { change(.transform) { $0.transform = newValue } } }
    /// What happens to the layers in it, around its anchor. Perspective goes here: `m34 = -1 / distance`.
    public final var sublayerTransform: CATransform3D { get { node.values.sublayerTransform } set { change(.sublayerTransform) { $0.sublayerTransform = newValue } } }
    public final func affineTransform() -> CGAffineTransform { transform.affineTransform }
    public final func setAffineTransform(_ m: CGAffineTransform) { transform = CATransform3D(m) }
    /// Whether y points the other way in it: up, with 0 at the bottom, unless it is in another such layer. Pictures stay upright.
    public final var isGeometryFlipped: Bool { get { node.values.isFlipped } set { node.values.isFlipped = newValue; node.mark(.values) } }
    /// Whether y points up in it, because of the layer itself and all around it.
    public final func contentsAreFlipped() -> Bool { var isUp = false, n: Node? = node; while let m = n { isUp = isUp != m.values.isFlipped; n = m.parent }; return isUp }
    /// The rectangle around it, in the layer that it is in.
    public final var frame: CGRect {
        get {
            let p = Plane(node.values.placed), b = bounds, all = [p.apply(CGPoint(x: b.minX, y: b.minY)), p.apply(CGPoint(x: b.maxX, y: b.minY)), p.apply(CGPoint(x: b.minX, y: b.maxY)), p.apply(CGPoint(x: b.maxX, y: b.maxY))]
            var low = all[0], high = all[0]
            for q in all { low = CGPoint(x: min(low.x, q.x), y: min(low.y, q.y)); high = CGPoint(x: max(high.x, q.x), y: max(high.y, q.y)) }
            return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
        }
        set {
            let r = newValue.standardized, m = transform.affineTransform, d = m.a * m.d - m.b * m.c
            var size = r.size
            if !transform.isIdentity && d != 0 { size = CGSize(width: ((m.d * r.width - m.c * r.height) / d).magnitude, height: ((m.a * r.height - m.b * r.width) / d).magnitude) }
            bounds = CGRect(origin: bounds.origin, size: size)
            position = CGPoint(x: r.minX + r.width * anchorPoint.x, y: r.minY + r.height * anchorPoint.y)
        }
    }

    public final var opacity: Float { get { Float(node.values.opacity) } set { change(.opacity) { $0.opacity = Double(newValue) } } }
    /// Whether it and what is in it become translucent as a whole, and not each layer for itself.
    public final var allowsGroupOpacity: Bool { get { node.values.groupsOpacity } set { node.values.groupsOpacity = newValue; node.mark(.values) } }
    public final var isHidden: Bool { get { node.values.isHidden } set { change(.hidden) { $0.isHidden = newValue } } }
    public final var isDoubleSided: Bool { get { node.values.isDoubleSided } set { change(.doubleSided) { $0.isDoubleSided = newValue } } }
    /// Whether what is in it ends at its edge.
    public final var masksToBounds: Bool { get { node.values.clips } set { change(.masksToBounds) { $0.clips = newValue } } }
    /// Which edges are soft where they fall between two pixels. Two layers that lie side by side have none between them.
    public final var edgeAntialiasingMask: CAEdgeAntialiasingMask { get { node.values.softEdges } set { node.values.softEdges = newValue; node.mark(.values) } }
    public final var backgroundColor: CGColor? { get { node.values.background.w == 0 ? nil : .of(node.values.background) } set { change(.backgroundColor) { $0.background = newValue?.parts ?? .zero } } }
    public final var borderColor: CGColor? { get { .of(node.values.border) } set { change(.borderColor) { $0.border = newValue?.parts ?? .zero } } }
    public final var borderWidth: CGFloat { get { node.values.borderWidth } set { change(.borderWidth) { $0.borderWidth = max(newValue, 0) } } }
    public final var cornerRadius: CGFloat { get { node.values.radius } set { change(.cornerRadius) { $0.radius = max(newValue, 0) } } }
    public final var cornerCurve: CALayerCornerCurve { get { node.values.isContinuous ? .continuous : .circular } set { node.values.isContinuous = newValue == .continuous; node.mark(.values) } }
    /// How many times its radius a corner reaches along the edge.
    public static func cornerCurveExpansionFactor(_ curve: CALayerCornerCurve) -> CGFloat { curve == .continuous ? 1.528665 : 1 }
    public final var maskedCorners: CACornerMask { get { node.values.corners } set { node.values.corners = newValue; node.mark(.values) } }

    public final var shadowColor: CGColor? { get { .of(node.values.shadow) } set { change(.shadowColor) { $0.shadow = newValue?.parts ?? .zero } } }
    public final var shadowOpacity: Float { get { Float(node.values.shadowOpacity) } set { change(.shadowOpacity) { $0.shadowOpacity = Double(newValue) } } }
    public final var shadowOffset: CGSize { get { CGSize(width: node.values.shadowOffset.x, height: node.values.shadowOffset.y) } set { change(.shadowOffset) { $0.shadowOffset = SIMD2(newValue.width, newValue.height) } } }
    public final var shadowRadius: CGFloat { get { node.values.shadowRadius } set { change(.shadowRadius) { $0.shadowRadius = max(newValue, 0) } } }
    /// What throws the shadow. Without one it is the layer's rectangle with its corners.
    public final var shadowPath: CGPath? { didSet { change(.shadowPath) { $0.shadowPath = shadowPath.map { CAPath($0) } } } }

    /// The picture in it.
    public final var contents: CGImage? { get { node.values.contents } set { change(.contents) { $0.contents = newValue } } }
    /// Which part of the picture is shown, from 0 to 1.
    public final var contentsRect: CGRect { get { CGRect(node.values.contentsRect) } set { change(.contentsRect) { $0.contentsRect = newValue.vector } } }
    /// The part that is stretched if the picture is resized, from 0 to 1. What is around it keeps its size.
    public final var contentsCenter: CGRect { get { CGRect(node.values.contentsCenter) } set { change(.contentsCenter) { $0.contentsCenter = newValue.vector } } }
    /// How many pixels of the picture there are in a point.
    public final var contentsScale: CGFloat { get { node.values.contentsScale } set { node.values.contentsScale = max(newValue, 1e-3); node.mark(.values) } }
    public final var contentsGravity: CALayerContentsGravity { get { node.values.gravity } set { node.values.gravity = newValue; node.mark(.values) } }
    public final var minificationFilter: CALayerContentsFilter { get { node.values.isSharpSmaller ? .nearest : .linear } set { node.values.isSharpSmaller = newValue == .nearest; node.mark(.values) } }
    public final var magnificationFilter: CALayerContentsFilter { get { node.values.isSharp ? .nearest : .linear } set { node.values.isSharp = newValue == .nearest; node.mark(.values) } }

    /// Shows a texture of the program's own.
    package final func setSurface(_ texture: (id: UInt32, address: UInt64)?, size: SIMD2<Double>) { node.values.kind = texture.map { .surface(texture: $0.id, address: $0.address, size: size) } ?? .plain; node.mark(.values) }

    /// What a key path such as `transform.rotation.z` leads to, or `nil` if it leads nowhere.
    public final func value(forKeyPath keyPath: String) -> CAValue? { Target(keyPath)?.value(in: node.values) }
    public final func setValue(_ value: any CAAnimatable, forKeyPath keyPath: String) {
        guard let t = Target(keyPath) else { return }
        change(t.property) { t.set(value.animatableValue, in: &$0) }
    }

    // MARK: Time

    private final func setClock(_ edit: (inout Clock) -> Void) { edit(&node.clock); node.mark(.values) }
    public final var beginTime: Double { get { node.clock.begin } set { setClock { $0.begin = newValue } } }
    public final var duration: Double { get { node.clock.duration } set { setClock { $0.duration = newValue } } }
    /// How fast time goes in it. 0 stops everything at ``timeOffset``.
    public final var speed: Float { get { Float(node.clock.speed) } set { setClock { $0.speed = Double(newValue) } } }
    public final var timeOffset: Double { get { node.clock.offset } set { setClock { $0.offset = newValue } } }
    public final var repeatCount: Float { get { Float(node.clock.count) } set { setClock { $0.count = Double(newValue) } } }
    public final var repeatDuration: Double { get { node.clock.total } set { setClock { $0.total = newValue } } }
    public final var autoreverses: Bool { get { node.clock.reverses } set { setClock { $0.reverses = newValue } } }
    public final var fillMode: CAMediaTimingFillMode { get { node.clock.fill } set { setClock { $0.fill = newValue } } }

    /// Time as it goes in this layer, from that of another one, or from that of the world.
    public final func convertTime(_ t: Double, from layer: CALayer?) -> Double {
        let world = layer.map { $0.convertTime(t, to: nil) } ?? t
        func down(_ n: Node) -> Double { n.clock.local(n.parent.map(down) ?? world) }
        return down(node)
    }
    public final func convertTime(_ t: Double, to layer: CALayer?) -> Double {
        var x = t, n: Node? = node
        while let m = n { x = m.clock.speed == 0 ? m.clock.begin : (x - m.clock.offset) / m.clock.speed + m.clock.begin; n = m.parent }
        return layer.map { $0.convertTime(x, from: nil) } ?? x
    }

    // MARK: Animations

    /// Starts an animation. Under the same key there is only one at a time.
    public final func add(_ animation: CAAnimation, forKey key: String?) { add(animation, key: key, from: nil, to: nil) }

    private final func add(_ animation: CAAnimation, key: String?, from: CAValue?, to: CAValue?) {
        var t = animation.track
        let state = CATransaction.state
        if t.clock.duration <= 0 { t.clock.duration = state.duration ?? 0.25 }
        if let from, case .ends(let target, var ends, let spring, let velocity) = t.action, ends.from == nil && ends.to == nil && ends.by == nil {
            ends.from = from; ends.to = to
            t.action = .ends(target, ends, spring, velocity: velocity); t.isImplicit = true
        }
        node.numbers += 1
        t.key = key; t.number = node.numbers
        state.completion?.one(1)
        node.makers[t.number] = (animation, state.completion, false)
        if t.isImplicit, let i = node.tracks.firstIndex(where: { $0.key == key }) {
            // The commit looks at the one before, to go on from there.
            end(i, finished: false)
        } else if key != nil, let i = node.tracks.firstIndex(where: { $0.key == key }) {
            end(i, finished: false)
        }
        node.tracks.append(t)
        node.mark(.values)
    }
    /// Lets go of an animation and tells those who wait for it.
    final func end(_ i: Int, finished: Bool) {
        let t = node.tracks.remove(at: i)
        node.mark(.values)
        guard let m = node.makers.removeValue(forKey: t.number) else { return }
        m.animation.delegate?.animationDidStop(m.animation, finished: finished)
        m.completion?.one(-1)
    }
    public final func removeAnimation(forKey key: String) { if let i = node.tracks.firstIndex(where: { $0.key == key }) { end(i, finished: false) } }
    public final func removeAllAnimations() { while !node.tracks.isEmpty { end(node.tracks.count - 1, finished: false) } }
    public final func animationKeys() -> [String]? { let k = node.tracks.compactMap { $0.key }; return k.isEmpty ? nil : k }
    public final func animation(forKey key: String) -> CAAnimation? { node.tracks.first { $0.key == key }.flatMap { node.makers[$0.number]?.animation } }

    /// The layer as it is seen at a time, without those in it. Changing it changes nothing.
    public final func presentation(atTime t: Double) -> CALayer {
        let l = CALayer(), now = convertTime(t, from: nil)
        l.node.values = node.values
        for a in node.tracks { a.apply(at: now, to: &l.node.values) }
        return l
    }

    // MARK: The tree

    public final var sublayers: [CALayer]? {
        get { node.children.isEmpty ? nil : node.children }
        set {
            for c in node.children { c.node.parent = nil }
            node.children = []
            for c in newValue ?? [] { addSublayer(c) }
            node.mark(.tree)
        }
    }
    #if !hasFeature(Embedded)
    /// The layer that this one is in.
    ///
    /// Not in Embedded Swift, which has no weak references.
    public final var superlayer: CALayer? { node.parent?.layer }
    #endif
    public final func addSublayer(_ layer: CALayer) { insertSublayer(layer, at: UInt32.max) }
    public final func insertSublayer(_ layer: CALayer, at index: UInt32) {
        precondition(layer !== self, "a layer can't be in itself")
        layer.removeFromSuperlayer()
        node.children.insert(layer, at: min(Int(index), node.children.count))
        layer.node.parent = node
        layer.node.marks.formUnion([.values, .tree, .below])
        node.mark([.tree, .layout])
    }
    public final func insertSublayer(_ layer: CALayer, below other: CALayer?) { insertSublayer(layer, next: other, 0) }
    public final func insertSublayer(_ layer: CALayer, above other: CALayer?) { insertSublayer(layer, next: other, 1) }
    private final func insertSublayer(_ layer: CALayer, next other: CALayer?, _ d: Int) {
        layer.removeFromSuperlayer()
        let i = other.flatMap { o in node.children.firstIndex { $0 === o } }
        insertSublayer(layer, at: i.map { UInt32($0 + d) } ?? (d == 0 ? 0 : .max))
    }
    public final func replaceSublayer(_ old: CALayer, with new: CALayer) {
        guard let i = node.children.firstIndex(where: { $0 === old }), old !== new else { return }
        insertSublayer(new, at: UInt32(i)); old.removeFromSuperlayer()
    }
    public final func removeFromSuperlayer() {
        guard let p = node.parent else { return }
        node.parent = nil
        if p.mask === self { p.mask = nil } else { p.children.removeAll { $0 === self } }
        p.mark(.tree)
    }
    /// What of this layer is seen: as much as the mask has opacity there. It lies in this layer like one of its sublayers.
    public final var mask: CALayer? {
        get { node.mask }
        set {
            node.mask?.node.parent = nil
            newValue?.removeFromSuperlayer()
            node.mask = newValue
            newValue?.node.parent = node
            newValue?.node.marks.formUnion([.values, .tree, .below])
            node.mark(.tree)
        }
    }

    // MARK: Places

    public final func convert(_ p: CGPoint, from layer: CALayer?) -> CGPoint { (node.plane.inverted ?? .identity).apply(layer.map { $0.node.plane.apply(p) } ?? p) }
    public final func convert(_ p: CGPoint, to layer: CALayer?) -> CGPoint { let q = node.plane.apply(p); return layer.map { ($0.node.plane.inverted ?? .identity).apply(q) } ?? q }
    public final func convert(_ r: CGRect, from layer: CALayer?) -> CGRect { around(r) { convert($0, from: layer) } }
    public final func convert(_ r: CGRect, to layer: CALayer?) -> CGRect { around(r) { convert($0, to: layer) } }
    private final func around(_ r: CGRect, _ f: (CGPoint) -> CGPoint) -> CGRect {
        let a = f(CGPoint(x: r.minX, y: r.minY)), b = f(CGPoint(x: r.maxX, y: r.minY)), c = f(CGPoint(x: r.minX, y: r.maxY)), d = f(CGPoint(x: r.maxX, y: r.maxY))
        let x = min(a.x, b.x, c.x, d.x), y = min(a.y, b.y, c.y, d.y)
        return CGRect(x: x, y: y, width: max(a.x, b.x, c.x, d.x) - x, height: max(a.y, b.y, c.y, d.y) - y)
    }
    open func contains(_ p: CGPoint) -> Bool { bounds.contains(p) }
    /// The layer in front at a place, which is given in the coordinates of the layer that this one is in.
    open func hitTest(_ p: CGPoint) -> CALayer? {
        guard !isHidden, let back = Plane(node.values.placed).inverted else { return nil }
        let q = back.apply(p), isInside = contains(q)
        if masksToBounds && !isInside { return nil }
        let r = node.values.inner.flatMap { Plane($0).inverted }.map { $0.apply(q) } ?? q
        for c in CAContext.sorted(node.children).reversed() { if let hit = c.hitTest(r) { return hit } }
        return isInside ? self : nil
    }

    // MARK: Layout and drawing

    public final func setNeedsLayout() { node.rare?.layoutManager?.invalidateLayout(of: self); node.mark(.layout) }
    public final func needsLayout() -> Bool { node.marks.contains(.layout) }
    public final func layoutIfNeeded() {
        if node.marks.contains(.layout) { node.marks.remove(.layout); node.marks.insert(.below); layoutSublayers() }
        node.eachNew { $0.layoutIfNeeded() }
    }
    /// Gives the layers in it their places. Called before it is shown, when its size or its layers have changed.
    open func layoutSublayers() { delegate?.layoutSublayers(of: self); layoutManager?.layoutSublayers(of: self) }
    public final func setNeedsDisplay() { node.mark(.display) }
    /// The same for a part of it. Most layers are drawn as a whole.
    open func setNeedsDisplay(_ r: CGRect) { setNeedsDisplay() }
    /// Draws what is seen of it, if it isn't drawn as a whole. Returns whether nothing is left to do.
    func prepare(in root: CALayer, _ time: Double, _ rest: inout Int) -> Bool { true }
    public final func needsDisplay() -> Bool { node.marks.contains(.display) }
    public final func displayIfNeeded() {
        if node.marks.contains(.display) { node.marks.remove(.display); node.marks.insert(.below); display() }
        node.eachNew { $0.displayIfNeeded() }
    }
    /// Gets a new picture: what ``draw(in:)`` draws, with as many pixels as ``contentsScale`` says.
    open func display() {
        if let d = delegate, d.display(self) { return }
        if let image = picture(of: bounds, scale: contentsScale) { node.values.contents = image; node.mark(.values) }
    }
    /// What ``draw(in:)`` draws in a rectangle.
    final func picture(of r: CGRect, scale k: CGFloat) -> CGImage? {
        let w = Int((r.width * k).rounded(.up)), h = Int((r.height * k).rounded(.up))
        guard w > 0, h > 0, w <= 16384, h <= 16384, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if contentsAreFlipped() { c.scaleBy(x: k, y: k) } else { c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: k, y: -k) }
        c.translateBy(x: -r.minX, y: -r.minY)
        draw(in: c)
        return c.makeImage()
    }
    /// Draws its picture. Say ``setNeedsDisplay()`` when there is another one.
    open func draw(in context: CGContext) { delegate?.draw(self, in: context) }
    /// The size it would like to have, which is the one it has unless a layer knows better.
    open func preferredFrameSize() -> CGSize { layoutManager?.preferredSize(of: self) ?? bounds.size }
}

// CARendering/Painter.swift
// From layers in space to rectangles on the screen.

import CA
import CG
import GPU
import Raster

/// What there is to paint, in the order in which it is.
struct Paint {
    enum Kind: Int { case box, border, picture, shape, gradient, shadow, group, placed, blur }
    /// Which textures a draw needs. A new draw starts when they are others.
    struct Textures: Equatable { var atlas: GPUTexture?, image: GPUTexture?, mask: GPUTexture? }
    struct Draw { var first: Int, count: Int, textures: Textures }
    struct Pass { var target: GPUTexture, area: PixelRect, draws: [Draw] = [], isContinued = false }

    /// Seven words for each instance, four for each clip, two for each stop of a gradient.
    var instances: [SIMD4<Float>] = [], clips: [SIMD4<Float>] = [], stops: [SIMD4<Float>] = []
    /// Those that are done. The one that is painted last comes last.
    var passes: [Pass] = []
    static let words = 7, clipWords = 4

    mutating func removeAll() { instances.removeAll(keepingCapacity: true); clips.removeAll(keepingCapacity: true); stops.removeAll(keepingCapacity: true); passes.removeAll(keepingCapacity: true) }
}

/// Goes through a scene and writes down what there is to paint.
struct Painter<Device: GPUDevice>: ~Copyable {
    var paint = Paint()
    var store: Store<Device>
    /// The passes that aren't done.
    var open: [Paint.Pass] = []
    /// Whether everything is painted on a texture of its own first, because something looks at what is behind it.
    var isApart = false
    init(_ store: consuming Store<Device>) { self.store = store }

    /// What a layer has from those it is in.
    struct Place {
        /// The plane of the last layer that was flat, and where it goes from there in space.
        var plane: Plane, space: CATransform3D? = nil
        var opacity = 1.0, tint = SIMD4<Double>(repeating: 1), clip = -1, time: Double
        /// How far the next layer is from where it says, on itself.
        var offset = SIMD2<Double>.zero
    }

    mutating func paint(_ scene: borrowing CAScene, atTime time: Double, on target: GPUTexture, width: Int, height: Int, scale: Double, with device: inout Device) throws(GPUError) {
        paint.removeAll()
        if scene.entries.isEmpty { return }
        open = [Paint.Pass(target: target, area: PixelRect(x: 0, y: 0, width: width, height: height))]
        isApart = false
        try layer(0, Place(plane: .scale(scale), time: time), scene, &device)
        let last = open.removeLast()
        paint.passes.append(last)
        if isApart {
            open = [Paint.Pass(target: target, area: last.area)]
            put(Picture(texture: last.target, area: last.area, size: SIMD2(Double(width), Double(height))), SIMD4(repeating: 1), clip: -1)
            paint.passes.append(open.removeLast())
        }
    }

    // MARK: Layers

    /// - Parameter isDone: Whether a transition of the layer itself has been taken care of.
    mutating func layer(_ i: Int, _ at: Place, _ scene: borrowing CAScene, _ device: inout Device, isDone: Bool = false) throws(GPUError) {
        let entry = scene.entries[i], record = scene.records[Int(entry.slot)], now = record.clock.local(at.time), v = record.values(at: now)
        if v.isHidden || v.opacity <= 0 { return }
        if !isDone, let t = record.transition(at: now) { return try transition(t.transition, t.progress, i, at, v, scene, &device) }
        var whole = at.space.map { v.placed.concatenating($0) } ?? v.placed, inside = at
        if at.offset != .zero { whole = CATransform3D.translation(x: at.offset.x, y: at.offset.y).concatenating(whole); inside.offset = .zero }
        let plane = Plane(whole).concatenating(at.plane)
        inside.time = now

        if case .space = v.kind {
            inside.space = v.inner.map { $0.concatenating(whole) } ?? whole
            inside.opacity *= v.opacity
            // What is farther away is painted first.
            var all: [(entry: Int, depth: Double)] = []
            var j = i + 1
            while j < Int(entry.end) {
                let r = scene.records[Int(scene.entries[j].slot)], t = r.values(at: r.clock.local(now)).placed.concatenating(inside.space ?? .identity), b = r.values.bounds
                all.append((j, (b.x + b.z / 2) * t.m13 + (b.y + b.w / 2) * t.m23 + t.m43)); j = Int(scene.entries[j].end)
            }
            all.sort { $0.depth < $1.depth }
            for k in all { try layer(k.entry, inside, scene, &device) }
            return
        }
        inside.plane = plane; inside.space = v.inner
        let b = v.bounds, box = Self.around(plane, b), area = open[open.count - 1].area
        let isFacing = v.isDoubleSided || Self.isFront(plane, b)
        if !isFacing { return }
        let isSeen = box.map { !$0.intersection(area).isEmpty } ?? false
        if v.clips && !isSeen { return }

        // Something as a whole: painted by itself first.
        let hasLayers = entry.end > Int32(i + 1), hasMask = hasLayers && scene.entries[i + 1].role == .mask, effects = v.effects
        let color = at.tint * (at.opacity * v.opacity), b2 = SIMD2(b.x + b.z / 2, b.y + b.w / 2)
        if let e = effects, !e.backgroundFilters.isEmpty, isSeen, let box {
            let scale = plane.scale(at: b2), part = box.intersection(area).grown(Self.reach(e.backgroundFilters, scale)).intersection(area)
            let p = try behind(part, &device), done = try filtered(p, e.backgroundFilters, scale, &device)
            put(done.picture, color, clip: clip(plane, b, v.radius, Int(v.corners.rawValue) | (v.isContinuous ? 16 : 0), in: at.clip), matrix: done.matrix)
        }
        if let e = effects, e.isRasterized, !hasMask, let stamp = Self.stamp(i, scene) {
            // The layer by itself, as if nothing were around it.
            let s = e.rasterizationScale
            var alone = Place(plane: .scale(s), time: now)
            alone.space = v.inner
            let part = content(i, v, alone, scene).grown(1)
            if part.width <= 8192 && part.height <= 8192 {
                let slot = Int(entry.slot), have = store.kept(slot, stamp, part, s)
                let texture = if let have { have } else { try store.keep(slot, stamp, part, s, &device) }
                if have == nil {
                    open.append(Paint.Pass(target: texture, area: part))
                    try content(i, v, record, .scale(s), alone, scene, true, &device)
                    paint.passes.append(open.removeLast())
                }
                let r = SIMD4<Double>(Double(part.x), Double(part.y), Double(part.width), Double(part.height))
                add(.picture, plane, r / s, color: color, other: SIMD4(0, 0, r.z, r.w), clip: at.clip, .init(image: texture))
                return
            }
        }
        let filters = effects?.filters ?? [], blend = effects?.blend ?? 0
        let isGroup = hasMask || !filters.isEmpty || blend > 0 || v.opacity < 1 && v.groupsOpacity && (hasLayers || Self.pieces(v) > 1)
        if isGroup {
            // What is just outside of the screen can still run into it.
            let scale = plane.scale(at: b2), more = Self.reach(filters, scale)
            let part = content(i, v, inside, scene).intersection(area.grown(more))
            if part.isEmpty { return }
            inside.opacity = 1; inside.tint = SIMD4(repeating: 1); inside.clip = -1
            let whole = try apart(part, &device) { [inside] (p: inout Self, device: inout Device) throws(GPUError) in try p.content(i, v, record, plane, inside, scene, isSeen, &device) }
            var mask: GPUTexture?
            if hasMask { mask = try apart(part, &device) { [inside] (p: inout Self, device: inout Device) throws(GPUError) in try p.layer(i + 1, inside, scene, &device) }.texture }
            var done = (picture: whole, matrix: CAColorMatrix?.none)
            if !filters.isEmpty {
                if let m = mask { done.picture = try apart(part, &device) { p, _ in p.put(whole, SIMD4(repeating: 1), clip: -1, mask: m) }; mask = nil }
                done = try filtered(done.picture, filters, scale, &device)
            }
            let way: Way = blend > 0 ? .blended(try behind(part, &device).texture, blend) : .over
            put(done.picture, color, clip: at.clip, mask: mask, matrix: done.matrix, way)
            return
        }
        inside.opacity *= v.opacity
        try content(i, v, record, plane, inside, scene, isSeen, &device)
    }

    private mutating func transition(_ t: Transition, _ x: Double, _ i: Int, _ at: Place, _ v: LayerValues, _ scene: borrowing CAScene, _ device: inout Device) throws(GPUError) {
        let area = open[open.count - 1].area
        if t.type == .fade {
            let new = try apart(area, &device) { (p: inout Self, device: inout Device) throws(GPUError) in try p.layer(i, at, scene, &device, isDone: true) }
            let old = try apart(area, &device) { (p: inout Self, device: inout Device) throws(GPUError) in if let b = t.before { try p.layer(0, at, b.scene, &device) } }
            return put(new, SIMD4(repeating: 1), clip: -1, .mixed(old.texture, 1 - x))
        }
        let way = switch t.subtype { case .fromRight: SIMD2(1.0, 0); case .fromTop: SIMD2(0, -1.0); case .fromBottom: SIMD2(0, 1.0); default: SIMD2(-1.0, 0) }, far = way * v.bounds.highHalf
        var new = at, old = at
        if t.type != .reveal { new.offset = far * (1 - x) }
        if t.type != .moveIn { old.offset = far * -x }
        /// What comes is clear at first, and what goes is so in the end.
        func one(_ p: inout Self, isNew: Bool, _ device: inout Device) throws(GPUError) {
            let share = min((isNew ? x : 1 - x) * 2, 1)
            func body(_ p: inout Self, _ device: inout Device) throws(GPUError) {
                if isNew { try p.layer(i, new, scene, &device, isDone: true) } else if let b = t.before { try p.layer(0, old, b.scene, &device) }
            }
            if share <= 0 { return }
            if share == 1 { return try body(&p, &device) }
            p.put(try p.apart(area, &device, body), SIMD4(repeating: share), clip: -1)
        }
        // What is revealed lies below what goes away.
        try one(&self, isNew: t.type == .reveal, &device)
        try one(&self, isNew: t.type != .reveal, &device)
    }

    /// How many things a layer paints itself.
    private static func pieces(_ v: LayerValues) -> Int {
        var n = (v.background.w > 0 ? 1 : 0) + (v.contents != nil ? 1 : 0) + (v.borderWidth > 0 && v.border.w > 0 ? 1 : 0) + (v.shadowOpacity > 0 ? 1 : 0)
        if case .shape(let s) = v.kind { n += (s.fill.w > 0 ? 1 : 0) + (s.stroke.w > 0 ? 1 : 0) }
        if case .gradient = v.kind { n += 1 }
        if case .emitter = v.kind { n += 2 }
        return n
    }
    /// The pixels around a rectangle, or `nil` if a part of it is behind the eye.
    static func around(_ p: Plane, _ r: SIMD4<Double>) -> PixelRect? {
        var low = SIMD2(repeating: Double.infinity), high = -low
        for k in 0..<4 {
            let q = p.apply(k & 1 == 0 ? r.x : r.x + r.z, k & 2 == 0 ? r.y : r.y + r.w)
            if q.z <= 1e-6 { return PixelRect(x: -1 << 20, y: -1 << 20, width: 1 << 21, height: 1 << 21) }
            let s = SIMD2(q.x, q.y) / q.z
            low = pointwiseMin(low, s); high = pointwiseMax(high, s)
        }
        let limit = SIMD2(repeating: 1e6)
        low = pointwiseMax(low, -limit).rounded(.down); high = pointwiseMin(high, limit).rounded(.up)
        if !(low.x <= high.x && low.y <= high.y) { return nil }
        return PixelRect(x: Int(low.x), y: Int(low.y), width: Int(high.x - low.x), height: Int(high.y - low.y))
    }
    /// Whether it is seen from the front.
    private static func isFront(_ p: Plane, _ r: SIMD4<Double>) -> Bool {
        let c = SIMD2(r.x + r.z / 2, r.y + r.w / 2), v = p.apply(c.x, c.y), q = SIMD2(v.x, v.y) / v.z
        let a = (SIMD2(p.x.x, p.x.y) - q * p.x.z) / v.z, b = (SIMD2(p.y.x, p.y.y) - q * p.y.z) / v.z
        return a.x * b.y - a.y * b.x >= 0
    }

    mutating func content(_ i: Int, _ v: LayerValues, _ record: LayerRecord, _ plane: Plane, _ inside: Place, _ scene: borrowing CAScene, _ isSeen: Bool, _ device: inout Device) throws(GPUError) {
        let entry = scene.entries[i], b = v.bounds, corners = Int(v.corners.rawValue) | (v.isContinuous ? 16 : 0), slot = record.id
        func shown(_ c: SIMD4<Double>, _ k: Double = 1) -> SIMD4<Double> { SIMD4(c.x * c.w, c.y * c.w, c.z * c.w, c.w) * inside.tint * (inside.opacity * k) }

        // The shadow is outside of the layer, and so nothing of it is left if that ends at its edge.
        if v.shadowOpacity > 0 && !v.clips {
            let color = shown(v.shadow, v.shadowOpacity), o = Plane(x: SIMD3(1, 0, 0), y: SIMD3(0, 1, 0), o: SIMD3(v.shadowOffset.x, v.shadowOffset.y, 1)).concatenating(plane)
            var path = v.shadowPath
            if path == nil, v.background.w == 0, case .shape(let s) = v.kind, s.fill.w > 0 { path = s.path }
            if let path {
                try shape(path.path, .nonZero, sigma: v.shadowRadius, .init(slot: slot, part: 2, version: record.version), record.changesShape, o, color, inside.clip, &device)
            } else if v.background.w > 0 || v.contents != nil {
                add(.shadow, o, b, color: color, radius: v.radius, corners: corners, more: SIMD3(v.shadowRadius, 0, 0), clip: inside.clip)
            }
        }
        if isSeen && v.background.w > 0 { add(.box, plane, b, color: shown(v.background), radius: v.radius, corners: corners, clip: inside.clip) }
        var inner = inside
        if v.clips { inner.clip = clip(plane, b, v.radius, corners, in: inside.clip) }

        if isSeen, let image = v.contents, let texture = try store.texture(image, &device) { picture(image, texture, v, plane, shown(SIMD4(repeating: 1)), inner.clip) }
        switch v.kind {
        case .gradient(let g) where isSeen && !g.colors.isEmpty:
            let first = paint.stops.count, n = g.colors.count
            for (k, c) in g.colors.enumerated() {
                let place = k < g.locations.count ? g.locations[k] : n > 1 ? Double(k) / Double(n - 1) : 0
                paint.stops.append(SIMD4<Float>(c)); paint.stops.append(SIMD4(Float(place), 0, 0, 0))
            }
            let kind: Double = switch g.shape { case .axial: 0; case .radial: 1; case .conic: 2 }
            add(.gradient, plane, b, color: shown(SIMD4(repeating: 1)), radius: v.radius, corners: corners, other: SIMD4(lowHalf: g.start, highHalf: g.end), more: SIMD3(kind, Double(first), Double(n)), clip: inner.clip)
        case .shape(let s):
            guard let path = s.path else { break }
            if s.fill.w > 0 { try shape(path.path, s.isEvenOdd ? .evenOdd : .nonZero, sigma: 0, .init(slot: slot, part: 0, version: record.version), record.changesShape, plane, shown(s.fill), inner.clip, &device) }
            if s.stroke.w > 0 && s.width > 0 && s.start < s.end {
                let style = StrokeStyle(width: Float(s.width), cap: s.cap, join: s.join, miterLimit: Float(s.miterLimit), dashes: s.dashes.map { Float($0) }, dashOffset: Float(s.phase))
                let scale = Float(max(plane.scale(at: SIMD2(b.x + b.z / 2, b.y + b.w / 2)), 1e-3)), line = path.path.part(from: s.start, to: s.end, scale: scale).stroked(style, scale: scale)
                try shape(line, .nonZero, sigma: 0, .init(slot: slot, part: 1, version: record.version), record.changesShape, plane, shown(s.stroke), inner.clip, &device)
            }
        case .emitter(let e):
            for q in e.particles(at: inside.time) {
                guard let texture = try store.texture(q.look.contents, &device) else { continue }
                let t = CATransform3D.scale(x: q.scale, y: q.scale).concatenating(.rotation(q.angle, x: 0, y: 0, z: 1)).concatenating(.translation(x: q.at.x, y: q.at.y, z: q.at.z))
                var color = shown(q.color)
                // Light that covers nothing.
                if e.order == .additive { color.w = 0 }
                add(.picture, Plane(v.inner.map { t.concatenating($0) } ?? t).concatenating(plane), SIMD4(lowHalf: q.look.size / -2, highHalf: q.look.size), color: color, other: q.look.from, clip: inner.clip, .init(image: texture))
            }
        default: break
        }

        var first = i + 1
        if first < Int(entry.end) && scene.entries[first].role == .mask { first = Int(scene.entries[first].end) }
        if first < Int(entry.end) {
            if case .copies(let c) = v.kind {
                let a = v.pivot, to = CATransform3D.translation(x: -a.x, y: -a.y), back = CATransform3D.translation(x: a.x, y: a.y)
                var t = CATransform3D.identity, color = c.color
                for k in 0..<c.count {
                    var one = inner
                    let moved = to.concatenating(t).concatenating(back)
                    one.space = inner.space.map { moved.concatenating($0) } ?? moved
                    one.time -= c.delay * Double(k)
                    let shade = pointwiseMin(pointwiseMax(color, .zero), SIMD4(repeating: 1))
                    one.tint *= SIMD4(shade.x * shade.w, shade.y * shade.w, shade.z * shade.w, shade.w)
                    try layers(first, Int(entry.end), one, scene, &device)
                    t = c.transform.concatenating(t); color += c.step
                }
            } else {
                try layers(first, Int(entry.end), inner, scene, &device)
            }
        }
        // The border lies over everything.
        if isSeen && v.borderWidth > 0 && v.border.w > 0 {
            add(.border, plane, b, color: shown(v.border), radius: v.radius, corners: corners, more: SIMD3(v.borderWidth, 0, 0), clip: inside.clip)
        }
    }
    private mutating func layers(_ first: Int, _ end: Int, _ at: Place, _ scene: borrowing CAScene, _ device: inout Device) throws(GPUError) {
        var j = first
        while j < end { try layer(j, at, scene, &device); j = Int(scene.entries[j].end) }
    }

    // MARK: What is painted

    mutating func add(
        _ kind: Paint.Kind, _ p: Plane, _ rect: SIMD4<Double>, color: SIMD4<Double>, radius: Double = 0, corners: Int = 0, other: SIMD4<Double> = .zero,
        more: SIMD3<Double> = .zero, clip: Int, _ textures: Paint.Textures = .init()
    ) {
        let n = paint.instances.count / Paint.words, last = open.count - 1
        paint.instances.append(SIMD4<Float>(SIMD4(p.x, Double(kind.rawValue)))); paint.instances.append(SIMD4<Float>(SIMD4(p.y, radius))); paint.instances.append(SIMD4<Float>(SIMD4(p.o, Double(corners))))
        paint.instances.append(SIMD4<Float>(rect)); paint.instances.append(SIMD4<Float>(color)); paint.instances.append(SIMD4<Float>(other)); paint.instances.append(SIMD4<Float>(SIMD4(more, Double(clip))))
        // What needs no texture, or only one that is there, goes into the same draw.
        if let d = open[last].draws.last, d.first + d.count == n {
            func joined(_ a: GPUTexture?, _ b: GPUTexture?) -> GPUTexture?? { a == nil ? .some(b) : b == nil || a == b ? .some(a) : nil }
            if let a = joined(d.textures.atlas, textures.atlas), let i = joined(d.textures.image, textures.image), let m = joined(d.textures.mask, textures.mask) {
                open[last].draws[open[last].draws.count - 1] = Paint.Draw(first: d.first, count: d.count + 1, textures: .init(atlas: a, image: i, mask: m))
                return
            }
        }
        open[last].draws.append(Paint.Draw(first: n, count: 1, textures: textures))
    }

    private mutating func clip(_ p: Plane, _ rect: SIMD4<Double>, _ radius: Double, _ corners: Int, in outer: Int) -> Int {
        guard let back = p.inverted else { return outer }
        let n = paint.clips.count / Paint.clipWords
        paint.clips.append(SIMD4<Float>(SIMD4(back.x, Double(outer)))); paint.clips.append(SIMD4<Float>(SIMD4(back.y, radius))); paint.clips.append(SIMD4<Float>(SIMD4(back.o, Double(corners))))
        paint.clips.append(SIMD4<Float>(rect))
        return n
    }

    private mutating func picture(_ image: CGImage, _ texture: GPUTexture, _ v: LayerValues, _ plane: Plane, _ color: SIMD4<Double>, _ clip: Int) {
        let pixels = SIMD2(Double(image.width), Double(image.height)), b = v.bounds, part = v.contentsRect
        let from = SIMD4(lowHalf: part.lowHalf * pixels, highHalf: part.highHalf * pixels), own = from.highHalf / v.contentsScale, room = b.highHalf
        if own.min() <= 0 { return }
        let (size, side) = v.fitted(own)
        let at = b.lowHalf + (room - size) * side, more = SIMD3((v.isSharp ? 1.0 : 0) + (v.isSharpSmaller ? 2 : 0), 0, 0), c = v.contentsCenter
        if c == SIMD4(0, 0, 1, 1) { add(.picture, plane, SIMD4(lowHalf: at, highHalf: size), color: color, other: from, more: more, clip: clip, .init(image: texture)); return }
        // Nine parts, of which only the middle ones are stretched.
        let low = c.lowHalf * own, high = (1 - c.lowHalf - c.highHalf) * own, k = pointwiseMin(size / pointwiseMax(low + high, SIMD2(repeating: 1e-9)), SIMD2(1, 1))
        let to = [SIMD2.zero, low * k, size - high * k, size], cut = [SIMD2.zero, c.lowHalf * from.highHalf, (c.lowHalf + c.highHalf) * from.highHalf, from.highHalf]
        for y in 0..<3 {
            for x in 0..<3 {
                let a = SIMD2(to[x].x, to[y].y), z = SIMD2(to[x + 1].x, to[y + 1].y), f = SIMD2(cut[x].x, cut[y].y), g = SIMD2(cut[x + 1].x, cut[y + 1].y)
                if z.x > a.x && z.y > a.y { add(.picture, plane, SIMD4(lowHalf: at + a, highHalf: z - a), color: color, other: SIMD4(lowHalf: from.lowHalf + f, highHalf: g - f), more: more, clip: clip, .init(image: texture)) }
            }
        }
    }

    /// Paints how much of each pixel a shape covers. Where a shape is upright it is drawn for the pixels it falls on, so that it is as sharp as can be;
    /// where it is turned, and while the layer moves, a picture of it is.
    private mutating func shape(
        _ path: Path, _ rule: FillRule, sigma: Double, _ key: Store<Device>.Key, _ changes: Bool, _ plane: Plane, _ color: SIMD4<Double>, _ clip: Int, _ device: inout Device
    ) throws(GPUError) {
        let r = path.bounds()
        if r.isEmpty || color.w <= 0 && color == .zero { return }
        var key = key
        let area = open[open.count - 1].area
        if plane.isUpright {
            let kx = plane.x.x, ky = plane.y.y, t = AffineTransform2D(xx: Float(kx), yx: 0, xy: 0, yy: Float(ky), dx: Float(plane.o.x - plane.o.x.rounded(.down)), dy: Float(plane.o.y - plane.o.y.rounded(.down)))
            let whole = SIMD2(Int(plane.o.x.rounded(.down)), Int(plane.o.y.rounded(.down))), soft = sigma * max(kx.magnitude, ky.magnitude), more = Int((soft * 3).rounded(.up))
            let all = PixelRect(around: path.bounds(t)), wide = PixelRect(x: all.x - more, y: all.y - more, width: all.width + 2 * more, height: all.height + 2 * more)
            // Only what can be seen, unless it is small.
            let seen = PixelRect(x: area.x - whole.x, y: area.y - whole.y, width: area.width, height: area.height), part = wide.width * wide.height < 1 << 18 ? wide : wide.intersection(seen)
            if part.isEmpty || wide.intersection(seen).isEmpty { return }
            key.scale = SIMD2(Float(kx), Float(ky)); key.offset = SIMD2(t.dx, t.dy); key.part4 = SIMD4(Int32(part.x), Int32(part.y), Int32(part.width), Int32(part.height))
            guard let at = try store.mask(key, changes, part, &device, { builder in Self.cover(&builder, path, t, rule, part, soft) }) else { return }
            add(.placed, .identity, SIMD4(Double(part.x + whole.x), Double(part.y + whole.y), Double(part.width), Double(part.height)), color: color, other: at.from, clip: clip, .init(atlas: at.texture))
            return
        }
        let middle = SIMD2(Double(r.minX + r.maxX) / 2, Double(r.minY + r.maxY) / 2), most = Double(max(r.width, r.height)) + 6 * sigma
        // In steps, so that what gets larger isn't drawn again in each frame.
        var k = max(plane.scale(at: middle), 1e-3), step = 1.0 / 64
        while step < k { step *= 1.25 }
        k = min(step, 2000 / max(most, 1e-6))
        let t = AffineTransform2D.scale(sx: Float(k), sy: Float(k)), more = Int((sigma * k * 3).rounded(.up)) + 1, all = PixelRect(around: path.bounds(t))
        let part = PixelRect(x: all.x - more, y: all.y - more, width: all.width + 2 * more, height: all.height + 2 * more)
        key.scale = SIMD2(repeating: Float(k)); key.isTurned = true
        guard let at = try store.mask(key, changes, part, &device, { builder in Self.cover(&builder, path, t, rule, part, sigma * k) }) else { return }
        add(.shape, plane, SIMD4(Double(part.x), Double(part.y), Double(part.width), Double(part.height)) / k, color: color, other: at.from, clip: clip, .init(atlas: at.texture))
    }

    private static func cover(_ builder: inout CoverageBuilder, _ path: Path, _ t: AffineTransform2D, _ rule: FillRule, _ part: PixelRect, _ sigma: Double) -> [UInt8] {
        builder.begin(part); builder.draw(path, t)
        let mask = builder.finish(rule)
        var all = [UInt8](repeating: 0, count: part.width * part.height)
        let r = mask.rect.intersection(part)
        for y in 0..<r.height {
            let to = (r.y + y - part.y) * part.width + r.x - part.x, from = (r.y + y - mask.rect.y) * mask.rect.width + r.x - mask.rect.x
            for x in 0..<r.width { all[to + x] = mask.pixels[from + x] }
        }
        if sigma > 0.1 { blur(&all, part.width, part.height, sigma) }
        return all
    }
    /// A normal distribution, along rows and then along columns.
    private static func blur(_ p: inout [UInt8], _ w: Int, _ h: Int, _ sigma: Double) {
        let n = Int((sigma * 3).rounded(.up))
        var weights: [Float] = [], sum: Float = 0
        for i in 0...n { let x = Double(i) / sigma, v = Float(Self.bell(x)); weights.append(v); sum += i == 0 ? v : 2 * v }
        for i in weights.indices { weights[i] /= sum }
        func pass(_ from: [Float], _ count: Int, _ step: Int, _ lines: Int, _ next: Int) -> [Float] {
            var out = [Float](repeating: 0, count: from.count)
            for l in 0..<lines {
                let base = l * next
                for i in 0..<count {
                    var v = from[base + i * step] * weights[0]
                    for k in 1...max(n, 1) where k <= n {
                        if i - k >= 0 { v += from[base + (i - k) * step] * weights[k] }
                        if i + k < count { v += from[base + (i + k) * step] * weights[k] }
                    }
                    out[base + i * step] = v
                }
            }
            return out
        }
        let rows = pass(p.map { Float($0) }, w, 1, h, w), all = pass(rows, h, w, w, 1)
        for i in p.indices { p[i] = UInt8(min(max(all[i].rounded(), 0), 255)) }
    }
    private static func bell(_ x: Double) -> Double {
        // e to the power of -x²/2, as (1 - x²/2/256)^256.
        var v = max(1 - x * x / 512, 0)
        for _ in 0..<8 { v *= v }
        return v
    }
}

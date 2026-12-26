// CARendering/Effects.swift
// What is painted apart first: groups, filters, transitions, and layers that are kept as pictures.

import CA
import CG
import GPU
import Raster

extension Painter {
    /// Something that has been painted already: which pixels it covers, and where it is in its texture, which may have fewer of them.
    struct Picture { var texture: GPUTexture, area: PixelRect, size: SIMD2<Double> }
    /// How a picture is put on what is there. In the shader these are bits.
    enum Way { case over, mixed(GPUTexture, Double), blended(GPUTexture, UInt8) }

    mutating func put(_ p: Picture, _ color: SIMD4<Double>, clip: Int, mask: GPUTexture? = nil, matrix: CAColorMatrix? = nil, _ way: Way = .over) {
        var bits = mask == nil ? 0.0 : 1, place = 0.0, more = 0.0, other: GPUTexture?
        if let m = matrix {
            bits += 2; place = Double(paint.stops.count)
            for r in [m.red, m.green, m.blue, m.alpha, m.bias] { paint.stops.append(SIMD4<Float>(r)) }
        }
        switch way {
        case .over: break
        case .mixed(let t, let share): bits += 4; more = share; other = t
        case .blended(let t, let mode): bits += 8; more = Double(mode); other = t
        }
        let r = SIMD4<Double>(Double(p.area.x), Double(p.area.y), Double(p.area.width), Double(p.area.height))
        add(.group, .identity, r, color: color, other: SIMD4(lowHalf: .zero, highHalf: p.size), more: SIMD3(bits, place, more), clip: clip, .init(atlas: other, image: p.texture, mask: mask))
    }

    /// Paints something on a texture of its own.
    mutating func apart(_ area: PixelRect, _ device: inout Device, _ body: (inout Self, inout Device) throws(GPUError) -> Void) throws(GPUError) -> Picture {
        let t = try store.canvas(area.width, area.height, &device)
        open.append(Paint.Pass(target: t, area: area))
        try body(&self, &device)
        paint.passes.append(open.removeLast())
        return Picture(texture: t, area: area, size: SIMD2(Double(area.width), Double(area.height)))
    }

    /// What has been painted until now, in a part of it.
    mutating func behind(_ area: PixelRect, _ device: inout Device) throws(GPUError) -> Picture {
        let k = open.count - 1
        if k == 0 && !isApart {
            // Nobody knows what the last target is, or whether it can be read.
            isApart = true
            open[0].target = try store.canvas(open[0].area.width, open[0].area.height, &device)
        }
        let from = open[k]
        paint.passes.append(from)
        open[k].draws = []; open[k].isContinued = true
        return try apart(area, &device) { p, _ in
            let a = from.area
            p.put(Picture(texture: from.target, area: a, size: SIMD2(Double(a.width), Double(a.height))), SIMD4(repeating: 1), clip: -1)
        }
    }

    /// One filter after the other. Several that only change colours are one.
    /// - Returns: The last change of colours isn't in the picture yet.
    mutating func filtered(_ p: Picture, _ filters: [CAFilter], _ scale: Double, _ device: inout Device) throws(GPUError) -> (picture: Picture, matrix: CAColorMatrix?) {
        var p = p, matrix: CAColorMatrix?
        for f in filters {
            if let m = f.matrix { matrix = matrix.map { $0.concatenating(m) } ?? m; continue }
            if f.value * scale < 0.1 { continue }
            if let m = matrix {
                let q = p
                p = try apart(p.area, &device) { s, _ in s.put(q, SIMD4(repeating: 1), clip: -1, matrix: m) }
                matrix = nil
            }
            p = try blurred(p, f.value * scale, &device)
        }
        return (p, matrix)
    }
    /// A soft picture needs fewer pixels, and then a few looks around are enough however soft it is.
    private mutating func blurred(_ p: Picture, _ sigma: Double, _ device: inout Device) throws(GPUError) -> Picture {
        var now = p, spread = sigma * sigma, w = p.area.width, h = p.area.height
        func whole(_ w: Int, _ h: Int) -> SIMD4<Double> { SIMD4(0, 0, Double(w), Double(h)) }
        while spread > 16 && w > 1 && h > 1 {
            w = (w + 1) / 2; h = (h + 1) / 2
            let q = now
            var next = try apart(PixelRect(x: 0, y: 0, width: w, height: h), &device) { s, _ in
                s.add(.group, .identity, whole(w, h), color: SIMD4(repeating: 1), other: whole(w * 2, h * 2), clip: -1, .init(image: q.texture))
            }
            next.area = p.area; next.size = now.size / 2; now = next
            // Four pixels together are a little soft already.
            spread = (spread - 0.25) / 4
        }
        for d in [SIMD2(1.0, 0), SIMD2(0, 1.0)] {
            let q = now
            now.texture = try apart(PixelRect(x: 0, y: 0, width: w, height: h), &device) { s, _ in
                s.add(.blur, .identity, whole(w, h), color: SIMD4(repeating: 1), other: whole(w, h), more: SIMD3(spread.squareRoot(), d.x, d.y), clip: -1, .init(image: q.texture))
            }.texture
        }
        return now
    }

    // MARK: How far it goes

    /// How many pixels a list of filters adds to each side.
    static func reach(_ f: [CAFilter], _ scale: Double) -> Int { Int((f.reduce(0) { $0 + ($1.matrix == nil ? $1.value * 3 : 0) } * scale).rounded(.up)) }

    /// The pixels that a layer and those in it can cover. `everywhere` if nobody can say.
    func extent(_ i: Int, _ at: Place, _ scene: borrowing CAScene) -> PixelRect {
        let record = scene.records[Int(scene.entries[i].slot)], now = record.clock.local(at.time), v = record.values(at: now)
        if v.isHidden || v.opacity <= 0 { return .zero }
        if record.transition(at: now) != nil { return Self.everywhere }
        let whole = at.space.map { v.placed.concatenating($0) } ?? v.placed
        var inside = at
        inside.time = now
        if case .space = v.kind { inside.space = v.inner.map { $0.concatenating(whole) } ?? whole; return children(i, inside, scene) }
        inside.plane = Plane(whole).concatenating(at.plane); inside.space = v.inner
        return content(i, v, inside, scene)
    }
    func children(_ i: Int, _ at: Place, _ scene: borrowing CAScene) -> PixelRect {
        var all = PixelRect.zero, j = i + 1
        while j < Int(scene.entries[i].end) {
            if scene.entries[j].role != .mask { all = all.union(extent(j, at, scene)) }
            j = Int(scene.entries[j].end)
        }
        return all
    }
    /// - Parameter inside: With the plane of the layer itself.
    func content(_ i: Int, _ v: LayerValues, _ inside: Place, _ scene: borrowing CAScene) -> PixelRect {
        let b = v.bounds, p = inside.plane
        guard var all = Self.around(p, b) else { return .zero }
        let scale = p.scale(at: SIMD2(b.x + b.z / 2, b.y + b.w / 2))
        if !v.clips {
            func add(_ r: Rect2D, _ more: Double) { if let q = Self.around(p, SIMD4(Double(r.minX) - more, Double(r.minY) - more, Double(r.width) + 2 * more, Double(r.height) + 2 * more)) { all = all.union(q) } }
            if case .shape(let s) = v.kind, let path = s.path { add(path.path.bounds(), s.stroke.w > 0 ? s.width / 2 * (s.join == .miter ? max(s.miterLimit, 1.5) : 1.5) : 0) }
            if v.shadowOpacity > 0 {
                let far = v.shadowRadius * 3 + max(v.shadowOffset.x.magnitude, v.shadowOffset.y.magnitude)
                add(Rect2D(minX: Float(b.x), minY: Float(b.y), maxX: Float(b.x + b.z), maxY: Float(b.y + b.w)), far)
                if let s = v.shadowPath { add(s.path.bounds(), far) }
                if case .shape(let s) = v.kind, let path = s.path { add(path.path.bounds(), far) }
            }
            switch v.kind { case .copies, .emitter: return Self.everywhere; default: all = all.union(children(i, inside, scene)) }
        }
        return all.grown(Self.reach(v.effects?.filters ?? [], scale))
    }
    static var everywhere: PixelRect { PixelRect(x: -1 << 20, y: -1 << 20, width: 1 << 21, height: 1 << 21) }

    // MARK: Kept pictures

    /// Something about a layer and all in it that is another number if any of that has changed. `nil` if something is on its way.
    static func stamp(_ i: Int, _ scene: borrowing CAScene) -> SIMD2<Int>? {
        var last = 0
        for j in i..<Int(scene.entries[i].end) {
            let r = scene.records[Int(scene.entries[j].slot)]
            if !r.tracks.isEmpty && (j > i || !r.tracks.allSatisfy { $0.onlyMoves }) || r.values.effects.map({ !$0.backgroundFilters.isEmpty || j > i && $0.blend != 0 }) ?? false { return nil }
            if case .emitter = r.values.kind { return nil }
            // Where the layer itself is makes no difference.
            if j > i || r.tracks.isEmpty { last = max(last, r.look) }
        }
        return SIMD2(scene.tree, last)
    }
}

extension PixelRect {
    func grown(_ n: Int) -> PixelRect { isEmpty || n == 0 ? self : PixelRect(x: x - n, y: y - n, width: width + 2 * n, height: height + 2 * n) }
}

// CA/Drawing.swift
// A layer on paper: into a context, without a GPU.

public import CG
package import Raster
internal import Timing

extension CALayer {
    /// Draws the layer and all in it as they are now, without animations, with its bounds where they say in the context, whose y has to point down.
    ///
    /// Everything stays flat: perspective, filters and particles aren't drawn.
    public final func render(in c: CGContext) { render(c, SIMD4(repeating: 1), contentsAreFlipped()) }

    /// - Parameter tint: All colours are multiplied by it. Of pictures, only the opacity is.
    private final func render(_ c: CGContext, _ tint: SIMD4<Double>, _ isUp: Bool) {
        let v = node.values
        var tint = tint
        func shown(_ color: SIMD4<Double>) -> CGColor { .of(color * tint) }
        if v.isHidden || v.opacity <= 0 { return }
        c.saveGState()
        defer { c.restoreGState() }
        let isWhole = node.mask != nil || v.effects?.blend ?? 0 > 0 || v.opacity < 1 && v.groupsOpacity
        tint.w *= v.opacity
        if isWhole {
            c.setAlpha(tint.w); tint.w = 1
            if let m = compositingFilter { c.setBlendMode(m.mode) }
            c.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        let b = CGRect(v.bounds), shape = v.outline
        if v.shadowOpacity > 0 && !v.clips {
            // Only the shadow, even where the layer isn't opaque.
            c.saveGState()
            let t = c.ctm, scale = (t.a * t.a + t.b * t.b).squareRoot(), o = CGSize(width: v.shadowOffset.x * t.a + v.shadowOffset.y * t.c, height: v.shadowOffset.x * t.b + v.shadowOffset.y * t.d)
            var s = v.shadow; s.w *= v.shadowOpacity
            // What throws it is far outside of the picture.
            let far = 16384.0, m = c.ctm.concatenating(CGAffineTransform(translationX: -far, y: 0))
            c.concatenate(m.concatenating(c.ctm.inverted()))
            c.setShadow(offset: CGSize(width: o.width + far, height: o.height), blur: v.shadowRadius * 2 * scale, color: shown(s))
            c.setFillColor(.of(SIMD4(0, 0, 0, 1)))
            var path = v.shadowPath?.outline
            if path == nil, v.background.w == 0, case .shape(let s) = v.kind { path = s.path?.outline }
            if let path { c.addPath(path); c.fillPath() } else if v.background.w > 0 || v.contents != nil { c.addPath(shape); c.fillPath() }
            c.restoreGState()
        }
        if v.background.w > 0 { c.setFillColor(shown(v.background)); c.addPath(shape); c.fillPath() }
        c.saveGState()
        if v.clips { c.addPath(shape); c.clip() }
        if let image = v.contents {
            let pixels = SIMD2(Double(image.width), Double(image.height))
            for (to, from, soft) in v.parts(of: pixels) {
                c.saveGState()
                if soft != .all { c.setShouldAntialias(false) }
                if isUp { c.concatenate(v.over.affineTransform) }
                c.clip(to: CGRect(to))
                // Pictures stand on their feet where y points up.
                let k = to.highHalf / from.highHalf, at = to.lowHalf - from.lowHalf * k, size = pixels * k
                c.translateBy(x: at.x, y: at.y + size.y); c.scaleBy(x: 1, y: -1)
                c.interpolationQuality = v.isSharp ? .none : .default
                c.setAlpha(tint.w)
                c.draw(image, in: CGRect(x: 0, y: 0, width: size.x, height: size.y))
                c.restoreGState()
            }
        }
        switch v.kind {
        case .gradient(let g) where !g.colors.isEmpty:
            guard let made = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: g.colors.map { shown($0) }, locations: g.locations.count == g.colors.count ? g.locations : nil) else { break }
            c.saveGState()
            c.addPath(shape); c.clip()
            c.translateBy(x: b.minX, y: b.minY); c.scaleBy(x: b.width, y: b.height)
            let s = CGPoint(x: g.start.x, y: g.start.y), e = CGPoint(x: g.end.x, y: g.end.y)
            switch g.shape {
            case .axial: c.drawLinearGradient(made, start: s, end: e, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            case .radial:
                let w = max((e.x - s.x).magnitude, 1e-6), h = max((e.y - s.y).magnitude, 1e-6)
                c.translateBy(x: s.x, y: s.y); c.scaleBy(x: w, y: h)
                c.drawRadialGradient(made, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: .drawsAfterEndLocation)
            case .conic: CGContextDrawConicGradient(c, made, s, angle(x: e.x - s.x, y: e.y - s.y))
            }
            c.restoreGState()
        case .shape(let s):
            guard let path = s.path?.outline else { break }
            if s.fill.w > 0 { c.setFillColor(shown(s.fill)); c.addPath(path); c.fillPath(using: s.isEvenOdd ? .evenOdd : .winding) }
            if s.stroke.w > 0 && s.width > 0 && s.start < s.end {
                c.setStrokeColor(shown(s.stroke)); c.setLineWidth(s.width); c.setMiterLimit(s.miterLimit)
                c.setLineCap(s.cap == .round ? .round : s.cap == .square ? .square : .butt); c.setLineJoin(s.join == .round ? .round : s.join == .bevel ? .bevel : .miter)
                if !s.dashes.isEmpty { c.setLineDash(phase: s.phase, lengths: s.dashes.map { CGFloat($0) }) }
                c.addPath(s.start <= 0 && s.end >= 1 ? path : CAPath((s.path?.path ?? Path()).part(from: s.start, to: s.end, scale: 4)).outline); c.strokePath()
            }
        default: break
        }
        if let b = node.backing { c.saveGState(); c.concatenate(b.node.values.placed.affineTransform); b.render(c, tint, isUp); c.restoreGState() }
        let all = CAContext.sorted(node.children), inner = v.inner
        var copy = CATransform3D.identity, shade = SIMD4<Double>(repeating: 1)
        if case .copies(let k) = v.kind { shade = k.color }
        for _ in 0..<{ if case .copies(let k) = v.kind { k.count } else { 1 } }() {
            for l in all {
                c.saveGState()
                if let inner { c.concatenate(inner.affineTransform) }
                if !copy.isIdentity { let a = v.pivot; c.translateBy(x: a.x, y: a.y); c.concatenate(copy.affineTransform); c.translateBy(x: -a.x, y: -a.y) }
                c.concatenate(l.node.values.placed.affineTransform)
                l.render(c, tint * pointwiseMin(pointwiseMax(shade, .zero), SIMD4(repeating: 1)), isUp != l.node.values.isFlipped)
                c.restoreGState()
            }
            if case .copies(let k) = v.kind { copy = k.transform.concatenating(copy); shade += k.step }
        }
        c.restoreGState()
        if v.borderWidth > 0 && v.border.w > 0 {
            var i = v
            i.bounds = SIMD4(v.bounds.x + v.borderWidth, v.bounds.y + v.borderWidth, max(v.bounds.z - 2 * v.borderWidth, 0), max(v.bounds.w - 2 * v.borderWidth, 0)); i.radius = max(v.radius - v.borderWidth, 0)
            c.setFillColor(shown(v.border)); c.addPath(shape); c.addPath(i.outline); c.fillPath(using: .evenOdd)
        }
        if isWhole {
            if let m = node.mask {
                c.setBlendMode(.destinationIn); c.beginTransparencyLayer(auxiliaryInfo: nil)
                c.saveGState(); c.concatenate(m.node.values.placed.affineTransform); m.render(in: c); c.restoreGState()
                c.endTransparencyLayer()
            }
            c.endTransparencyLayer()
        }
    }
}

nonisolated extension CACompositingFilter {
    var mode: CGBlendMode {
        let all: [CGBlendMode] = [.normal, .multiply, .screen, .overlay, .darken, .lighten, .colorDodge, .colorBurn, .softLight, .hardLight, .difference, .exclusion, .hue, .saturation, .color, .luminosity, .plusLighter, .plusDarker]
        return all[Int(number)]
    }
}
nonisolated extension CAPath {
    init(_ p: Path) { var s = Sink(); p.draw(into: &s); self = s.path }
    private struct Sink: OutlineSink {
        var path = CAPath()
        mutating func add(_ v: Verb, _ p: Point2D...) { path.verbs.append(v); for q in p { path.points.append(SIMD2(Double(q.x), Double(q.y))) } }
        mutating func moveTo(_ p: Point2D) { add(.move, p) }
        mutating func lineTo(_ p: Point2D) { add(.line, p) }
        mutating func quadTo(control c: Point2D, to p: Point2D) { add(.quad, c, p) }
        mutating func cubicTo(c1: Point2D, c2: Point2D, to p: Point2D) { add(.cubic, c1, c2, p) }
        mutating func close() { add(.close) }
    }
    var outline: CGPath {
        let p = CGMutablePath()
        var i = 0
        func next() -> CGPoint { i += 1; return CGPoint(x: points[i - 1].x, y: points[i - 1].y) }
        for v in verbs {
            switch v {
            case .move: p.move(to: next())
            case .line: p.addLine(to: next())
            case .quad: let c = next(); p.addQuadCurve(to: next(), control: c)
            case .cubic: let c = next(), d = next(); p.addCurve(to: next(), control1: c, control2: d)
            case .close: p.closeSubpath()
            }
        }
        return p
    }
}
nonisolated extension LayerValues {
    /// Its edge, with the corners that are round.
    var outline: CGPath {
        let p = CGMutablePath(), x = bounds.x, y = bounds.y, w = bounds.z, h = bounds.w, r = min(radius, min(w, h) / 2)
        if r <= 0 { p.addRect(CGRect(bounds)); return p }
        // Each corner from one side to the next: how far from the corner its points are along the first side, and along the second one.
        func corner(_ mask: CACornerMask, _ o: SIMD2<Double>, _ from: SIMD2<Double>, _ to: SIMD2<Double>, _ rooms: SIMD2<Double>, isFirst: Bool) {
            func at(_ a: Double, _ b: Double) -> CGPoint { let q = o + from * (a * r) + to * (b * r); return CGPoint(x: q.x, y: q.y) }
            func go(_ q: CGPoint) { if isFirst { p.move(to: q) } else { p.addLine(to: q) } }
            if !corners.contains(mask) { go(at(0, 0)); return }
            if !isContinuous { let k = 1 - 0.5522847498; go(at(1, 0)); p.addCurve(to: at(0, 1), control1: at(k, 0), control2: at(0, k)); return }
            // Where a side is too short for it to bend slowly, it does so faster.
            let a = rooms.x, b = rooms.y
            go(at(1 + 0.52866 * a, 0))
            p.addCurve(to: at(0.63149, 0.07491), control1: at(0.96 + 0.12849 * a, 0), control2: at(0.82 + 0.04841 * a, 0))
            p.addCurve(to: at(0.07491, 0.63149), control1: at(0.37282, 0.16906), control2: at(0.16906, 0.37282))
            p.addCurve(to: at(0, 1 + 0.52866 * b), control1: at(0, 0.82 + 0.04841 * b), control2: at(0, 0.96 + 0.12849 * b))
        }
        func room(_ side: Double) -> Double { min(max((side / 2 / r - 1) / 0.52866, 0), 1) }
        let rw = room(w), rh = room(h)
        corner(.layerMaxXMinYCorner, SIMD2(x + w, y), SIMD2(-1, 0), SIMD2(0, 1), SIMD2(rw, rh), isFirst: true)
        corner(.layerMaxXMaxYCorner, SIMD2(x + w, y + h), SIMD2(0, -1), SIMD2(-1, 0), SIMD2(rh, rw), isFirst: false)
        corner(.layerMinXMaxYCorner, SIMD2(x, y + h), SIMD2(1, 0), SIMD2(0, -1), SIMD2(rw, rh), isFirst: false)
        corner(.layerMinXMinYCorner, SIMD2(x, y), SIMD2(0, 1), SIMD2(1, 0), SIMD2(rh, rw), isFirst: false)
        p.closeSubpath()
        return p
    }
    /// How large a picture is before its gravity, and which part of the room that is left lies before it.
    package func fitted(_ own: SIMD2<Double>) -> (size: SIMD2<Double>, side: SIMD2<Double>) {
        let room = bounds.highHalf
        switch gravity {
        case .resize: return (room, SIMD2(0.5, 0.5))
        case .resizeAspect: return (own * (room / own).min(), SIMD2(0.5, 0.5))
        case .resizeAspectFill: return (own * (room / own).max(), SIMD2(0.5, 0.5))
        case .top: return (own, SIMD2(0.5, 0))
        case .bottom: return (own, SIMD2(0.5, 1))
        case .left: return (own, SIMD2(0, 0.5))
        case .right: return (own, SIMD2(1, 0.5))
        case .topLeft: return (own, SIMD2(0, 0))
        case .topRight: return (own, SIMD2(1, 0))
        case .bottomLeft: return (own, SIMD2(0, 1))
        case .bottomRight: return (own, SIMD2(1, 1))
        default: return (own, SIMD2(0.5, 0.5))
        }
    }
    /// Where in the layer each part of a picture goes, and which pixels of it that is. There are nine if only the middle is stretched.
    package func parts(of pixels: SIMD2<Double>) -> [(to: SIMD4<Double>, from: SIMD4<Double>, soft: CAEdgeAntialiasingMask)] {
        let from = SIMD4(lowHalf: contentsRect.lowHalf * pixels, highHalf: contentsRect.highHalf * pixels), own = from.highHalf / contentsScale, c = contentsCenter
        if own.min() <= 0 { return [] }
        let (size, side) = fitted(own), at = bounds.lowHalf + (bounds.highHalf - size) * side
        if c == SIMD4(0, 0, 1, 1) { return [(SIMD4(lowHalf: at, highHalf: size), from, softEdges)] }
        let low = c.lowHalf * own, high = (1 - c.lowHalf - c.highHalf) * own, k = pointwiseMin(size / pointwiseMax(low + high, SIMD2(repeating: 1e-9)), SIMD2(1, 1))
        let to = [SIMD2.zero, low * k, size - high * k, size], cut = [SIMD2.zero, c.lowHalf * from.highHalf, (c.lowHalf + c.highHalf) * from.highHalf, from.highHalf]
        var all: [(to: SIMD4<Double>, from: SIMD4<Double>, soft: CAEdgeAntialiasingMask)] = []
        for y in 0..<3 {
            for x in 0..<3 {
                let a = SIMD2(to[x].x, to[y].y), z = SIMD2(to[x + 1].x, to[y + 1].y), f = SIMD2(cut[x].x, cut[y].y), g = SIMD2(cut[x + 1].x, cut[y + 1].y)
                // They are one picture: there is nothing between them.
                let ends: CAEdgeAntialiasingMask = [x == 0 ? .layerLeftEdge : [], x == 2 ? .layerRightEdge : [], y == 0 ? .layerBottomEdge : [], y == 2 ? .layerTopEdge : []]
                if z.x > a.x && z.y > a.y { all.append((SIMD4(lowHalf: at + a, highHalf: z - a), SIMD4(lowHalf: from.lowHalf + f, highHalf: g - f), softEdges.intersection(ends))) }
            }
        }
        return all
    }
}

nonisolated extension Path {
    /// What lies between two places along it, from 0 to 1. A path with several parts is one after the other.
    package func part(from a: Double, to b: Double, scale: Float) -> Path {
        if a <= 0 && b >= 1 { return self }
        var f = Flattener(tolerance: 0.1 / scale)
        draw(into: &f); f.finish()
        func length(_ a: Point2D, _ b: Point2D) -> Float { let d = b - a; return (d.x * d.x + d.y * d.y).squareRoot() }
        var all: Float = 0
        for c in f.contours { for i in c.points.indices.dropFirst() { all += length(c.points[i - 1], c.points[i]) }; if c.isClosed, let s = c.points.first, let e = c.points.last { all += length(e, s) } }
        let low = Float(max(a, 0)) * all, high = Float(min(b, 1)) * all
        var out = Path(), x: Float = 0
        for c in f.contours {
            let points = c.isClosed && !c.points.isEmpty ? c.points + [c.points[0]] : c.points
            var isDown = false
            for i in points.indices.dropFirst() {
                let p = points[i - 1], q = points[i], d = length(p, q), from = max(low, x), to = min(high, x + d)
                if d > 0 && from < to {
                    if !isDown { out.moveTo(p + (q - p) * ((from - x) / d)); isDown = true }
                    out.lineTo(p + (q - p) * ((to - x) / d))
                }
                x += d
            }
        }
        return out
    }
}

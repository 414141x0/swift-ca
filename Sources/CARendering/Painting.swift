// CARendering/Painting.swift
// The one shader.

import ShaderDialect
import Shaders
import ShaderShapes

/// Each instance is a rectangle on a plane that can be anywhere in space. What is outside of its clips isn't painted, whichever way they are turned: each clip is a rectangle on a plane of its own, and
/// knows the one around it.
enum Painting {
    /// What a place on a plane is: where a step to the right and a step down lead, and the origin. The fourth numbers say something else.
    struct Instance: BitwiseCopyable {
        /// The last ones are the kind, the radius, and which corners are round.
        var x: SIMD4<Float>, y: SIMD4<Float>, o: SIMD4<Float>
        /// Left, top, width and height on the plane.
        var rect: SIMD4<Float>
        /// Multiplied by its opacity.
        var color: SIMD4<Float>
        /// A part of a texture: left, top, width, height. Or where a gradient starts and ends.
        var other: SIMD4<Float>
        /// The width of a border, the sigma of a shadow, or the kind of a gradient; its first stop; how many it has; the clip.
        var more: SIMD4<Float>
    }
    /// From the screen to its plane; the last numbers are the clip around it, the radius, and the corners.
    struct Clip: BitwiseCopyable { var x: SIMD4<Float>, y: SIMD4<Float>, o: SIMD4<Float>, rect: SIMD4<Float> }

    struct Arguments {
        let instances: Reads<Instance>, clips: Reads<Clip>
        /// A colour that isn't multiplied by its opacity, and then its place.
        let stops: Reads<SIMD4<Float>>
        let size, origin: float2
        let atlas, image, mask: Texture<Float>
        init(_ p: some ShaderInputs) {
            instances = p.reads(of: Instance.self); clips = p.reads(of: Clip.self); stops = p.reads(float4.self)
            size = p.value(); origin = p.value()
            atlas = p.texture(of: Float.self); image = p.texture(of: Float.self); mask = p.texture(of: Float.self)
        }
    }
    struct Corner: Varyings {
        /// Where it is on the plane, and in the texture.
        var at = float2(), from = float2()
        var number = uint()
        mutating func visit(_ v: inout VaryingVisitor) { v.smooth(&at); v.smooth(&from); v.flat(&number) }
    }
    static let corners = Shader.vertex("ca_corners") { corner($0, Arguments($0)) }
    static let pixels = Shader.fragment("ca_pixels", of: Corner.self) { pixel($0, $1, Arguments($0)) }

    @OnGPU private static func corner(_ v: VertexInputs, _ a: Arguments) -> (float4, Corner) {
        let i = a.instances[v.instance], x = i.x, y = i.y, o = i.o, rect = i.rect, other = i.other, kind = uint(x.w), unit = float2(float(v.vertex & 1), float(v.vertex >> 1))
        let middle = x.xyz * (rect.x + rect.z / 2) + y.xyz * (rect.y + rect.w / 2) + o.xyz, c = middle.xy / middle.z
        // A pixel more on each side, for soft edges.
        var grow = float2()
        if !(kind == .placed || kind == .group || kind == .shape || kind == .blur) {
            grow = min(abs(middle.z) / max(float2(length(x.xy - c * x.z), length(y.xy - c * y.z)), 1e-6), 1e4)
            if kind == .shadow { grow += i.more.x * 3 }
        }
        let p = rect.xy + unit * rect.zw + (unit * 2 - 1) * grow, q = x.xyz * p.x + y.xyz * p.y + o.xyz
        let on = (q.xy - a.origin * q.z) * 2 / a.size - q.z
        return (float4(on.x, -on.y, 0, q.z), Corner(at: p, from: other.xy + (p - rect.xy) / max(rect.zw, 1e-6) * other.zw, number: v.instance))
    }

    private static let smooth = Sampler(.linear, inPixels: true), sharp = Sampler(.nearest, inPixels: true)

    @OnGPU private static func pixel(_ f: FragmentInputs, _ c: Corner, _ a: Arguments) -> float4 {
        let i = a.instances[c.number], rect = i.rect, other = i.other, more = i.more, kind = uint(i.x.w), corners = uint(i.o.w), radius = i.y.w
        let dx = dfdx(c.at), dy = dfdy(c.at), fx = dfdx(c.from), fy = dfdy(c.from), screen = f.position.xy + a.origin
        var out = i.color
        if kind == .box { out *= covered(c.at, rect, radius, corners, dx, dy) }
        else if kind == .border {
            let e = edge(c.at, rect, radius, corners)
            out *= inside(e, dx, dy) * inside(Edge(distance: -(e.distance + more.x), normal: e.normal), dx, dy)
        } else if kind == .picture {
            // Four looks at most in each direction, so that small pictures of large ones don't flicker.
            let border = min(abs(other.zw) / 2, 0.5) * sign(other.zw), at = clamp(c.from, other.xy + border, other.xy + other.zw - border)
            let far = max(length(fx), length(fy)), n = clamp(uint(ceil(far / 2)), 1, 4), isSharp = uint(more.x) & (far > 1 ? 2 : 1) != 0
            var sum = float4()
            for y in 0..<n {
                for x in 0..<n {
                    let p = at + fx * ((float(x) + 0.5) / float(n) - 0.5) + fy * ((float(y) + 0.5) / float(n) - 0.5)
                    sum += if isSharp { a.image.sample(p, sharp) } else { a.image.sample(p, smooth) }
                }
            }
            out *= sum / float(n * n) * covered(c.at, rect, 0, corners, dx, dy)
        } else if kind == .shape || kind == .placed { out *= a.atlas.sample(c.from, smooth).r }
        else if kind == .gradient {
            let u = (c.at - rect.xy) / rect.zw, s = other.xy, w = other.zw - s, turn = (atan2(u.y - s.y, u.x - s.x) - atan2(w.y, w.x)) / 6.28318531
            let t = more.x < 0.5 ? dot(u - s, w) / max(dot(w, w), 1e-9) : more.x < 1.5 ? length((u - s) / max(abs(w), 1e-6)) : fract(turn)
            let color = self.color(at: t, a.stops.from(uint(more.y)), count: uint(more.z))
            out *= float4(color.rgb * color.a, color.a) * inside(edge(c.at, rect, radius, corners), dx, dy)
        } else if kind == .shadow {
            let box = RoundedBox(extent: rect.zw / 2, radius: min(radius, min(rect.z, rect.w) / 2))
            out *= box.blurred(at: c.at - rect.xy - rect.zw / 2, sigma: max(more.x, 0.01), rows: 8)
        } else if kind == .blur { out = blurred(c.from, a.image, sigma: more.x, way: more.yz) }
        else { out = filtered(out, c, a, rect, more) }

        var k = int(more.w)
        while k >= 0 {
            let l = a.clips[uint(k)], lx = l.x, ly = l.y, lo = l.o, p = lx.xyz * screen.x + ly.xyz * screen.y + lo.xyz, at = p.xy / p.z
            out *= inside(edge(at, l.rect, ly.w, uint(lo.w)), (lx.xy - at * lx.z) / p.z, (ly.xy - at * ly.z) / p.z)
            k = int(lx.w)
        }
        return out
    }

    // MARK: Edges

    /// `corners` says which are round, and with 16 that they bend slowly, as those of `RoundedRectangle(style: .continuous)`.
    private static func edge(_ at: float2, _ rect: float4, _ radius: float, _ corners: uint) -> Edge {
        let extent = rect.zw / 2, p = at - rect.xy - extent, number = uint(p.x >= 0) + uint(p.y >= 0) * 2, isRound = corners >> number & 1 != 0
        return RoundedBox(extent: extent, radius: select(isRound, min(radius, min(extent.x, extent.y)), 0), isContinuous: corners & 16 != 0).edge(at: p)
    }
    /// How much of a pixel is inside. A step to the next pixel leads `dx` and `dy` far on the plane.
    private static func inside(_ e: Edge, _ dx: float2, _ dy: float2) -> float { e.coverage(pixel: max(length(float2(dot(e.normal, dx), dot(e.normal, dy))), 1e-6)) }

    /// The same for a rectangle some of whose edges aren't soft: left, right, least and greatest y, from 32 on. A pixel is on one side of them.
    @OnGPU private static func covered(_ at: float2, _ rect: float4, _ r: float, _ corners: uint, _ dx: float2, _ dy: float2) -> float {
        let hard = corners >> 5, low = rect.xy, high = low + rect.zw
        var box = rect
        if hard != 0 {
            let left = hard & 1 != 0, right = hard & 2 != 0, top = hard & 4 != 0, bottom = hard & 8 != 0
            // A little more, so that no pixel is on neither side where numbers are rounded.
            let more = float2(length(float2(dx.x, dy.x)), length(float2(dx.y, dy.y))) * 0.004
            let isBefore = (left && at.x < low.x - more.x) || (top && at.y < low.y - more.y), isBehind = (right && at.x >= high.x + more.x) || (bottom && at.y >= high.y + more.y)
            if isBefore || isBehind { return 0 }
            let first = low - float2(left ? 1e3 : 0, top ? 1e3 : 0), last = high + float2(right ? 1e3 : 0, bottom ? 1e3 : 0)
            box = float4(first, last - first)
        }
        return inside(edge(at, box, r, corners), dx, dy)
    }

    // MARK: Colours

    /// That of a gradient at a place from 0 to 1.
    @OnGPU private static func color(at t: float, _ stops: Reads<SIMD4<Float>>, count n: uint) -> float4 {
        var k = uint(0)
        while k < n && stops[k * 2 + 1].x <= t { k += 1 }
        if k == 0 { return stops[0] }
        let before = stops[k * 2 - 2]
        if k == n { return before }
        let from = stops[k * 2 - 1].x, to = stops[k * 2 + 1].x
        return mix(before, stops[k * 2], (t - from) / max(to - from, 1e-6))
    }
    /// A picture that is blurred along one way. Each look sees two pixels, at a place between them.
    @OnGPU private static func blurred(_ at: float2, _ image: Texture<Float>, sigma s: float, way: float2) -> float4 {
        var all = float(1), sum = image.sample(at, smooth), k = float(1)
        while k <= s * 3 {
            let a = exp(-k * k / (2 * s * s)), b = exp(-(k + 1) * (k + 1) / (2 * s * s)), far = way * (k + b / (a + b))
            sum += (a + b) * (image.sample(at + far, smooth) + image.sample(at - far, smooth))
            all += 2 * (a + b)
            k += 2
        }
        return sum / all
    }
    /// A layer that was painted as a whole: with another one below or over it, with other colours, through a mask, or mixed with what is behind it.
    @OnGPU private static func filtered(_ color: float4, _ c: Corner, _ a: Arguments, _ rect: float4, _ more: float4) -> float4 {
        let way = uint(more.x), at = c.at - rect.xy
        var p = a.image.sample(c.from, smooth)
        if way & 4 != 0 { p = mix(p, a.atlas.sample(at, sharp), more.z) }
        if way & 2 != 0 {
            let m = a.stops.from(uint(more.y)), q = float4(p.rgb / max(p.a, 1e-5), p.a)
            let mixed = saturate(float4(dot(q, m[0]), dot(q, m[1]), dot(q, m[2]), dot(q, m[3])) + m[4])
            p = float4(mixed.rgb * mixed.a, mixed.a)
        }
        p *= color
        if way & 1 != 0 { p *= a.mask.sample(at, sharp).a }
        if way & 8 != 0 { p = blended(p, a.atlas.sample(at, sharp), mode: uint(more.z)) }
        return p
    }

    private static func light(_ c: float3) -> float { dot(c, [0.3, 0.59, 0.11]) }
    private static func range(_ c: float3) -> float { most(c) - least(c) }
    /// A colour that is as bright as `l`.
    @OnGPU private static func lit(_ color: float3, _ l: float) -> float3 {
        var c = color + (l - light(color))
        let low = least(c), high = most(c)
        if low < 0 { c = l + (c - l) * l / (l - low) }
        if high > 1 { c = l + (c - l) * (1 - l) / (high - l) }
        return c
    }
    private static func ranged(_ c: float3, _ s: float) -> float3 { let r = range(c); return select(r > 0, (c - least(c)) * s / r, float3()) }

    /// What has to be put over `under` so that both are mixed in one of the W3C's ways. All colours are multiplied by their opacity.
    @OnGPU private static func blended(_ over: float4, _ under: float4, mode: uint) -> float4 {
        if over.a <= 0 { return float4() }
        if mode == 16 { return float4(over.rgb, 0) }
        if mode == 0 || mode > 16 {
            // As much darker as both are together.
            let a = min(over.a + under.a, 1), sum = max(over.rgb + under.rgb - (over.a + under.a - a), 0)
            return float4(sum - under.rgb * (1 - over.a), over.a)
        }
        let s = over.rgb / over.a, b = under.a > 0 ? under.rgb / under.a : float3(), product = s * b, both = s + b, white = float3(1, 1, 1)
        let screen = 1 - 2 * (1 - s) * (1 - b), double = 2 * product
        var m: float3
        if mode == 1 { m = product }
        else if mode == 2 { m = both - product }
        else if mode == 3 { m = select(b > 0.5, screen, double) }
        else if mode == 4 { m = min(s, b) }
        else if mode == 5 { m = max(s, b) }
        else if mode == 6 { m = select(b <= 0, float3(), min(b / max(1 - s, 1e-6), 1)) }
        else if mode == 7 { m = select(b >= 1, white, 1 - min((1 - b) / max(s, 1e-6), 1)) }
        else if mode == 8 {
            let d = select(b <= 0.25, ((16 * b - 12) * b + 4) * b, sqrt(b)), t = 2 * s - 1
            m = select(s <= 0.5, b + t * b * (1 - b), b + t * (d - b))
        }
        else if mode == 9 { m = select(s > 0.5, screen, double) }
        else if mode == 10 { m = abs(s - b) }
        else if mode == 11 { m = both - double }
        else if mode == 12 { m = lit(ranged(s, range(b)), light(b)) }
        else if mode == 13 { m = lit(ranged(b, range(s)), light(b)) }
        else if mode == 14 { m = lit(s, light(b)) }
        else { m = lit(b, light(s)) }
        return float4(mix(over.rgb, over.a * m, under.a), over.a)
    }
}

extension uint {
    /// Whether it is the number of a kind.
    static func == (a: uint, b: Paint.Kind) -> bool { a == uint(UInt32(b.rawValue)) }
}

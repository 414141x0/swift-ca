// CARendering/Shader.swift
// The one shader.

enum Shader {
    /// Each instance is a rectangle on a plane that can be anywhere in space. What is outside of its clips isn't painted, whichever way they are turned:
    /// each clip is a rectangle on a plane of its own, and knows the one around it.
    ///
    /// Textures are found by their addresses. Where there are none, as in simulators, they are bound.
    static func metal(isBound: Bool) -> String { (isBound ? "#define BOUND\n" : "") + source }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    enum { box, border, picture, shape, gradient, shadow, group, placed, blur };

    struct Instance {
        float4 x, y, o;        // the plane: where a step to the right and a step down lead, and the origin; then kind, radius, corners
        float4 rect;           // left, top, width, height on the plane
        float4 color;          // premultiplied
        float4 other;          // part of a texture: left, top, width, height. Or where a gradient starts and ends
        float4 more;           // width of the border, sigma of a shadow, or kind of gradient; first stop; number of stops; clip
    };
    struct Clip { float4 x, y, o; float4 rect; };      // from the screen to its plane; then the clip around it, radius, corners

    struct Arguments {
        const device Instance* instances;
        const device Clip* clips;
        const device float4* stops;                    // colour, not multiplied by its opacity, and place
        float2 size, origin;
    #ifndef BOUND
        texture2d<float> atlas, image, mask;
    #else
        ulong atlas, image, mask;                      // they are bound
    #endif
    };
    struct Corner {
        float4 position [[position]];
        float2 at, from;
        uint n [[flat]];
    };

    vertex Corner ca_vertex(uint v [[vertex_id]], uint n [[instance_id]], constant Arguments& a [[buffer(0)]]) {
        const device Instance& i = a.instances[n];
        int kind = i.x.w;
        float2 unit = float2(v & 1, v >> 1);
        float3 middle = i.x.xyz * (i.rect.x + i.rect.z / 2) + i.y.xyz * (i.rect.y + i.rect.w / 2) + i.o.xyz;
        float2 c = middle.xy / middle.z;
        // A pixel more on each side, for soft edges.
        float2 grow = kind == placed || kind == group || kind == shape || kind == blur ? 0 : abs(middle.z) / max(float2(length(i.x.xy - c * i.x.z), length(i.y.xy - c * i.y.z)), 1e-6);
        grow = min(grow, 1e4);
        if (kind == shadow) { grow += i.more.x * 3; }
        float2 p = i.rect.xy + unit * i.rect.zw + (unit * 2 - 1) * grow;
        float3 q = i.x.xyz * p.x + i.y.xyz * p.y + i.o.xyz;
        q.xy = (q.xy - a.origin * q.z) * 2 / a.size - q.z;
        return { float4(q.x, -q.y, 0, q.z), p, i.other.xy + (p - i.rect.xy) / max(i.rect.zw, 1e-6) * i.other.zw, n };
    }

    struct Edge { float d; float2 n; };
    // How far a point is outside of a rectangle with round corners, and which way the edge faces there. `corners` says which are round, and
    // with 16 that they bend slowly, as those of `RoundedRectangle(style: .continuous)`: up to 1.4 % of the radius inside of the circle,
    // the middle as a polynomial, and the way there as the cubic it is, in two steps of Newton's method.
    static Edge edge(float2 at, float4 rect, float r, int corners) {
        float2 extent = rect.zw / 2, p = at - rect.xy - extent, side = select(float2(-1), float2(1), p >= 0);
        if (!((corners >> ((p.x >= 0 ? 1 : 0) + (p.y >= 0 ? 2 : 0))) & 1)) { r = 0; }
        r = min(r, min(extent.x, extent.y));
        float2 q = abs(p) - extent + r;
        float d = length(max(q, 0)) + min(max(q.x, q.y), 0.0) - r;
        float2 n = max(q.x, q.y) > 0 ? normalize(max(q, 1e-6)) : q.x > q.y ? float2(1, 0) : float2(0, 1);
        if (r <= 0 || !(corners & 16) || max(q.x, q.y) <= 0) { return { d, n * side }; }
        bool isSteep = q.x > q.y;
        float2 rooms = saturate((extent / r - 1) / 0.52866), u = (isSteep ? q.yx : q) / r;
        float room = isSteep ? rooms.y : rooms.x;
        if (u.x <= -0.52866 * room) { return { d, n * side }; }
        float2 h = normalize(float2(max(u.x, 0.0), u.y)), m;
        float w = (h.y - h.x) * 0.70710678, e;
        if (w < 0.39549) {
            float w2 = w * w, turn = (0.07562172 + 0.04472888 * w2) * w * (h.x + h.y) * -0.70710678;
            e = -0.00196382 + (0.03781086 + 0.01118222 * w2) * w2;
            m = h + turn * float2(h.y, -h.x);
        } else {
            float start = 1 + 0.52866 * room, b1 = 0.96 + 0.12849 * room, b2 = 0.82 + 0.04841 * room, off = min(u.x, 0.0);
            float3 k = float3(3 * (b1 - start), 3 * (start - 2 * b1 + b2), 0.63149 - start + 3 * (b1 - b2));
            float t = saturate((start - 1 + (u.x < 0 ? u.x : h.x)) / (start - 0.63149)), x, y, dx, dy;
            for (int i = 0; i < 3; i++) {
                x = start + t * (k.x + t * (k.y + t * k.z)); y = 0.07491 * t * t * t;
                dx = k.x + t * (2 * k.y + 3 * k.z * t); dy = 0.22473 * t * t;
                if (i < 2) { t = saturate(t - ((1 - x) * h.y - (1 - y) * h.x - off) / (-dx * h.y + dy * h.x)); }
            }
            e = u.x < 0 ? y : 1 - length(1 - float2(x, y));
            m = normalize(float2(dy, -dx));
        }
        return { d + e * r, (isSteep ? m.yx : m) * side };
    }
    // How much of a pixel is inside. A step to the next pixel leads `dx` and `dy` far on the plane.
    static float inside(Edge e, float2 dx, float2 dy) { return saturate(0.5 - e.d / max(length(float2(dot(e.n, dx), dot(e.n, dy))), 1e-6)); }

    // The same for a rectangle some of whose edges aren't soft: left, right, least and greatest y, from 32 on. A pixel is on one side of them.
    static float covered(float2 at, float4 rect, float r, int corners, float2 dx, float2 dy) {
        int hard = corners >> 5;
        if (hard) {
            float2 low = rect.xy, high = low + rect.zw;
            // A little more, so that no pixel is on neither side where numbers are rounded.
            float2 more = float2(length(float2(dx.x, dy.x)), length(float2(dx.y, dy.y))) * 0.004;
            if (((hard & 1) && at.x < low.x - more.x) || ((hard & 2) && at.x >= high.x + more.x) || ((hard & 4) && at.y < low.y - more.y) || ((hard & 8) && at.y >= high.y + more.y)) { return 0; }
            low -= float2((hard & 1) ? 1e3 : 0, (hard & 4) ? 1e3 : 0); high += float2((hard & 2) ? 1e3 : 0, (hard & 8) ? 1e3 : 0);
            rect = float4(low, high - low);
        }
        return inside(edge(at, rect, r, corners), dx, dy);
    }

    static float2 steps(float2 x) {
        float2 s = sign(x), a = abs(x);
        x = 1 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
        x *= x;
        return s - s / (x * x);
    }
    // A row of the shadow is exact. The rows are added up in eight steps.
    static float blurred(float2 p, float2 extent, float r, float sigma) {
        float low = p.y - extent.y, high = p.y + extent.y;
        float start = clamp(-3 * sigma, low, high), end = clamp(3 * sigma, low, high), h = (end - start) / 8, y = start + h / 2, sum = 0;
        for (int i = 0; i < 8; i++) {
            float d = min(extent.y - r - abs(p.y - y), 0.0), wide = extent.x - r + sqrt(max(0.0, r * r - d * d));
            float2 part = 0.5 + 0.5 * steps((p.x + float2(-wide, wide)) * (0.70710678 / sigma));
            sum += (part.y - part.x) * exp(-(y * y) / (2 * sigma * sigma)) / (2.50662827 * sigma) * h;
            y += h;
        }
        return sum;
    }

    static float light(float3 c) { return dot(c, float3(0.3, 0.59, 0.11)); }
    static float range(float3 c) { return max3(c.r, c.g, c.b) - min3(c.r, c.g, c.b); }
    static float3 lit(float3 c, float l) {
        c += l - light(c);
        float low = min3(c.r, c.g, c.b), high = max3(c.r, c.g, c.b);
        if (low < 0) { c = l + (c - l) * l / (l - low); }
        if (high > 1) { c = l + (c - l) * (1 - l) / (high - l); }
        return c;
    }
    static float3 ranged(float3 c, float s) { float r = range(c); return r > 0 ? (c - min3(c.r, c.g, c.b)) * s / r : 0; }
    // What has to be put over `under` so that both are mixed in one of the W3C's ways. All colours are multiplied by their opacity.
    static float4 blended(float4 over, float4 under, int mode) {
        if (over.a <= 0) { return 0; }
        float3 s = over.rgb / over.a, b = under.a > 0 ? under.rgb / under.a : 0, m;
        switch (mode) {
        case 1: m = s * b; break;
        case 2: m = s + b - s * b; break;
        case 3: m = select(2 * s * b, 1 - 2 * (1 - s) * (1 - b), b > 0.5); break;
        case 4: m = min(s, b); break;
        case 5: m = max(s, b); break;
        case 6: m = select(min(b / max(1 - s, 1e-6), 1), float3(0), b <= 0); break;
        case 7: m = select(1 - min((1 - b) / max(s, 1e-6), 1), float3(1), b >= 1); break;
        case 8: { float3 d = select(sqrt(b), ((16 * b - 12) * b + 4) * b, b <= 0.25); m = select(b + (2 * s - 1) * (d - b), b - (1 - 2 * s) * b * (1 - b), s <= 0.5); break; }
        case 9: m = select(2 * s * b, 1 - 2 * (1 - s) * (1 - b), s > 0.5); break;
        case 10: m = abs(s - b); break;
        case 11: m = s + b - 2 * s * b; break;
        case 12: m = lit(ranged(s, range(b)), light(b)); break;
        case 13: m = lit(ranged(b, range(s)), light(b)); break;
        case 14: m = lit(s, light(b)); break;
        case 15: m = lit(b, light(s)); break;
        case 16: return float4(over.rgb, 0);
        // As much darker as both are together.
        default: { float a = min(over.a + under.a, 1.0); float3 sum = max(over.rgb + under.rgb - (over.a + under.a - a), 0.0); return float4(sum - under.rgb * (1 - over.a), over.a); }
        }
        return float4(mix(over.rgb, over.a * m, under.a), over.a);
    }

    #ifdef BOUND
    #define TEXTURES , texture2d<float> atlas [[texture(0)]], texture2d<float> image [[texture(1)]], texture2d<float> mask [[texture(2)]]
    #else
    #define TEXTURES
    #endif
    fragment float4 ca_fragment(Corner c [[stage_in]], constant Arguments& a [[buffer(0)]] TEXTURES) {
    #ifndef BOUND
        texture2d<float> atlas = a.atlas, image = a.image, mask = a.mask;
    #endif
        constexpr sampler smooth(coord::pixel, filter::linear, address::clamp_to_edge), sharp(coord::pixel, filter::nearest, address::clamp_to_edge);
        const device Instance& i = a.instances[c.n];
        int kind = i.x.w, corners = i.o.w;
        float radius = i.y.w;
        float2 dx = dfdx(c.at), dy = dfdy(c.at), fx = dfdx(c.from), fy = dfdy(c.from), screen = c.position.xy + a.origin;
        float4 out = i.color;
        switch (kind) {
        case box: out *= covered(c.at, i.rect, radius, corners, dx, dy); break;
        case border: {
            Edge e = edge(c.at, i.rect, radius, corners), in = { -(e.d + i.more.x), e.n };
            out *= inside(e, dx, dy) * inside(in, dx, dy);
            break;
        }
        case picture: {
            // Four looks at most in each direction, so that small pictures of large ones don't flicker.
            float2 at = clamp(c.from, i.other.xy + min(0.5, abs(i.other.zw) / 2) * sign(i.other.zw), i.other.xy + i.other.zw - min(0.5, abs(i.other.zw) / 2) * sign(i.other.zw));
            float far = max(length(fx), length(fy));
            int n = clamp(int(ceil(far / 2)), 1, 4);
            float4 sum = 0;
            for (int y = 0; y < n; y++) { for (int x = 0; x < n; x++) {
                float2 p = at + fx * ((x + 0.5) / n - 0.5) + fy * ((y + 0.5) / n - 0.5);
                sum += int(i.more.x) & (far > 1 ? 2 : 1) ? image.sample(sharp, p) : image.sample(smooth, p);
            } }
            out *= sum / (n * n) * covered(c.at, i.rect, 0, corners, dx, dy);
            break;
        }
        case shape: case placed: out *= atlas.sample(smooth, c.from).r; break;
        case gradient: {
            float2 u = (c.at - i.rect.xy) / i.rect.zw, s = i.other.xy, e = i.other.zw, w = e - s;
            float t;
            if (i.more.x < 0.5) { t = dot(u - s, w) / max(dot(w, w), 1e-9); }
            else if (i.more.x < 1.5) { t = length((u - s) / max(abs(w), 1e-6)); }
            else { float g = atan2(u.y - s.y, u.x - s.x) - atan2(w.y, w.x); t = fract(g / 6.28318531); }
            const device float4* l = a.stops + uint(i.more.y);
            int n = i.more.z, k = 0;
            while (k < n && l[k * 2 + 1].x <= t) { k++; }
            float4 color = k == 0 ? l[0] : k == n ? l[(n - 1) * 2] : mix(l[(k - 1) * 2], l[k * 2], (t - l[k * 2 - 1].x) / max(l[k * 2 + 1].x - l[k * 2 - 1].x, 1e-6));
            out *= float4(color.rgb * color.a, color.a) * inside(edge(c.at, i.rect, radius, corners), dx, dy);
            break;
        }
        case shadow: out *= blurred(c.at - i.rect.xy - i.rect.zw / 2, i.rect.zw / 2, min(radius, min(i.rect.z, i.rect.w) / 2), max(i.more.x, 0.01)); break;
        case blur: {
            // Two pixels with each look, at a place between them.
            float s = i.more.x, all = 1;
            float4 sum = image.sample(smooth, c.from);
            for (float k = 1; k <= s * 3; k += 2) {
                float a = exp(-k * k / (2 * s * s)), b = exp(-(k + 1) * (k + 1) / (2 * s * s));
                float2 far = i.more.yz * (k + b / (a + b));
                sum += (a + b) * (image.sample(smooth, c.from + far) + image.sample(smooth, c.from - far));
                all += 2 * (a + b);
            }
            out = sum / all;
            break;
        }
        default: {
            int way = i.more.x;
            float2 at = c.at - i.rect.xy;
            float4 p = image.sample(smooth, c.from);
            if (way & 4) { p = mix(p, atlas.sample(sharp, at), i.more.z); }
            if (way & 2) {
                const device float4* m = a.stops + uint(i.more.y);
                float4 q = float4(p.rgb / max(p.a, 1e-5), p.a);
                q = saturate(float4(dot(q, m[0]), dot(q, m[1]), dot(q, m[2]), dot(q, m[3])) + m[4]);
                p = float4(q.rgb * q.a, q.a);
            }
            out *= p;
            if (way & 1) { out *= mask.sample(sharp, at).a; }
            if (way & 8) { out = blended(out, atlas.sample(sharp, at), i.more.z); }
        }
        }
        for (int k = i.more.w; k >= 0;) {
            const device Clip& l = a.clips[k];
            float3 p = l.x.xyz * screen.x + l.y.xyz * screen.y + l.o.xyz;
            float2 at = p.xy / p.z;
            out *= inside(edge(at, l.rect, l.y.w, int(l.o.w)), (l.x.xy - at * l.x.z) / p.z, (l.y.xy - at * l.y.z) / p.z);
            k = l.x.w;
        }
        return out;
    }
    """
}

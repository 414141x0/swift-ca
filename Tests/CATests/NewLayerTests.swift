import CA
import CARendering
import CG
import GPU
import GPUMetal
import Testing

@MainActor @Suite(.serialized) struct NewLayerTests {
    static let size = 200
    /// What a renderer makes of a context's layers.
    private func picture(_ c: CAContext, _ r: inout CARenderer<MetalDevice>, _ gpu: inout MetalDevice, at t: Double) throws -> [UInt8] {
        let target = try gpu.makeTexture(width: Self.size, height: Self.size, format: .bgra8)
        if let commit = c.commit(atTime: t) { r.apply(commit) }
        let f = try r.frame(atTime: t, width: Self.size, height: Self.size, with: &gpu)
        try gpu.wait(for: gpu.submit(f.before + [GPUPass(target: target, clearColor: .zero, draws: f.draws)]))
        return try gpu.pixels(of: target)
    }
    private func far(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0 }

    /// Circles everywhere, on a layer that is large.
    private static func paint(_ c: CGContext) {
        let r = c.boundingBoxOfClipPath
        c.setFillColor(CGColor(srgbRed: 0.9, green: 0.9, blue: 0.7, alpha: 1)); c.fill(r)
        for y in Int(r.minY / 40) - 1...Int(r.maxY / 40) + 1 {
            for x in Int(r.minX / 40) - 1...Int(r.maxX / 40) + 1 { c.setFillColor(CGColor(srgbRed: Double(x & 7) / 7, green: Double(y & 7) / 7, blue: 0.4, alpha: 1)); c.fillEllipse(in: CGRect(x: x * 40 + 4, y: y * 40 + 4, width: 30, height: 34)) }
        }
    }
    private final class Map: CATiledLayer {
        var tiles: [CGRect] = [], scales: Set<Double> = []
        override func draw(in c: CGContext) { tiles.append(c.boundingBoxOfClipPath); scales.insert(c.ctm.a); NewLayerTests.paint(c) }
    }
    private final class Whole: CALayer { override func draw(in c: CGContext) { NewLayerTests.paint(c) } }

    @Test(arguments: [false, true]) func `tiles look like a picture drawn at once, and only those that are seen are drawn`(_ isUp: Bool) throws {
        var gpu = try MetalDevice(), r = try CARenderer(&gpu), r2 = try CARenderer(&gpu)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let root = CALayer(), map = Map(), c = CAContext(layer: root), root2 = CALayer(), whole = Whole(), c2 = CAContext(layer: root2)
        root.bounds = CGRect(x: 0, y: 0, width: 200, height: 200); root2.bounds = root.bounds; root.anchorPoint = .zero; root2.anchorPoint = .zero
        root.isGeometryFlipped = isUp; root2.isGeometryFlipped = isUp
        map.tileSize = CGSize(width: 64, height: 50); map.levelsOfDetail = 3; map.levelsOfDetailBias = 1
        map.frame = CGRect(x: -900, y: -1210, width: 3000, height: 3000); root.addSublayer(map)
        whole.frame = map.frame; whole.setNeedsDisplay(); root2.addSublayer(whole)
        let first = try #require(c.commit(atTime: 1)); r.apply(first)
        #expect(map.tiles.count == 8 && c.nextEnd == 1)
        for i in 0..<4 { if let next = c.commit(atTime: 1 + Double(i) / 100) { r.apply(next) } }
        // 200 by 200 pixels at 900, 1210: 4 or 5 tiles by 5.
        #expect(map.tiles.count == 20 && map.scales == [1] && c.nextEnd > 1.2 && c.nextEnd < 1.3)
        #expect(try far(picture(c, &r, &gpu, at: 2), picture(c2, &r2, &gpu, at: 2)) <= 2)
        #expect(c.commit(atTime: 3) == nil)
        // A little farther: one more column, and nothing is drawn twice.
        map.position.x -= 60; whole.position.x -= 60
        #expect(try far(picture(c, &r, &gpu, at: 4.3), picture(c2, &r2, &gpu, at: 4.3)) <= 255)
        #expect(map.tiles.count == 25)
        _ = try picture(c, &r, &gpu, at: 5)
        #expect(try far(picture(c, &r, &gpu, at: 6), picture(c2, &r2, &gpu, at: 6)) <= 2)
        // Twice as large, there are twice as many pixels, and at a quarter of the size fewer.
        map.tiles = []; map.scales = []; map.setAffineTransform(CGAffineTransform(scaleX: 1.7, y: 1.7))
        for i in 0..<8 { _ = c.commit(atTime: 7 + Double(i) / 10) }
        #expect(map.scales == [2])
        map.scales = []; map.position = CGPoint(x: 100, y: 100); map.setAffineTransform(CGAffineTransform(scaleX: 0.2, y: 0.2))
        for i in 0..<40 { _ = c.commit(atTime: 8 + Double(i) / 10) }
        #expect(map.scales == [0.5]); #expect(c.commit(atTime: 20) == nil)
        // Only what is new is drawn again.
        map.tiles = []; map.setAffineTransform(.identity)
        for i in 0..<8 { _ = c.commit(atTime: 21 + Double(i) / 10) }
        map.tiles = []; map.setNeedsDisplay(CGRect(x: 1500, y: 1520, width: 10, height: 10)); _ = c.commit(atTime: 30)
        #expect(map.tiles.count == 1)
        map.setNeedsDisplay()
        for i in 0..<8 { _ = c.commit(atTime: 31 + Double(i) / 10) }
        #expect(map.tiles.count == 17)
    }
    @Test func `tiles have nothing between them where they are turned`() throws {
        final class Red: CATiledLayer { override func draw(in c: CGContext) { c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(c.boundingBoxOfClipPath) }; override class func fadeDuration() -> Double { 0 } }
        var gpu = try MetalDevice(), r = try CARenderer(&gpu)
        let root = CALayer(), l = Red(), c = CAContext(layer: root)
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 200); c.tilesPerCommit = 1000
        l.tileSize = CGSize(width: 17, height: 23); l.frame = CGRect(x: -100, y: -100, width: 400, height: 400); l.setAffineTransform(CGAffineTransform(rotationAngle: 0.3).scaledBy(x: 1.03, y: 1.01)); root.addSublayer(l)
        let p = try picture(c, &r, &gpu, at: 0)
        #expect(stride(from: 0, to: p.count, by: 4).allSatisfy { p[$0] == 0 && p[$0 + 2] == 255 && p[$0 + 3] == 255 })
    }
    @Test func `what a program paints is seen among layers`() throws {
        var gpu = try MetalDevice(), r = try CARenderer(&gpu)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let root = CALayer(), l = CAMetalLayer(), k = CALayer(), c = CAContext(layer: root)
        root.frame = CGRect(x: 0, y: 0, width: 200, height: 200); l.frame = CGRect(x: 50, y: 50, width: 100, height: 100); l.contentsScale = 2; l.cornerRadius = 50; l.masksToBounds = true
        k.frame = CGRect(x: 40, y: 40, width: 20, height: 20); k.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1); l.addSublayer(k); root.addSublayer(l)
        #expect(l.drawableSize == CGSize(width: 200, height: 200))
        var ids: [GPUTexture] = []
        for i in 0..<5 {
            let d = try l.nextDrawable(with: &gpu)
            try gpu.wait(for: gpu.submit([GPUPass(target: d.texture, clearColor: SIMD4(Float(i) / 4, 0.5, 0, 1), draws: [])]))
            ids.append(d.texture); l.present(d)
            let p = try picture(c, &r, &gpu, at: Double(i))
            func at(_ x: Int, _ y: Int) -> [UInt8] { let o = (y * Self.size + x) * 4; return Array(p[o..<o + 4]) }
            #expect(at(100, 60)[2] == UInt8((Double(i) / 4 * 255).rounded()) && at(100, 60)[1] == 128 && at(100, 100) == [255, 0, 0, 255] && at(52, 52) == [0, 0, 0, 0])
        }
        #expect(Set(ids).count == 3 && ids[0] == ids[3])
        l.bounds.size.width = 60
        #expect(try !ids.contains(l.nextDrawable(with: &gpu).texture))
        l.releaseDrawables(with: &gpu)
        #expect(try picture(c, &r, &gpu, at: 9)[(60 * Self.size + 100) * 4 + 3] == 0)
    }
    @Test func `links are called as often as they like`() {
        let screen = CADisplay()
        var counts = [0, 0, 0, 0], times: [Double] = []
        let ranges = [CAFrameRateRange.default, .init(minimum: 30, maximum: 60), .init(minimum: 10, maximum: 120, preferred: 40), .init(minimum: 80, maximum: 100, preferred: 90)]
        let links = ranges.indices.map { i in CADisplayLink { l in counts[i] += 1; if i == 1 { times.append(l.targetTimestamp - l.timestamp) } } }
        for (l, r) in zip(links, ranges) { l.preferredFrameRateRange = r; l.add(to: screen) }
        for i in 0..<120 { screen.refresh(at: 5 + Double(i) / 120, next: 5 + Double(i + 1) / 120) }
        #expect(counts == [120, 60, 40, 60] && times.allSatisfy { ($0 - 1.0 / 60).magnitude < 1e-6 })
        for l in links.dropFirst() { l.isPaused = true }
        links[0].invalidate()
        #expect(!screen.isWanted)
        screen.refresh(at: 7, next: 7 + 1.0 / 120)
        #expect(counts == [120, 60, 40, 60])
        links[2].isPaused = false
        #expect(screen.isWanted)
    }
}

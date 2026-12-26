import CA
import CARendering
import CG
import GPU
import GPUMetal
import Testing

/// Filters, particles and what has no equal in Apple's.
@MainActor @Suite(.serialized) struct EffectTests {
    /// A tree and everything it takes to look at it.
    @MainActor private final class Stage {
        static let size = 100
        let root = CALayer(), context: CAContext, target: GPUTexture
        var gpu: MetalDevice, renderer: CARenderer<MetalDevice>, time = 0.0
        init() throws {
            gpu = try MetalDevice(); renderer = try CARenderer(&gpu); target = try gpu.makeTexture(width: Self.size, height: Self.size, format: .bgra8)
            root.frame = CGRect(x: 0, y: 0, width: Self.size, height: Self.size); root.backgroundColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            context = CAContext(layer: root)
        }
        func box(_ r: CGRect, _ c: SIMD3<Double>, in l: CALayer? = nil) -> CALayer {
            let b = CALayer(); b.frame = r; b.backgroundColor = CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1); (l ?? root).addSublayer(b)
            return b
        }
        /// Paints it, and returns how many passes that took.
        @discardableResult func show(at t: Double) throws -> Int {
            if let c = context.commit(atTime: t) { renderer.apply(c) }
            let f = try renderer.frame(atTime: t, width: Self.size, height: Self.size, with: &gpu)
            try gpu.wait(for: gpu.submit(f.before + [GPUPass(target: target, clearColor: .zero, draws: f.draws)]))
            return f.before.count
        }
        /// Red, green and blue of a pixel, from 0 to 255.
        func pixel(_ x: Int, _ y: Int) throws -> SIMD3<Double> { let p = try gpu.pixels(of: target), i = (y * Self.size + x) * 4; return SIMD3(Double(p[i + 2]), Double(p[i + 1]), Double(p[i])) }
    }
    private func isNear(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ d: Double = 1.5) -> Bool { let e = a - b; return max(e.x.magnitude, e.y.magnitude, e.z.magnitude) <= d }

    @Test func `colours change as filters say`() throws {
        let s = try Stage(), c = SIMD3(0.2, 0.4, 0.8), l = s.box(CGRect(x: 10, y: 10, width: 30, height: 30), c)
        let grey = c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722
        for (f, want) in [(CAFilter.saturation(0), SIMD3(repeating: grey)), (.brightness(0.1), c + 0.1), (.contrast(0.5), c * 0.5 + 0.25), (.invert(), 1 - c), (.multiply(CGColor(srgbRed: 0.5, green: 1, blue: 0, alpha: 1)), SIMD3(0.1, 0.4, 0)), (.hueRotation(angle: 0), c)] {
            CATransaction.begin(); CATransaction.setDisableActions(true); l.filters = [f]; CATransaction.commit()
            s.time += 1
            try s.show(at: s.time)
            #expect(try isNear(s.pixel(20, 20), want * 255) && isNear(s.pixel(60, 60), SIMD3(repeating: 255)), "\(f.name)")
        }
        // One after the other.
        l.filters = [.invert(), .saturation(0)]
        try s.show(at: 20); try s.show(at: 21)
        #expect(try isNear(s.pixel(20, 20), SIMD3(repeating: (1 - grey) * 255)))
    }
    @Test func `what is behind runs together, and only there`() throws {
        let s = try Stage()
        for i in 0..<25 { _ = s.box(CGRect(x: i * 4, y: 0, width: 2, height: 100), SIMD3(0, 0, 0)) }
        let glass = s.box(CGRect(x: 30, y: 30, width: 40, height: 40), .zero)
        glass.backgroundColor = nil; glass.masksToBounds = true; glass.cornerRadius = 10
        glass.backgroundFilters = [.gaussianBlur(radius: 6)]
        // What comes later isn't behind it.
        _ = s.box(CGRect(x: 48, y: 48, width: 6, height: 6), SIMD3(1, 0, 0))
        try s.show(at: 1)
        for x in 40..<46 { #expect(try isNear(s.pixel(x, 40), SIMD3(repeating: 127.5), 5)) }
        #expect(try s.pixel(8, 50).x == 0 && s.pixel(10, 50).x == 255 && s.pixel(32, 31).x == 0 && isNear(s.pixel(50, 50), SIMD3(255, 0, 0)))
    }
    @Test func `filters move by their names`() throws {
        let s = try Stage(), l = s.box(CGRect(x: 10, y: 10, width: 30, height: 30), SIMD3(1, 0, 0))
        l.filters = [.brightness(0), .saturation(1)]
        try s.show(at: 1)
        let a = CABasicAnimation(keyPath: "filters.saturation")
        a.fromValue = 1; a.toValue = 0; a.duration = 2
        l.add(a, forKey: "grey")
        try s.show(at: 2); try s.show(at: 3)
        #expect(l.presentation(atTime: 3).filters?.last?.value == 0.5 && l.filters?.last?.value == 1)
        #expect(try isNear(s.pixel(20, 20), SIMD3(0.6063, 0.1063, 0.1063) * 255))
        try s.show(at: 5)
        #expect(try isNear(s.pixel(20, 20), SIMD3(255, 0, 0)))
    }
    @Test func `a kept picture isn't painted again while it moves`() throws {
        let s = try Stage(), l = s.box(CGRect(x: 10, y: 10, width: 30, height: 30), SIMD3(0, 0, 1)), k = s.box(CGRect(x: 5, y: 5, width: 10, height: 10), SIMD3(0, 1, 0), in: l)
        l.shouldRasterize = true
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        #expect(try s.show(at: 1) == 1 && isNear(s.pixel(20, 20), SIMD3(0, 255, 0)))
        l.position.x += 40
        #expect(try s.show(at: 2) == 0 && isNear(s.pixel(60, 20), SIMD3(0, 255, 0)) && isNear(s.pixel(20, 20), SIMD3(repeating: 255)))
        k.backgroundColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        #expect(try s.show(at: 3) == 1 && isNear(s.pixel(60, 20), SIMD3(255, 0, 0)))
    }
    @Test func `particles are the same for the same moment, and die out`() throws {
        let s = try Stage(), l = CAEmitterLayer(), c = CAEmitterCell(), k = CAEmitterCell()
        let dot = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: 1)!
        dot.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)); dot.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        // The one flies unseen, and leaves the other behind.
        k.contents = dot.makeImage(); k.birthRate = 20; k.lifetime = 0.5
        c.birthRate = 5; c.lifetime = 2; c.velocity = 20; c.emissionRange = 6; c.emitterCells = [k]
        l.frame = s.root.bounds; l.emitterPosition = CGPoint(x: 50, y: 50); l.emitterCells = [c]
        s.root.addSublayer(l)
        func pixels(_ t: Double) throws -> [UInt8] { try s.show(at: t); return try s.gpu.pixels(of: s.target) }
        let a = try pixels(4), b = try pixels(4.2), again = try pixels(4)
        #expect(a == again && a != b && a.contains { $0 < 100 } && s.renderer.isMoving(at: 1000))
        l.birthRate = 0
        #expect(try pixels(4.5).contains { $0 < 100 })
        #expect(try pixels(9).allSatisfy { $0 == 255 } && !s.renderer.isMoving(at: 9))
    }
    @Test func `a transition ends with what is there`() throws {
        let s = try Stage(), l = s.box(CGRect(x: 0, y: 0, width: 100, height: 100), SIMD3(1, 0, 0))
        try s.show(at: 1)
        let t = CATransition()
        t.duration = 1; t.timingFunction = CAMediaTimingFunction(name: .linear)
        l.add(t, forKey: "transition")
        CATransaction.begin(); CATransaction.setDisableActions(true); l.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1); CATransaction.commit()
        try s.show(at: 2)
        #expect(try isNear(s.pixel(50, 50), SIMD3(255, 0, 0)))
        try s.show(at: 2.5)
        let mid = try s.pixel(50, 50)
        #expect(mid.x > 60 && mid.z > 60)
        try s.show(at: 3.1)
        #expect(try isNear(s.pixel(50, 50), SIMD3(0, 0, 255)) && !s.renderer.isMoving(at: 3.1) && l.animationKeys() == nil)
    }
}

@MainActor @Suite struct LayerTests {
    private final class Helper: CALayerDelegate {
        var layouts = 0, asked: [String] = []
        func draw(_ layer: CALayer, in context: CGContext) { context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); context.fill(layer.bounds) }
        func layoutSublayers(of layer: CALayer) { layouts += 1 }
        func action(for layer: CALayer, forKey event: String) -> CALayerAction { asked.append(event); return event == "opacity" ? .none : .standard }
    }
    @Test func `a delegate draws, lays out and says what happens`() throws {
        let l = CALayer(), h = Helper(), c = CAContext(layer: l)
        l.bounds = CGRect(x: 0, y: 0, width: 4, height: 4); l.delegate = h; l.setNeedsDisplay()
        _ = c.commit(atTime: 0)
        #expect(try #require(l.contents?.dataProvider?.data)[0..<4] == [0, 255, 0, 255] && h.layouts == 1)
        l.opacity = 0.5; l.position.x = 20
        #expect(l.animationKeys() == ["position"] && h.asked == ["opacity", "position"])
        let slow = CABasicAnimation(); slow.duration = 3
        l.actions = ["cornerRadius": .animation(slow), "position": .none]
        l.removeAllAnimations(); l.cornerRadius = 2; l.position.x = 0
        #expect(l.animationKeys() == ["cornerRadius"] && l.animation(forKey: "cornerRadius")?.duration == 3)
        l.actions = nil; l.needsDisplayOnBoundsChange = true
        _ = c.commit(atTime: 1); l.bounds.size.width = 6; _ = c.commit(atTime: 2)
        #expect(l.contents?.width == 6)
        weak var gone: Helper?
        do { let h = Helper(); gone = h; l.delegate = h }
        #expect(gone == nil && l.delegate == nil)
    }
    @Test func `layers go along with the one they are in`() {
        let p = CALayer(), a = CALayer(), b = CALayer(), c = CALayer()
        p.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        for l in [a, b, c] { l.frame = CGRect(x: 10, y: 10, width: 30, height: 30); p.addSublayer(l) }
        a.autoresizingMask = [.layerWidthSizable, .layerMinYMargin]; b.autoresizingMask = [.layerMinXMargin, .layerWidthSizable, .layerMaxXMargin]
        p.bounds.size = CGSize(width: 200, height: 150)
        #expect(a.frame == CGRect(x: 10, y: 60, width: 130, height: 30) && b.frame == CGRect(x: 20, y: 10, width: 60, height: 30) && c.frame == CGRect(x: 10, y: 10, width: 30, height: 30))
    }
    @Test func `what isn't seen is scrolled to`() {
        let s = CAScrollLayer(), page = CALayer(), l = CALayer()
        s.frame = CGRect(x: 0, y: 0, width: 100, height: 100); s.masksToBounds = true
        page.frame = CGRect(x: 0, y: 0, width: 300, height: 1000); l.frame = CGRect(x: 50, y: 400, width: 100, height: 40)
        s.addSublayer(page); page.addSublayer(l)
        #expect(l.visibleRect == .zero && page.visibleRect == CGRect(x: 0, y: 0, width: 100, height: 100))
        s.scrollMode = .vertically
        l.scrollRectToVisible(l.bounds)
        #expect(s.bounds.origin == CGPoint(x: 0, y: 340) && l.visibleRect == CGRect(x: 0, y: 0, width: 50, height: 40))
        s.scrollMode = .both; l.scroll(CGPoint(x: 10, y: 0))
        #expect(s.bounds.origin == CGPoint(x: 60, y: 400))
    }
    @Test func `there is a value for every key`() {
        var one = 0.0
        if case .vector(let v)? = CALayer.defaultValue(forKey: "opacity") { one = v.x }
        #expect(one == 1 && CALayer.defaultValue(forKey: "nothing") == nil)
        let a = CACurrentMediaTime(); #expect(a > 0 && CACurrentMediaTime() >= a)
    }
}

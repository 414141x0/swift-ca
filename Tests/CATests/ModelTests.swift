import CA
import CARendering
import CG
import GPU
import GPUMetal
import Testing
import Timing

@MainActor @Suite struct ModelTests {
    private final class Listener: CAAnimationDelegate {
        var all: [String] = []
        func animationDidStart(_ animation: CAAnimation) { all.append("start") }
        func animationDidStop(_ animation: CAAnimation, finished: Bool) { all.append(finished ? "end" : "removed") }
    }
    private func shown() -> (CALayer, CAContext) { let l = CALayer(), c = CAContext(layer: l); _ = c.commit(atTime: 1); return (l, c) }

    @Test func `what is shown moves when it is changed, and goes on from where it is`() {
        let (l, c) = shown()
        l.position = CGPoint(x: 100, y: 0)
        #expect(l.position.x == 100 && l.animationKeys() == ["position"])
        _ = c.commit(atTime: 2)
        let early = l.presentation(atTime: 2.1).position.x
        #expect(l.presentation(atTime: 2).position.x == 0 && early > 20 && early < 95 && l.presentation(atTime: 2.3).position.x == 100)
        l.position = CGPoint(x: -100, y: 0)
        _ = c.commit(atTime: 2.1)
        #expect((l.presentation(atTime: 2.1).position.x - early).magnitude < 1e-6)
        _ = c.commit(atTime: 3)
        #expect(l.animationKeys() == nil)
    }
    @Test func `transactions say how long it takes, or that it takes no time`() {
        let (l, c) = shown()
        var isDone = false
        CATransaction.begin(); CATransaction.setDisableActions(true); l.opacity = 0.5; CATransaction.commit()
        #expect(l.animationKeys() == nil)
        CATransaction.begin(); CATransaction.setCompletionBlock { isDone = true }; CATransaction.setAnimationDuration(2); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        l.opacity = 1
        CATransaction.commit()
        _ = c.commit(atTime: 5)
        #expect((l.presentation(atTime: 6).opacity - 0.75).magnitude < 1e-5 && !isDone && (c.nextEnd - 7).magnitude < 1e-9)
        _ = c.commit(atTime: 7.1)
        #expect(isDone)
    }
    @Test func `delegates hear when it starts and ends`() {
        let (l, c) = shown(), a = Listener(), b = Listener()
        for (d, key) in [(a, "a"), (b, "b")] { let x = CABasicAnimation(keyPath: "opacity"); x.fromValue = 0; x.delegate = d; x.duration = 1; l.add(x, forKey: key) }
        _ = c.commit(atTime: 1); l.removeAnimation(forKey: "b"); _ = c.commit(atTime: 3)
        #expect(a.all == ["start", "end"] && b.all == ["start", "removed"])
    }
    @Test func `layers know where they are`() throws {
        let root = CALayer(), a = CALayer(), b = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 100, height: 100); a.frame = CGRect(x: 10, y: 20, width: 50, height: 50); b.frame = CGRect(x: 5, y: 5, width: 20, height: 10)
        root.addSublayer(a); a.addSublayer(b)
        #expect(b.superlayer === a && a.sublayers?.count == 1)
        #expect(b.convert(CGPoint(x: 1, y: 1), to: root) == CGPoint(x: 16, y: 26) && root.convert(CGPoint(x: 16, y: 26), to: b) == CGPoint(x: 1, y: 1))
        #expect(root.hitTest(CGPoint(x: 16, y: 26)) === b && root.hitTest(CGPoint(x: 50, y: 60)) === a && root.hitTest(CGPoint(x: 90, y: 90)) === root && root.hitTest(CGPoint(x: 190, y: 90)) == nil)
        a.setAffineTransform(CGAffineTransform(scaleX: 2, y: 2))
        #expect(a.frame == CGRect(x: -15, y: -5, width: 100, height: 100))
        a.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        #expect(a.bounds.size == CGSize(width: 20, height: 20) && a.frame == CGRect(x: 0, y: 0, width: 40, height: 40))
        root.addSublayer(b)
        #expect(a.sublayers == nil && root.sublayers?.count == 2 && b.superlayer === root)
        root.insertSublayer(b, below: a)
        #expect(root.sublayers?.first === b)
        b.removeFromSuperlayer()
        #expect(b.superlayer == nil && root.sublayers?.count == 1)
    }
    @Test func `nobody keeps a layer that isn't needed`() {
        weak var parent: CALayer?, child: CALayer?
        do {
            let p = CALayer(), c = CALayer(), m = CALayer()
            p.addSublayer(c); c.mask = m; parent = p; child = c
            _ = CAContext(layer: p).commit(atTime: 0)
        }
        #expect(parent == nil && child == nil)
    }
    @Test func `layout and drawing happen before it is shown, once`() throws {
        final class Two: CALayer {
            var layouts = 0, drawings = 0
            override func layoutSublayers() { layouts += 1; sublayers?.first?.frame = CGRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height) }
            override func draw(in context: CGContext) { drawings += 1; context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 2, height: 1)) }
        }
        let l = Two(), k = CALayer(), c = CAContext(layer: l)
        l.addSublayer(k); l.bounds = CGRect(x: 0, y: 0, width: 4, height: 4); l.setNeedsDisplay()
        let first = try #require(c.commit(atTime: 0))
        #expect(k.bounds.width == 2 && l.layouts == 1 && l.drawings == 1 && first.changes.count == 2)
        // The top is at the top.
        let p = try #require(l.contents?.dataProvider?.data)
        #expect(Array(p[0..<4]) == [255, 0, 0, 255] && p[8..<12].allSatisfy { $0 == 0 } && p[16..<20].allSatisfy { $0 == 0 })
        #expect(c.commit(atTime: 1) == nil)
        k.backgroundColor = .black
        #expect(try #require(c.commit(atTime: 2)).changes.count == 1 && l.layouts == 1)
    }
    @Test func `time goes on in a layer as it says`() {
        let (l, _) = shown(), k = CALayer()
        l.addSublayer(k); l.speed = 2; k.beginTime = 10; k.timeOffset = 3
        #expect(k.convertTime(8, from: nil) == 9 && k.convertTime(9, to: nil) == 8 && k.convertTime(9, to: l) == 16)
        l.speed = 0; l.timeOffset = 5
        #expect(l.convertTime(1000, from: nil) == 5)
    }
    @Test func `key paths lead to parts of values`() {
        let l = CALayer()
        l.setValue(CATransform3D.rotation(0.5, x: 0, y: 0, z: 1), forKeyPath: "transform"); l.setValue(2.0, forKeyPath: "transform.scale.x"); l.setValue(30, forKeyPath: "bounds.size.width")
        func number(_ k: String) -> Double? { if case .vector(let v)? = l.value(forKeyPath: k) { v.x } else { nil } }
        #expect((number("transform.rotation.z")! - 0.5).magnitude < 1e-9 && (number("transform.scale.x")! - 2).magnitude < 1e-9 && number("bounds.size.width") == 30 && l.value(forKeyPath: "nothing") == nil)
    }

    @Test("Springs say about themselves what Apple's do")
    func springValues() {
        // Measured with QuartzCore.
        for (bounce, damping) in [(0.2, 20.106192982974676), (-0.3, 35.90391604102621)] {
            let a = CASpringAnimation(perceptualDuration: 0.5, bounce: bounce)
            #expect(abs(a.stiffness - 157.91367041742973) < 1e-9 && abs(a.damping - damping) < 1e-9)
            #expect(a.allowsOverdamping && abs(a.perceptualDuration - 0.5) < 1e-9 && abs(a.bounce - bounce) < 1e-9)
        }
        let a = CASpringAnimation()
        #expect(!a.allowsOverdamping && abs(a.perceptualDuration - 0.6283185307179586) < 1e-9 && a.bounce == 0.5)
        a.mass = 2; a.stiffness = 200; a.damping = 60
        #expect(abs(a.bounce + 1 / 3) < 1e-9 && abs(a.perceptualDuration - 0.6283185307179586) < 1e-9)
        // It moves as if it had just enough friction, until more is allowed.
        let quick = a.settlingDuration, early = a.spring.value(time: 0.2)
        #expect(abs(a.spring.damping - 40) < 1e-9)
        a.allowsOverdamping = true
        #expect(a.spring.damping == 60 && a.settlingDuration > quick && a.spring.value(time: 0.2) < early)
    }
    @Test("What runs at the end of a transaction can be asked for")
    func completionBlock() {
        var n = 0
        #expect(CATransaction.completionBlock() == nil)
        CATransaction.begin()
        CATransaction.setCompletionBlock { n += 1 }
        let old = CATransaction.completionBlock()
        CATransaction.setCompletionBlock { old?(); n += 10 }
        CATransaction.commit()
        #expect(n == 11)
    }
    @Test func `curves and springs arrive`() {
        for c in [UnitCurve.linear, .easeIn, .easeOut, .easeInOut, .standard, UnitCurve(1, 0, 0, 1)] {
            #expect(c.value(at: 0) == 0 && c.value(at: 1) == 1)
            for i in 1..<100 { #expect(c.value(at: Double(i) / 100) >= c.value(at: Double(i - 1) / 100)) }
        }
        #expect((UnitCurve.easeInOut.value(at: 0.5) - 0.5).magnitude < 1e-9)
        for b in [-0.5, 0, 0.15, 0.5, 0.9] {
            let s = Spring(duration: 0.5, bounce: b), t = s.settlingDuration()
            for i in 0..<200 { #expect((s.value(time: t + Double(i) / 100) - 1).magnitude < 0.0015) }
            // Going on from the middle is the same as never having been asked.
            let (v, w) = s.displacement(from: 1, time: 0.1), a = s.displacement(from: v, velocity: w, time: 0.13).value, z = s.displacement(from: 1, time: 0.23).value
            #expect((a - z).magnitude < 1e-9)
        }
    }
}

// The same source is compiled twice: with Apple's Core Animation, and with this package.
#if APPLE
import CoreImage
import QuartzCore
#else
import CA
import CG
#endif

public struct Scene: Sendable {
    public let name: String, time: Double
    public let build: @MainActor @Sendable (CALayer) -> Void
    init(_ name: String, at time: Double = 0, _ build: @escaping @MainActor @Sendable (CALayer) -> Void) { self.name = name; self.time = time; self.build = build }
}

private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
private let red = rgb(0.9, 0.2, 0.15), blue = rgb(0.1, 0.35, 0.9), green = rgb(0.1, 0.7, 0.35), yellow = rgb(1, 0.8, 0.1), black = rgb(0, 0, 0)

private func image(_ w: Int, _ h: Int) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // Apple's renderer has y pointing up here, and so pictures upside down.
    #if APPLE
    c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1)
    #endif
    for y in 0..<4 { for x in 0..<4 { c.setFillColor(rgb(CGFloat(x) / 3, CGFloat(y) / 3, 0.5)); c.fill(CGRect(x: x * w / 4, y: y * h / 4, width: w / 4 + 1, height: h / 4 + 1)) } }
    return c.makeImage()!
}
@MainActor private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor?, in parent: CALayer) -> CALayer {
    let l = CALayer()
    l.frame = CGRect(x: x, y: y, width: w, height: h); l.backgroundColor = color
    parent.addSublayer(l)
    return l
}
@MainActor private func star(in parent: CALayer) -> CAShapeLayer {
    let l = CAShapeLayer(), p = CGMutablePath()
    p.move(to: CGPoint(x: 80, y: 0)); p.addLine(to: CGPoint(x: 130, y: 150)); p.addLine(to: CGPoint(x: 0, y: 55)); p.addLine(to: CGPoint(x: 160, y: 55)); p.addLine(to: CGPoint(x: 30, y: 150)); p.closeSubpath()
    l.path = p; l.frame = CGRect(x: 20, y: 20, width: 160, height: 150)
    parent.addSublayer(l)
    return l
}
@MainActor private func animated(_ parent: CALayer, _ a: CAAnimation, _ edit: (CALayer) -> Void = { _ in }) {
    let l = box(60, 60, 60, 40, red, in: parent)
    edit(l); a.fillMode = .both; a.isRemovedOnCompletion = false; a.beginTime = 10
    l.add(a, forKey: "a")
}
@MainActor private func basic(_ key: String, _ from: Double?, _ to: Double?, by: Double? = nil, _ f: CAMediaTimingFunctionName = .linear) -> CABasicAnimation {
    let a = CABasicAnimation(keyPath: key)
    a.fromValue = from; a.toValue = to; a.byValue = by; a.duration = 1; a.timingFunction = CAMediaTimingFunction(name: f)
    return a
}

#if APPLE
private func blur(_ r: Double) -> [Any] { [CIFilter(name: "CIGaussianBlur", parameters: ["inputRadius": r])!] }
private func mode(_ n: String) -> Any { n }
#else
private func blur(_ r: Double) -> [CAFilter] { [.gaussianBlur(radius: r)] }
private func mode(_ n: String) -> CACompositingFilter { CACompositingFilter(rawValue: n) }
#endif
@MainActor private func stripes(in r: CALayer) { for i in 0..<10 { _ = box(CGFloat(i) * 20, 0, 10, 200, i % 2 == 0 ? red : yellow, in: r) } }

public let scenes: [Scene] = [
    Scene("boxes") { r in _ = box(10, 10, 80, 50, red, in: r); _ = box(50, 40, 100, 80, rgb(0.1, 0.35, 0.9, 0.5), in: r); _ = box(30.5, 130.25, 50, 40.5, green, in: r) },
    Scene("circular corners") { r in let l = box(20, 20, 160, 100, blue, in: r); l.cornerRadius = 32 },
    Scene("continuous corners") { r in let l = box(20, 20, 160, 120, blue, in: r); l.cornerRadius = 36; l.cornerCurve = .continuous },
    Scene("some corners") { r in let l = box(20, 20, 160, 100, blue, in: r); l.cornerRadius = 30; l.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMaxYCorner] },
    Scene("borders") { r in
        let l = box(20, 20, 120, 80, yellow, in: r); l.cornerRadius = 20; l.borderWidth = 6; l.borderColor = red
        _ = box(-10, 30, 60, 30, green, in: l)
    },
    Scene("clips") { r in
        let l = box(30, 30, 120, 120, yellow, in: r); l.cornerRadius = 40; l.masksToBounds = true
        let m = box(40, -20, 100, 100, red, in: l); m.setAffineTransform(CGAffineTransform(rotationAngle: 0.4)); m.masksToBounds = true; m.cornerRadius = 20
        _ = box(50, 40, 80, 80, blue, in: m)
    },
    Scene("turned") { r in let l = box(50, 60, 100, 60, red, in: r); l.setAffineTransform(CGAffineTransform(rotationAngle: 0.5).scaledBy(x: 1.2, y: 0.8)); l.cornerRadius = 12; _ = box(10, 10, 30, 30, blue, in: l) },
    Scene("perspective") { r in
        var t = CATransform3DIdentity
        t.m34 = -1 / 300; r.sublayerTransform = t
        let l = box(40, 40, 120, 120, blue, in: r); l.transform = CATransform3DMakeRotation(0.9, 0, 1, 0); l.cornerRadius = 20
        let m = box(20, 20, 80, 80, yellow, in: l); m.transform = CATransform3DMakeRotation(0.9, 0, 1, 0)
    },
    Scene("in space") { r in
        var t = CATransform3DIdentity
        t.m34 = -1 / 300; r.sublayerTransform = t
        let s = CATransformLayer(); s.frame = CGRect(x: 40, y: 40, width: 120, height: 120); s.transform = CATransform3DMakeRotation(0.7, 1, 1, 0); r.addSublayer(s)
        let a = box(0, 0, 120, 120, blue, in: s), b = box(20, 20, 80, 80, red, in: s)
        a.zPosition = -30; b.zPosition = 30
    },
    Scene("anchors") { r in let l = box(60, 60, 80, 80, green, in: r); l.anchorPoint = CGPoint(x: 0, y: 1); l.transform = CATransform3DMakeRotation(0.3, 0, 0, 1); l.bounds = CGRect(x: 10, y: 10, width: 80, height: 60); _ = box(10, 10, 20, 20, red, in: l) },
    Scene("order") { r in let a = box(20, 20, 80, 80, red, in: r); _ = box(60, 60, 80, 80, blue, in: r); a.zPosition = 1 },
    Scene("opacity as a whole") { r in let l = box(20, 20, 120, 120, red, in: r); l.opacity = 0.5; _ = box(40, 40, 120, 60, blue, in: l) },
    Scene("opacity of each") { r in let l = box(20, 20, 120, 120, red, in: r); l.opacity = 0.5; l.allowsGroupOpacity = false; _ = box(40, 40, 120, 60, blue, in: l) },
    Scene("masks") { r in
        let l = box(20, 20, 150, 150, red, in: r), m = CALayer()
        m.frame = CGRect(x: 20, y: 20, width: 90, height: 90); m.backgroundColor = black; m.cornerRadius = 45; m.opacity = 0.8
        l.mask = m; _ = box(50, 50, 80, 80, blue, in: l)
    },
    Scene("shadows") { r in let l = box(50, 40, 100, 80, yellow, in: r); l.cornerRadius = 16; l.shadowOpacity = 0.6; l.shadowRadius = 8; l.shadowOffset = CGSize(width: 5, height: 10) },
    Scene("shadow of a path") { r in
        let l = box(50, 40, 100, 80, yellow, in: r); l.shadowOpacity = 0.8; l.shadowRadius = 5; l.shadowOffset = CGSize(width: 0, height: 0); l.shadowColor = blue
        l.shadowPath = CGPath(ellipseIn: CGRect(x: -20, y: -20, width: 140, height: 120), transform: nil)
    },
    Scene("pictures") { r in
        for (i, g) in [CALayerContentsGravity.resize, .resizeAspect, .resizeAspectFill, .center].enumerated() {
            let l = box(CGFloat(i % 2) * 90 + 10, CGFloat(i / 2) * 90 + 10, 80, 60, yellow, in: r)
            l.contents = i == 3 ? image(40, 40) : image(320, 320); l.contentsGravity = g; l.masksToBounds = true; l.cornerRadius = 10
        }
    },
    Scene("a part of a picture") { r in let l = box(20, 20, 120, 80, nil, in: r); l.contents = image(400, 400); l.contentsRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5) },
    Scene("shapes") { r in let l = star(in: r); l.fillColor = red; l.strokeColor = blue; l.lineWidth = 4 },
    Scene("even-odd, round, dashed") { r in
        let l = star(in: r); l.fillColor = yellow; l.fillRule = .evenOdd; l.strokeColor = blue; l.lineWidth = 5; l.lineCap = .round; l.lineJoin = .round; l.lineDashPattern = [12, 9]; l.lineDashPhase = 4
    },
    Scene("a part of a line") { r in let l = star(in: r); l.fillColor = nil; l.strokeColor = green; l.lineWidth = 6; l.strokeStart = 0.15; l.strokeEnd = 0.7 },
    Scene("turned shapes") { r in let l = star(in: r); l.fillColor = red; l.setAffineTransform(CGAffineTransform(rotationAngle: 0.3).scaledBy(x: 0.8, y: 0.8)) },
    Scene("gradients") { r in
        let l = CAGradientLayer(); l.frame = CGRect(x: 10, y: 10, width: 180, height: 80); l.colors = [red, yellow, blue]; l.locations = [0, 0.3, 1]; l.startPoint = CGPoint(x: 0, y: 0); l.endPoint = CGPoint(x: 1, y: 1); l.cornerRadius = 20; r.addSublayer(l)
        let m = CAGradientLayer(); m.frame = CGRect(x: 10, y: 100, width: 180, height: 80); m.colors = [red, rgb(0, 0, 1, 0)]; r.addSublayer(m)
    },
    Scene("round gradients") { r in
        let l = CAGradientLayer(); l.type = .radial; l.frame = CGRect(x: 10, y: 10, width: 180, height: 80); l.colors = [red, yellow, blue]; l.startPoint = CGPoint(x: 0.5, y: 0.5); l.endPoint = CGPoint(x: 0.9, y: 1); r.addSublayer(l)
        let m = CAGradientLayer(); m.type = .conic; m.frame = CGRect(x: 60, y: 100, width: 90, height: 90); m.colors = [red, yellow, blue, red]; m.startPoint = CGPoint(x: 0.5, y: 0.5); m.endPoint = CGPoint(x: 0.5, y: 0); r.addSublayer(m)
    },
    Scene("copies") { r in
        let l = CAReplicatorLayer(); l.frame = CGRect(x: 0, y: 0, width: 200, height: 200); l.instanceCount = 8; l.instanceTransform = CATransform3DMakeRotation(.pi / 4, 0, 0, 1)
        l.instanceColor = rgb(1, 1, 1); l.instanceRedOffset = -0.1; l.instanceAlphaOffset = -0.08
        r.addSublayer(l); _ = box(90, 20, 20, 40, rgb(1, 0.8, 0.6), in: l)
    },
    Scene("upside down") { r in
        let l = box(20, 30, 140, 120, yellow, in: r); l.isGeometryFlipped = true; l.cornerRadius = 30; l.maskedCorners = [.layerMinXMinYCorner]; l.setAffineTransform(CGAffineTransform(rotationAngle: 0.2))
        _ = box(10, 10, 40, 20, red, in: l)
        let m = box(60, 20, 50, 60, blue, in: l); m.contents = image(40, 40); m.contentsGravity = .top; m.shadowOpacity = 0.5; m.shadowOffset = CGSize(width: 4, height: 8)
        let s = star(in: l); s.setAffineTransform(CGAffineTransform(scaleX: 0.3, y: 0.3)); s.fillColor = green
    },
    Scene("upside down around an anchor") { r in
        let l = box(40, 40, 100, 80, yellow, in: r); l.isGeometryFlipped = true; l.anchorPoint = CGPoint(x: 0, y: 0.2); l.bounds = CGRect(x: 10, y: 20, width: 100, height: 80); l.setAffineTransform(CGAffineTransform(rotationAngle: 0.3))
        _ = box(20, 30, 40, 20, red, in: l)
        let g = CAGradientLayer(); g.frame = CGRect(x: 70, y: 30, width: 30, height: 60); g.colors = [red, blue]; l.addSublayer(g)
    },
    Scene("upside down twice, with pictures") { r in
        let l = box(10, 10, 180, 180, yellow, in: r); l.isGeometryFlipped = true; l.contents = image(320, 320); l.contentsRect = CGRect(x: 0, y: 0.25, width: 0.5, height: 0.5)
        let m = box(20, 20, 100, 100, nil, in: l); m.isGeometryFlipped = true; m.contents = image(320, 320); m.isDoubleSided = false; _ = box(5, 5, 20, 10, blue, in: m)
        let n = box(130, 20, 40, 100, nil, in: l); n.contents = image(320, 320); n.contentsCenter = CGRect(x: 0.25, y: 0.25, width: 0.25, height: 0.5); n.isDoubleSided = false; n.contentsScale = 16
    },
    Scene("position", at: 10.3) { r in animated(r, basic("position.x", 40, 160)) },
    Scene("ease in and out", at: 10.3) { r in animated(r, basic("position.x", 40, 160, .easeInEaseOut)) },
    Scene("ease by default", at: 10.2) { r in animated(r, basic("position.y", 40, 160, .default)) },
    Scene("only from", at: 10.4) { r in animated(r, basic("position.x", 160, nil)) },
    Scene("only by", at: 10.4) { r in animated(r, basic("position.x", nil, nil, by: 50)) },
    Scene("to and by", at: 10.4) { r in animated(r, basic("position.x", nil, 150, by: 50)) },
    Scene("added", at: 10.5) { r in let a = basic("position.x", 0, 60); a.isAdditive = true; animated(r, a) },
    Scene("again and again", at: 12.4) { r in let a = basic("position.x", 0, 20); a.isAdditive = true; a.isCumulative = true; a.repeatCount = 5; animated(r, a) },
    Scene("to and fro", at: 11.3) { r in let a = basic("position.x", 40, 160); a.autoreverses = true; a.repeatCount = 2; animated(r, a) },
    Scene("before it starts", at: 9) { r in animated(r, basic("position.x", 160, 40)) },
    Scene("after its end", at: 15) { r in let a = basic("position.x", 40, 160); a.repeatCount = 1.5; animated(r, a) },
    Scene("twice as fast, later", at: 10.2) { r in let a = basic("position.x", 40, 160); a.speed = 2; a.timeOffset = 0.2; animated(r, a) },
    Scene("turning", at: 10.5) { r in animated(r, basic("transform.rotation.z", 0, 2)) },
    Scene("growing", at: 10.5) { r in animated(r, basic("transform.scale", 1, 2)) },
    Scene("wider", at: 10.5) { r in animated(r, basic("bounds.size.width", 20, 120)) },
    Scene("rounder", at: 10.5) { r in animated(r, basic("cornerRadius", 0, 20)) },
    Scene("fading", at: 10.25) { r in animated(r, basic("opacity", 0, 1)) },
    Scene("another transform", at: 10.4) { r in
        let a = CABasicAnimation(keyPath: "transform"); a.duration = 1; a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.fromValue = CATransform3DMakeRotation(0.2, 0, 0, 1); a.toValue = CATransform3DScale(CATransform3DMakeRotation(2.4, 0, 0, 1), 2, 1.5, 1)
        animated(r, a)
    },
    Scene("another colour", at: 10.5) { r in
        let a = CABasicAnimation(keyPath: "backgroundColor"); a.duration = 1; a.fromValue = red; a.toValue = rgb(0, 0.5, 1, 0.4)
        animated(r, a)
    },
    Scene("a spring", at: 10.25) { r in let a = CASpringAnimation(keyPath: "position.x"); a.fromValue = 40; a.toValue = 140; a.duration = 2; animated(r, a) },
    Scene("a stiff spring", at: 10.15) { r in let a = CASpringAnimation(perceptualDuration: 0.5, bounce: 0.3); a.keyPath = "position.x"; a.fromValue = 40; a.toValue = 140; a.initialVelocity = 3; a.duration = 2; animated(r, a) },
    Scene("a heavy one", at: 10.5) { r in let a = CASpringAnimation(keyPath: "position.x"); a.mass = 2; a.stiffness = 120; a.damping = 50; a.fromValue = 40; a.toValue = 140; a.duration = 3; animated(r, a) },
    Scene("keyframes", at: 10.6) { r in
        let a = CAKeyframeAnimation(keyPath: "position.x"); a.values = [40, 150, 80]; a.keyTimes = [0, 0.4, 1]; a.duration = 1
        a.timingFunctions = [CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn)]
        animated(r, a)
    },
    Scene("keyframes one by one", at: 10.6) { r in let a = CAKeyframeAnimation(keyPath: "position.x"); a.values = [40, 150, 80]; a.duration = 1; a.calculationMode = .discrete; animated(r, a) },
    Scene("even pace", at: 10.5) { r in let a = CAKeyframeAnimation(keyPath: "position.x"); a.values = [40, 60, 160]; a.duration = 1; a.calculationMode = .paced; animated(r, a) },
    Scene("around the values", at: 10.4) { r in
        let a = CAKeyframeAnimation(keyPath: "position"); a.values = [CGPoint(x: 30, y: 30), CGPoint(x: 160, y: 50), CGPoint(x: 150, y: 160), CGPoint(x: 40, y: 150)]; a.duration = 1; a.calculationMode = .cubic
        animated(r, a)
    },
    Scene("along a path", at: 10.4) { r in
        let a = CAKeyframeAnimation(keyPath: "position"), p = CGMutablePath()
        p.move(to: CGPoint(x: 30, y: 40)); p.addCurve(to: CGPoint(x: 160, y: 150), control1: CGPoint(x: 160, y: 20), control2: CGPoint(x: 40, y: 180)); p.addLine(to: CGPoint(x: 60, y: 150))
        a.path = p; a.duration = 1; animated(r, a)
    },
    Scene("along a path, evenly and turning", at: 10.4) { r in
        let a = CAKeyframeAnimation(keyPath: "position"), p = CGMutablePath()
        p.move(to: CGPoint(x: 30, y: 40)); p.addCurve(to: CGPoint(x: 160, y: 150), control1: CGPoint(x: 160, y: 20), control2: CGPoint(x: 40, y: 180))
        a.path = p; a.duration = 1; a.calculationMode = .paced; a.rotationMode = .rotateAuto; animated(r, a)
    },
    Scene("several", at: 10.5) { r in
        let g = CAAnimationGroup(); g.duration = 1
        let late = basic("opacity", 0.2, 1); late.beginTime = 0.2; late.duration = 0.6
        g.animations = [basic("position.x", 40, 160), late]; animated(r, g)
    },
    Scene("a slow layer", at: 11) { r in r.speed = 0.5; r.beginTime = 9; animated(r, { let a = basic("position.x", 40, 160); return a }()) { _ in } },
    Scene("a line that is drawn", at: 10.5) { r in
        let l = star(in: r); l.fillColor = nil; l.strokeColor = green; l.lineWidth = 6
        let a = basic("strokeEnd", 0, 1); a.beginTime = 10; a.fillMode = .both; a.isRemovedOnCompletion = false; l.add(a, forKey: nil)
    },
    Scene("one shape becomes another", at: 10.5) { r in
        let l = CAShapeLayer(); l.fillColor = blue; r.addSublayer(l)
        let a = CABasicAnimation(keyPath: "path"); a.duration = 1; a.beginTime = 10; a.fillMode = .both; a.isRemovedOnCompletion = false
        a.fromValue = CGPath(rect: CGRect(x: 20, y: 20, width: 40, height: 40), transform: nil); a.toValue = CGPath(rect: CGRect(x: 60, y: 80, width: 120, height: 80), transform: nil)
        l.add(a, forKey: nil)
    },
    Scene("a blurred layer") { r in stripes(in: r); let l = box(50, 50, 80, 80, blue, in: r); l.filters = blur(6) },
    Scene("a very soft layer") { r in let l = box(60, 60, 80, 80, blue, in: r); l.filters = blur(20) },
    Scene("ways to go together") { r in
        stripes(in: r)
        let all = ["multiplyBlendMode", "screenBlendMode", "overlayBlendMode", "darkenBlendMode", "lightenBlendMode", "colorDodgeBlendMode", "colorBurnBlendMode", "softLightBlendMode",
                   "hardLightBlendMode", "differenceBlendMode", "exclusionBlendMode", "hueBlendMode", "saturationBlendMode", "colorBlendMode", "luminosityBlendMode"]
        for (i, n) in all.enumerated() { let l = box(CGFloat(i % 4) * 50 + 5, CGFloat(i / 4) * 50 + 5, 40, 40, rgb(0.3, 0.6, 0.8, i % 2 == 0 ? 1 : 0.6), in: r); l.compositingFilter = mode(n) }
    },
    Scene("kept as a picture") { r in
        let l = box(40, 40, 120, 80, blue, in: r); l.cornerRadius = 20; l.shouldRasterize = true; l.setAffineTransform(CGAffineTransform(rotationAngle: 0.3)); _ = box(20, 20, 40, 90, yellow, in: l); l.opacity = 0.7
    },
    Scene("turned by a number", at: 10.4) { r in let a = basic("transform", 0, 2); a.valueFunction = CAValueFunction(name: .rotateZ); animated(r, a) },
]

/// Many sparks. Where each is, is left to chance, so only all of them together can be compared.
public let sparks = Scene("sparks", at: 10) { r in
    let l = CAEmitterLayer(), c = CAEmitterCell()
    l.frame = CGRect(x: 0, y: 0, width: 200, height: 200); l.emitterPosition = CGPoint(x: 40, y: 60); l.beginTime = 1; l.emitterShape = .rectangle; l.emitterMode = .volume; l.emitterSize = CGSize(width: 20, height: 10)
    c.contents = dot(); c.birthRate = 500; c.lifetime = 2; c.lifetimeRange = 1; c.velocity = 50; c.velocityRange = 20; c.emissionLongitude = 0.4; c.emissionRange = 0.6; c.yAcceleration = 25
    c.scale = 0.5; c.scaleRange = 0.2; c.scaleSpeed = 0.1; c.color = rgb(0, 0, 0, 0.5); c.alphaSpeed = -0.15
    l.emitterCells = [c]; r.addSublayer(l)
}
private func dot() -> CGImage {
    let c = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(rgb(1, 1, 1)); c.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    return c.makeImage()!
}

/// A change of what has been shown, and what is seen on the way.
public struct Change: Sendable {
    public let before: Scene, after: @MainActor @Sendable (CALayer) -> Void
    init(_ type: CATransitionType, _ way: CATransitionSubtype, at time: Double) {
        before = Scene("\(type.rawValue) \(way.rawValue) \(time)", at: time) { r in let l = box(30, 30, 140, 120, yellow, in: r); l.masksToBounds = true; _ = box(20, 20, 60, 60, red, in: l) }
        after = { r in
            let l = r.sublayers![0]
            l.sublayers![0].removeFromSuperlayer(); l.backgroundColor = green; _ = box(60, 40, 50, 60, blue, in: l)
            let t = CATransition()
            t.type = type; t.subtype = way; t.duration = 1; t.beginTime = 10; t.fillMode = .both; t.isRemovedOnCompletion = false
            t.timingFunction = CAMediaTimingFunction(name: .linear)
            l.add(t, forKey: "transition")
        }
    }
}
public let changes = [CATransitionType.fade, .push, .moveIn, .reveal].flatMap { type in [(CATransitionSubtype.fromLeft, 10.3), (.fromRight, 10.7)].map { Change(type, $0.0, at: $0.1) } }

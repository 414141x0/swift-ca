import AppleScenes
import CA
import CARendering
import CG
import GPU
import GPUMetal
import Metal
import OwnScenes
import QuartzCore
import Foundation
import Testing

/// Both draw the same scenes, and the pictures have to be the same.
@MainActor @Suite(.serialized) struct SceneTests {
    static let size = 200
    static let device = MTLCreateSystemDefaultDevice()!

    static func apple(_ s: AppleScenes.Scene, then change: ((QuartzCore.CALayer) -> Void)? = nil) -> [UInt8] {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        let texture = device.makeTexture(descriptor: d)!, queue = device.makeCommandQueue()!
        let root = QuartzCore.CALayer(), r = QuartzCore.CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: CoreGraphics.CGColorSpace(name: CoreGraphics.CGColorSpace.sRGB)!, kCARendererMetalCommandQueue: queue])
        QuartzCore.CATransaction.begin(); QuartzCore.CATransaction.setDisableActions(true)
        root.frame = CoreGraphics.CGRect(x: 0, y: 0, width: size, height: size); root.backgroundColor = CoreGraphics.CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        s.build(root)
        r.layer = root; r.bounds = CoreGraphics.CGRect(x: 0, y: 0, width: size, height: size)
        QuartzCore.CATransaction.commit(); QuartzCore.CATransaction.flush()
        r.beginFrame(atTime: s.time, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
        if let change {
            QuartzCore.CATransaction.begin(); QuartzCore.CATransaction.setDisableActions(true); change(root); QuartzCore.CATransaction.commit(); QuartzCore.CATransaction.flush()
            r.beginFrame(atTime: s.time, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
        }
        let done = queue.makeCommandBuffer()!
        done.commit(); done.waitUntilCompleted()
        var p = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&p, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return p
    }
    static func own(_ s: OwnScenes.Scene, then change: ((CA.CALayer) -> Void)? = nil) throws -> [UInt8] {
        var gpu = try MetalDevice(device), r = try CARendering.CARenderer(&gpu)
        let root = CA.CALayer(), context = CAContext(layer: root), target = try gpu.makeTexture(width: size, height: size, format: .bgra8)
        root.frame = CG.CGRect(x: 0, y: 0, width: size, height: size); root.backgroundColor = CG.CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        s.build(root)
        r.apply(try #require(context.commit(atTime: s.time)))
        #expect(context.commit(atTime: s.time) == nil)
        if let change { CA.CATransaction.begin(); CA.CATransaction.setDisableActions(true); change(root); CA.CATransaction.commit(); r.apply(try #require(context.commit(atTime: s.time))) }
        let f = try r.frame(atTime: s.time, width: size, height: size, with: &gpu)
        try gpu.wait(for: gpu.submit(f.before + [GPUPass(target: target, clearColor: .zero, draws: f.draws)]))
        return try gpu.pixels(of: target)
    }

    @Test(arguments: OwnScenes.scenes.indices) func `looks like Apple's`(_ i: Int) throws {
        let a = Self.apple(AppleScenes.scenes[i]), b = try Self.own(OwnScenes.scenes[i])
        try Self.compare(a, b, OwnScenes.scenes[i].name, "\(i)")
    }
    @Test(arguments: OwnScenes.changes.indices) func `changes like Apple's`(_ i: Int) throws {
        let x = AppleScenes.changes[i], y = OwnScenes.changes[i]
        try Self.compare(Self.apple(x.before, then: x.after), Self.own(y.before, then: y.after), y.before.name, "change \(i)")
    }
    @Test func `sparks fly like Apple's`() throws {
        /// How much there is, where on average, and how far around that.
        func sums(_ p: [UInt8]) -> [Double] {
            var n = 0.0, x = 0.0, y = 0.0, xx = 0.0, yy = 0.0
            for i in stride(from: 0, to: p.count, by: 4) { let v = Double(255 - p[i]), a = Double(i / 4 % Self.size), b = Double(i / 4 / Self.size); n += v; x += v * a; y += v * b; xx += v * a * a; yy += v * b * b }
            return [n / 1e4, x / n, y / n, (xx / n - x / n * x / n).squareRoot(), (yy / n - y / n * y / n).squareRoot()]
        }
        let a = Self.apple(AppleScenes.sparks), b = try Self.own(OwnScenes.sparks), x = sums(a), y = sums(b)
        if let folder = ProcessInfo.processInfo.environment["CA_PICTURES"] { try Self.save(a, b, folder + "/sparks.ppm") }
        #expect(zip(x, y).allSatisfy { ($0 - $1).magnitude < 0.06 * $0 }, "\(y) instead of \(x)")
    }
    /// The same without a GPU. Space and pictures that are turned look a little different there.
    @Test(arguments: OwnScenes.scenes.indices.filter { OwnScenes.scenes[$0].time == 0 }) func `on paper as on the screen`(_ i: Int) throws {
        let s = OwnScenes.scenes[i]
        if ["perspective", "in space", "a blurred layer", "a very soft layer", "pictures"].contains(s.name) { return }
        let root = CA.CALayer(), c = CG.CGContext(data: nil, width: Self.size, height: Self.size, bitsPerComponent: 8, bytesPerRow: 0, space: CG.CGColorSpace(name: CG.CGColorSpace.sRGB)!, bitmapInfo: 2 | 0x2000)!
        root.frame = CG.CGRect(x: 0, y: 0, width: Self.size, height: Self.size); root.backgroundColor = CG.CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        s.build(root)
        c.translateBy(x: 0, y: CG.CGFloat(Self.size)); c.scaleBy(x: 1, y: -1)
        root.render(in: c)
        try Self.compare(Self.own(s), c.data!, s.name + " on paper", "paper \(i)")
    }
    static func compare(_ a: [UInt8], _ b: [UInt8], _ name: String, _ file: String) throws {
        var worst = 0, sum = 0, many = 0
        for k in a.indices { let d = abs(Int(a[k]) - Int(b[k])); worst = max(worst, d); sum += d; many += d > 24 ? 1 : 0 }
        let mean = Double(sum) / Double(a.count)
        if let folder = ProcessInfo.processInfo.environment["CA_PICTURES"], mean > 0.05 || worst > 40 { try save(a, b, folder + "/\(file).ppm") }
        // Its edges are a third of a pixel softer than ours.
        #expect(mean < 0.35 && many < 600, "\(name): mean \(mean), worst \(worst), \(many) far off")
    }
    /// Apple's, ours, and how far they are apart.
    static func save(_ a: [UInt8], _ b: [UInt8], _ path: String) throws {
        var out = Data("P6 \(size * 3) \(size) 255\n".utf8)
        for y in 0..<size {
            for (p, isGap) in [(a, false), (b, false), (a, true)] {
                for x in 0..<size { let i = (y * size + x) * 4; for c in [2, 1, 0] { out.append(isGap ? UInt8(min(abs(Int(p[i + c]) - Int(b[i + c])) * 4, 255)) : p[i + c]) } }
            }
        }
        try out.write(to: URL(fileURLWithPath: path))
    }
}

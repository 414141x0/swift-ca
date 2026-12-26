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

    static func apple(_ s: AppleScenes.Scene) -> [UInt8] {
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
        let done = queue.makeCommandBuffer()!
        done.commit(); done.waitUntilCompleted()
        var p = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&p, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return p
    }
    static func own(_ s: OwnScenes.Scene) throws -> [UInt8] {
        var gpu = try MetalDevice(device), r = try CARendering.CARenderer(&gpu)
        let root = CA.CALayer(), context = CAContext(layer: root), target = try gpu.makeTexture(width: size, height: size, format: .bgra8)
        root.frame = CG.CGRect(x: 0, y: 0, width: size, height: size); root.backgroundColor = CG.CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        s.build(root)
        r.apply(try #require(context.commit(atTime: s.time)))
        #expect(context.commit(atTime: s.time) == nil)
        let f = try r.frame(atTime: s.time, width: size, height: size, with: &gpu)
        try gpu.wait(for: gpu.submit(f.before + [GPUPass(target: target, clearColor: .zero, draws: f.draws)]))
        return try gpu.pixels(of: target)
    }

    @Test(arguments: OwnScenes.scenes.indices) func `looks like Apple's`(_ i: Int) throws {
        let a = Self.apple(AppleScenes.scenes[i]), b = try Self.own(OwnScenes.scenes[i])
        var worst = 0, sum = 0, many = 0
        for k in a.indices { let d = abs(Int(a[k]) - Int(b[k])); worst = max(worst, d); sum += d; many += d > 24 ? 1 : 0 }
        let mean = Double(sum) / Double(a.count)
        if let folder = ProcessInfo.processInfo.environment["CA_PICTURES"], mean > 0.05 || worst > 40 { try Self.save(a, b, folder + "/\(i).ppm") }
        // Its edges are a third of a pixel softer than ours.
        #expect(mean < 0.25 && many < 500, "\(OwnScenes.scenes[i].name): mean \(mean), worst \(worst), \(many) far off")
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

// CARendering/MetalLayer.swift
// What a program paints with the GPU itself, among all other layers.

public import CA
public import CG
public import GPU

/// Shows textures that you paint.
///
///     let drawable = try layer.nextDrawable(with: &gpu)
///     try gpu.submit([GPUPass(target: drawable.texture, clearColor: .zero, draws: scene)])
///     layer.present(drawable)                               // seen with the next commit
///
/// It is a layer like any other: it can have round corners, be turned, faded and masked, and layers can be in it. There is a small number of textures that take turns.
open class CAMetalLayer: CALayer {
    /// The format of the textures.
    public final var pixelFormat = GPUPixelFormat.bgra8
    /// How large they are, in pixels. As many as the layer has, unless something else is said.
    public final var drawableSize: CGSize { get { size ?? CGSize(width: bounds.width * contentsScale, height: bounds.height * contentsScale) } set { size = newValue } }
    /// How many there are: 2 or 3. With more of them, the GPU may be farther behind.
    public final var maximumDrawableCount = 3
    private final var size: CGSize?, all: [Drawable] = [], turn = 0, old: [(texture: GPUTexture, turn: Int)] = []
    private struct Drawable { var texture: GPUTexture, width: Int, height: Int, format: GPUPixelFormat, last: Int }

    /// Something to paint on: the texture that was seen the longest time ago.
    public final func nextDrawable<Device: GPUDevice>(with device: inout Device) throws(GPUError) -> CAMetalDrawable {
        turn += 1
        let w = Int(drawableSize.width.rounded(.up)), h = Int(drawableSize.height.rounded(.up)), n = min(max(maximumDrawableCount, 2), 3)
        guard w > 0, h > 0, w <= 16384, h <= 16384 else { throw .badHandle }
        // Nobody looks at those any more.
        for o in old where o.turn < turn - 4 { device.release(o.texture) }
        old.removeAll { $0.turn < turn - 4 }
        while all.count > n || all.contains(where: { $0.width != w || $0.height != h || $0.format != pixelFormat }) {
            let i = all.firstIndex { $0.width != w || $0.height != h || $0.format != pixelFormat } ?? 0
            old.append((all.remove(at: i).texture, turn))
        }
        if all.count < n { all.append(Drawable(texture: try device.makeTexture(width: w, height: h, format: pixelFormat), width: w, height: h, format: pixelFormat, last: turn)); return CAMetalDrawable(texture: all[all.count - 1].texture, size: SIMD2(Double(w), Double(h))) }
        var i = 0
        for k in all.indices where all[k].last < all[i].last { i = k }
        all[i].last = turn
        return CAMetalDrawable(texture: all[i].texture, size: SIMD2(Double(w), Double(h)))
    }
    /// Shows it from the next commit on. The GPU does what it is told in order, so it doesn't matter whether it is done with it.
    public final func present(_ d: CAMetalDrawable) { setSurface(d.texture.id, size: d.size) }
    /// Gives all textures back.
    public final func releaseDrawables<Device: GPUDevice>(with device: inout Device) {
        setSurface(nil, size: .zero)
        for d in all { device.release(d.texture) }
        for o in old { device.release(o.texture) }
        all = []; old = []
    }
}
/// A texture of a ``CAMetalLayer``.
public struct CAMetalDrawable: Sendable {
    public let texture: GPUTexture
    fileprivate let size: SIMD2<Double>
}

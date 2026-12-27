// CARendering/Renderer.swift
// Sends a frame to the GPU.

public import CA
public import GPU
import Raster

/// Paints layers with a GPU.
///
///     var renderer = try CARenderer(gpu)
///     if let commit = context.commit(atTime: now) { renderer.apply(commit) }           // when something has changed
///     let frame = try renderer.frame(atTime: now, width: 800, height: 600) // whenever there is a frame
///     let pass = GPUPass(target: texture, clearColor: .zero, draws: frame.draws)
///     try gpu.submit(frame.before + [pass])
///
/// Once it has a commit it needs nobody to go on: every animation is a function of time, and any moment can be painted, on any thread.
public struct CARenderer<Device: GPUDevice>: ~Copyable {
    /// What there is to do for a frame.
    public struct Frame: Sendable {
        /// Layers that are painted as a whole first. Most of the time, there are none.
        public var before: [GPUPass] = []
        /// Everything else. It goes over what is there already.
        public var draws: [GPUDraw] = []
    }
    public private(set) var scene = CAScene()
    private let device: Device, pipeline: GPUPipeline, part: GPUPipeline, isBound: Bool, blank: GPUTexture
    private var painter: Painter<Device>
    /// What was painted last, to do it again if nothing is new.
    private var last: (time: Double, width: Int, height: Int, scale: Double, version: Int)?

    /// - Parameters:
    ///   - target: The format of what is painted on.
    ///   - framesInFlight: How many frames the GPU may be behind.
    public init(_ device: Device, target: GPUPixelFormat = .bgra8, framesInFlight: Int = 3) throws(GPUError) {
        // A device that can't tell where a texture is says 0.
        let blank = try device.makeTexture(width: 1, height: 1, format: .rgba8), isBound = blank.address == 0
        func make(_ target: GPUPixelFormat) throws(GPUError) -> GPUPipeline {
            try device.makePipeline(GPUPipelineDescriptor(source: Shader.metal(isBound: isBound), vertex: "ca_vertex", fragment: "ca_fragment", target: target))
        }
        let whole = try make(target)
        // Colours that are brighter than white stay so in groups.
        let inner = target == .rgba16Float ? target : .rgba8
        part = target == inner ? whole : try make(inner)
        pipeline = whole; self.blank = blank; self.isBound = isBound
        self.device = device
        painter = Painter(Store(device, format: inner, frames: framesInFlight + 1))
    }

    public mutating func apply(_ commit: CACommit) { scene.apply(commit) }
    /// Whether it is seen otherwise a moment later.
    public func isMoving(at time: Double) -> Bool { scene.isMoving(at: time) }

    /// What to paint to see the layers at a time. Give it to the device with what you submit next.
    /// - Parameters:
    ///   - width: In pixels.
    ///   - scale: How many pixels there are in a point.
    public mutating func frame(atTime time: Double, width: Int, height: Int, scale: Double = 1) throws(GPUError) -> Frame {
        var frame = Frame()
        if width <= 0 || height <= 0 { return frame }
        let isSame = last.map { l in l.version == scene.version && l.width == width && l.height == height && l.scale == scale && (l.time == time || !scene.isMoving(at: min(l.time, time))) } ?? false
        if !isSame {
            painter.store.begin()
            try painter.paint(scene, atTime: time, on: blank, width: width, height: height, scale: scale)
            last = (time, width, height, scale, scene.version)
        }
        let paint = painter.paint
        guard let final = paint.passes.last, !paint.instances.isEmpty else { return frame }
        let none = [SIMD4<Float>.zero]
        let i = try device.temporary(paint.instances.span), c = try device.temporary((paint.clips.isEmpty ? none : paint.clips).span), s = try device.temporary((paint.stops.isEmpty ? none : paint.stops).span)
        func draws(_ p: Paint.Pass, _ pipeline: GPUPipeline) -> [GPUDraw] {
            p.draws.map { d in
                GPUDraw(pipeline, instanceCount: d.count, GPUArguments(
                    (i + d.first * Paint.words).bound(to: UInt8.self), c.bound(to: UInt8.self), s, SIMD2(Float(p.area.width), Float(p.area.height)), SIMD2(Float(p.area.x), Float(p.area.y)),
                    d.textures.atlas ?? blank, d.textures.image ?? blank, d.textures.mask ?? blank))
            }
        }
        for p in paint.passes.dropLast() { frame.before.append(GPUPass(target: p.target, clearColor: p.isContinued ? nil : .zero, draws: draws(p, part))) }
        frame.draws = draws(final, pipeline)
        return frame
    }
}

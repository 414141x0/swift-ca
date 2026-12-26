// CARendering/Store.swift
// Pictures, shapes and canvases that the GPU keeps from one frame to the next.

import CA
import CG
import GPU
import Raster

struct Store<Device: GPUDevice>: ~Copyable {
    /// Which picture of a shape it is.
    struct Key: Hashable {
        var slot: Int, part: UInt8, version: Int
        var scale = SIMD2<Float>.zero, offset = SIMD2<Float>.zero, part4 = SIMD4<Int32>.zero, isTurned = false
    }
    struct Place { var texture: GPUTexture, from: SIMD4<Double> }
    /// A texture with many small pictures in it, in rows.
    private struct Sheet {
        var texture: GPUTexture, size: Int, x = 0, y = 0, high = 0
        mutating func room(_ w: Int, _ h: Int) -> SIMD2<Int>? {
            // A pixel around each, so that they don't run into each other.
            if x + w + 1 > size { x = 0; y += high; high = 0 }
            if w + 1 > size || y + h + 1 > size { return nil }
            defer { x += w + 1; high = max(high, h + 1) }
            return SIMD2(x, y)
        }
    }
    let format: GPUPixelFormat, frames: Int
    private var turn = 0
    /// Shapes that stay, and shapes that are others in each frame. These have a sheet for each frame the GPU may be behind.
    private var still: Sheet?, moving: [Sheet?], places: [Key: Place] = [:]
    private var images: [ObjectIdentifier: (image: CGImage, texture: GPUTexture, last: Int)] = [:]
    private var canvases: [(texture: GPUTexture, width: Int, height: Int, last: Int, isUsed: Bool)] = []
    /// Layers that are kept as pictures, by the numbers of the layers.
    private var pictures: [Int: (texture: GPUTexture, stamp: SIMD2<Int>, area: PixelRect, scale: Double, last: Int)] = [:]
    private var retired: [(texture: GPUTexture, last: Int)] = []
    private var builder = CoverageBuilder()

    init(format: GPUPixelFormat, frames: Int) { self.format = format; self.frames = frames; moving = Array(repeating: nil, count: frames) }

    mutating func begin(_ device: inout Device) {
        turn += 1
        for i in canvases.indices { canvases[i].isUsed = false }
        let now = turn, frames = frames
        if let s = moving[now % frames] { moving[now % frames] = Sheet(texture: s.texture, size: s.size) }
        // Nobody has asked for them in a while.
        if now % 64 == 0 {
            for (k, v) in images where v.last < now - 120 { retired.append((v.texture, now)); images[k] = nil }
            for (k, v) in pictures where v.last < now - 120 { retired.append((v.texture, now)); pictures[k] = nil }
            for c in canvases where c.last < now - 120 { retired.append((c.texture, now)) }
            canvases.removeAll { $0.last < now - 120 }
        }
        for r in retired where r.last < now - frames { device.release(r.texture) }
        retired.removeAll { $0.last < now - frames }
    }

    /// The picture on the GPU, with colours that are multiplied by their opacity.
    mutating func texture(_ image: CGImage, _ device: inout Device) throws(GPUError) -> GPUTexture? {
        let id = ObjectIdentifier(image)
        if let have = images[id] { images[id]?.last = turn; return have.texture }
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 16384, h <= 16384, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = c.data else { return nil }
        let t = try device.makeTexture(width: w, height: h, format: .rgba8)
        try device.write(data.span, bytesPerRow: w * 4, to: t, x: 0, y: 0, width: w, height: h)
        images[id] = (image, t, turn)
        return t
    }

    /// The picture of a layer, if it is still what it looks like.
    mutating func kept(_ id: Int, _ stamp: SIMD2<Int>, _ area: PixelRect, _ scale: Double) -> GPUTexture? {
        guard let p = pictures[id], p.stamp == stamp, p.area == area, p.scale == scale else { return nil }
        pictures[id]?.last = turn
        return p.texture
    }
    /// Something to paint such a picture on.
    mutating func keep(_ id: Int, _ stamp: SIMD2<Int>, _ area: PixelRect, _ scale: Double, _ device: inout Device) throws(GPUError) -> GPUTexture {
        if let old = pictures[id] { retired.append((old.texture, turn)) }
        let t = try device.makeTexture(width: area.width, height: area.height, format: format)
        pictures[id] = (t, stamp, area, scale, turn)
        return t
    }
    /// Something to paint a group on. It is free again in the next frame but as many as the GPU may be behind.
    mutating func canvas(_ w: Int, _ h: Int, _ device: inout Device) throws(GPUError) -> GPUTexture {
        let now = turn, frames = frames
        if let i = canvases.firstIndex(where: { !$0.isUsed && $0.width == w && $0.height == h && $0.last <= now - frames }) {
            canvases[i].isUsed = true; canvases[i].last = now
            return canvases[i].texture
        }
        let t = try device.makeTexture(width: w, height: h, format: format)
        canvases.append((t, w, h, now, true))
        return t
    }

    /// Where the picture of a shape is. Draws it if there is none.
    mutating func mask(_ key: Key, _ changes: Bool, _ r: PixelRect, _ device: inout Device, _ draw: (inout CoverageBuilder) -> [UInt8]) throws(GPUError) -> Place? {
        if !changes, let p = places[key] { return p }
        let need = max(r.width, r.height) + 1, i = turn % frames
        if need > 8192 { return nil }
        for _ in 0..<2 {
            var sheet = changes ? moving[i] : still
            if let at = sheet?.room(r.width, r.height), let s = sheet {
                try device.write(draw(&builder).span, bytesPerRow: r.width, to: s.texture, x: at.x, y: at.y, width: r.width, height: r.height)
                let p = Place(texture: s.texture, from: SIMD4(Double(at.x), Double(at.y), Double(r.width), Double(r.height)))
                if changes { moving[i] = sheet } else { still = sheet; places[key] = p }
                return p
            }
            // It is full. What is still used comes into the next one.
            var size = max(sheet?.size ?? 512, 512)
            while size < need || size < 4096 && sheet != nil && size == sheet?.size { size *= 2 }
            if let s = sheet { retired.append((s.texture, turn)) }
            let t = try device.makeTexture(width: size, height: size, format: .r8)
            if changes { moving[i] = Sheet(texture: t, size: size) } else { still = Sheet(texture: t, size: size); places = [:] }
        }
        return nil
    }
}

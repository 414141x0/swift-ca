// CA/Context.swift
// From layers that are changed to a picture of them that isn't.

// Embedded Swift only knows the main actor if somebody asks for it.
import _Concurrency

/// A layer, as it was when it was shown last. Nobody changes it: there is a new one instead, and whoever still paints the old one can go on.
nonisolated package final class LayerRecord: Sendable {
    package let values: LayerValues, tracks: [Track], clock: Clock
    /// Another number for another shape.
    package let version: Int
    /// Another number for another picture, if it isn't only somewhere else.
    package let look: Int
    /// Which layer it is of.
    package let id: Int
    package let changesShape: Bool
    init(values: LayerValues, tracks: [Track], clock: Clock, version: Int, look: Int, id: Int) {
        self.values = values; self.tracks = tracks; self.clock = clock; self.version = version; self.look = look; self.id = id
        changesShape = tracks.contains { $0.changesShape }
    }

    /// The values at a time of the layer's own.
    package func values(at t: Double) -> LayerValues {
        if tracks.isEmpty { return values }
        var v = values
        for i in tracks.indices { tracks[i].apply(at: t, to: &v) }
        return v
    }
}

/// What has changed since the last time. It can go to another thread.
nonisolated public struct CACommit: Sendable {
    /// Which layers there are, from the back to the front, each before those in it.
    package var entries: [CAScene.Entry]?
    package var changes: [(slot: Int, record: LayerRecord)] = []
    package var time: Double
}

/// Shows a layer and all that is in it.
///
///     let context = CAContext(layer: root)
///     …                                               // change layers
///     if let commit = context.commit(atTime: now) { scene.apply(commit) }
///
/// Only what has changed is looked at and handed over.
public final class CAContext {
    public let layer: CALayer
    private static var count = 0
    private let number: Int
    private var layers: [CALayer?] = [], free: [Int] = [], records: [LayerRecord] = [], entries: [CAScene.Entry] = [], animated: [Int] = [], version = 0

    public init(layer: CALayer) { self.layer = layer; Self.count += 1; number = Self.count }

    /// When the next animation ends. Commit again then, so that whoever waits for it is told.
    public private(set) var nextEnd = Double.infinity
    /// How many tiles of a ``CATiledLayer`` are drawn at once. If that isn't enough, ``nextEnd`` is now.
    public var tilesPerCommit = 8
    /// Layers that are drawn in tiles, and whether some of these are missing.
    private var tiled: [Int] = [], rest = 0, isIncomplete = false

    /// Lays out and draws what needs it, and collects what is new.
    /// - Parameter time: Now, in seconds. Animations without a time to begin begin then.
    /// - Returns: `nil` if nothing has changed.
    public func commit(atTime time: Double) -> CACommit? {
        finish(time)
        // Laying out one layer can be a reason to lay out another. Whoever never stops is stopped here.
        for _ in 0..<16 { layer.layoutIfNeeded(); if !needsLayout(layer.node) { break } }
        layer.displayIfNeeded()
        rest = tilesPerCommit; isIncomplete = false
        tiled.removeAll { i in
            guard let l = layers[i], l.node.isTiled else { return true }
            if !l.prepare(in: layer, time, &rest) { isIncomplete = true }
            return false
        }
        if layer.node.slot >= 0 && layer.node.context == number && layer.node.marks.isEmpty { return nil }
        var c = CACommit(time: time), hasMoved = layer.node.context != number
        version += 1
        collect(layer, time, &c, &hasMoved)
        if hasMoved { entries = list(); c.entries = entries }
        nextEnd = isIncomplete ? time : .infinity
        for i in animated { if let l = layers[i] { for t in l.node.tracks { nextEnd = min(nextEnd, l.convertTime(t.end, to: nil)) } } }
        return c
    }
    private func needsLayout(_ n: Node) -> Bool {
        var isAny = n.marks.contains(.layout)
        n.eachNew { isAny = isAny || needsLayout($0.node) }
        return isAny
    }

    /// Lets go of what is over.
    private func finish(_ time: Double) {
        animated.removeAll { i in
            guard let l = layers[i] else { return true }
            let now = l.convertTime(time, from: nil)
            while let k = l.node.tracks.firstIndex(where: { $0.isRemoved && $0.clock.begin != 0 && $0.end <= now }) { l.end(k, finished: true) }
            return l.node.tracks.isEmpty
        }
    }

    private func collect(_ l: CALayer, _ time: Double, _ c: inout CACommit, _ hasMoved: inout Bool) {
        let n = l.node, isNew = n.context != number || n.slot < 0
        if n.marks.isEmpty && !isNew { return }
        if isNew {
            n.slot = free.popLast() ?? layers.count
            if n.slot == layers.count { layers.append(l); records.append(LayerRecord(values: n.values, tracks: [], clock: n.clock, version: 0, look: 0, id: n.slot)) } else { layers[n.slot] = l }
            n.context = number
            hasMoved = true
            if n.isTiled { tiled.append(n.slot); if !l.prepare(in: layer, time, &rest) { isIncomplete = true } }
        }
        if n.marks.contains(.tree) { hasMoved = true }
        if n.marks.contains(.values) || isNew {
            if case .emitter(var e) = n.values.kind {
                // Those that have come already did so at the old rate.
                let now = l.convertTime(time, from: nil), last = e.past.count - 1
                if isNew && e.past.count == 1 { e.past[0].rate = e.rate } else if e.past[last].rate != e.rate {
                    e.past.append((now, e.rate))
                    let first = e.past.lastIndex { $0.from < now - e.longest } ?? 0
                    e.past.removeFirst(first)
                }
                n.values.kind = .emitter(e)
            }
            if !n.tracks.isEmpty {
                let now = l.convertTime(time, from: nil), old = records[n.slot]
                for i in n.tracks.indices { if case .transition(var t) = n.tracks[i].action, t.before == nil, !isNew { t.before = picture(n.slot); n.tracks[i].action = .transition(t) } }
                for i in n.tracks.indices where n.tracks[i].clock.begin == 0 {
                    n.tracks[i].clock.begin = now
                    if n.tracks[i].isImplicit, case .ends(let target, var ends, let spring, let v) = n.tracks[i].action, !isNew, old.tracks.contains(where: { $0.concerns(target.property) }) {
                        // It is on its way already: go on from there.
                        ends.from = target.value(in: old.values(at: now))
                        n.tracks[i].action = .ends(target, ends, spring, velocity: v)
                    }
                    if let m = n.makers[n.tracks[i].number], !m.hasStarted { n.makers[n.tracks[i].number]?.hasStarted = true; m.animation.delegate?.animationDidStart(m.animation) }
                }
                if !animated.contains(n.slot) { animated.append(n.slot) }
            }
            records[n.slot] = LayerRecord(values: n.values, tracks: n.tracks, clock: n.clock, version: version, look: n.isOther || isNew ? version : records[n.slot].look, id: n.slot)
            c.changes.append((n.slot, records[n.slot]))
        }
        if isNew { n.marks.insert(.tree) }
        n.eachNew { collect($0, time, &c, &hasMoved) }
        n.marks = []; n.isOther = false; n.news.removeAll(keepingCapacity: true)
    }

    /// A layer and those in it, as they were at the last commit.
    private func picture(_ slot: Int) -> Transition.Picture? {
        guard let i = entries.firstIndex(where: { $0.slot == Int32(slot) }) else { return nil }
        var part = Array(entries[i..<Int(entries[i].end)]), kept: [LayerRecord] = []
        for k in part.indices {
            let r = records[Int(part[k].slot)]
            // One that had such a picture itself doesn't pass it on, or there would be more and more of them.
            kept.append(k > 0 ? r : LayerRecord(values: r.values, tracks: r.tracks.filter { if case .transition = $0.action { false } else { true } }, clock: r.clock, version: r.version, look: r.look, id: r.id))
            part[k].slot = Int32(k); part[k].end -= Int32(i)
        }
        return Transition.Picture(CAScene(part, kept))
    }

    static func sorted(_ all: [CALayer]) -> [CALayer] {
        guard let first = all.first, all.contains(where: { $0.node.values.z != first.node.values.z }) else { return all }
        // The standard library's sort keeps the order of what is equal.
        return all.sorted { $0.node.values.z < $1.node.values.z }
    }
    /// Lists all layers, and forgets those that aren't there any more.
    private func list() -> [CAScene.Entry] {
        var all: [CAScene.Entry] = [], isThere = [Bool](repeating: false, count: layers.count)
        all.reserveCapacity(layers.count)
        func add(_ l: CALayer, _ role: CAScene.Entry.Role) {
            let i = all.count
            isThere[l.node.slot] = true
            all.append(CAScene.Entry(slot: Int32(l.node.slot), end: 0, role: role))
            if let m = l.node.mask { m.node.index = -1; add(m, .mask) }
            if let b = l.node.backing { b.node.index = -2; add(b, .backing) }
            for (k, c) in l.node.children.enumerated() { c.node.index = k }
            for c in Self.sorted(l.node.children) { add(c, .sublayer) }
            all[i].end = Int32(all.count)
        }
        add(layer, .sublayer)
        for i in layers.indices where !isThere[i] {
            guard let l = layers[i] else { continue }
            if l.node.context == number { l.node.slot = -1; l.node.context = 0; l.node.marks.formUnion([.values, .tree]) }
            layers[i] = nil; free.append(i)
        }
        return all
    }
}

/// Layers as they are seen, at any time. It belongs to whoever draws them.
nonisolated public struct CAScene: Sendable {
    package struct Entry: Sendable {
        package enum Role: UInt8, Sendable { case sublayer, mask, backing }
        package var slot: Int32
        /// The number of the first entry that isn't in this layer.
        package var end: Int32
        package var role: Role
    }
    package private(set) var entries: [Entry] = [], records: [LayerRecord] = []
    /// Until when something moves.
    private var last = -Double.infinity
    /// Another number for other layers.
    package private(set) var version = 0
    public init() {}
    init(_ e: [Entry], _ r: [LayerRecord]) { entries = e; records = r }
    /// Another number for other layers in layers.
    package private(set) var tree = 0

    public mutating func apply(_ commit: CACommit) {
        version += 1
        var isOther = commit.entries != nil
        for (i, r) in commit.changes {
            if i < records.count {
                isOther = isOther || !r.tracks.isEmpty || !records[i].tracks.isEmpty || r.values.isEmitter || r.clock != records[i].clock
                records[i] = r
            } else { records.append(r) }
        }
        if let e = commit.entries { entries = e; tree = version }
        if !isOther { return }
        last = -.infinity
        // Time can go at another pace in each layer: `pace` and `start` lead from the time of a layer back to that of the world.
        var outer: [(end: Int, pace: Double, start: Double, wait: Double)] = [(entries.count, 1, 0, 0)]
        for i in entries.indices {
            while i >= outer[outer.count - 1].end { outer.removeLast() }
            let r = records[Int(entries[i].slot)], c = r.clock, o = outer[outer.count - 1]
            // Where time stands still, nothing ends.
            let pace = c.speed == 0 ? 0 : o.pace / c.speed, start = o.start + (c.begin - (c.speed == 0 ? 0 : c.offset / c.speed)) * o.pace
            var wait = o.wait
            if case .copies(let k) = r.values.kind { wait += max(k.delay, 0) * Double(k.count) * o.pace }
            if c.speed != 0 { for t in r.tracks { last = max(last, start + t.end * pace + wait) } }
            if case .emitter(let e) = r.values.kind, let p = e.past.last, c.speed != 0 { last = max(last, p.rate > 0 && !e.cells.isEmpty ? .infinity : start + (p.from + e.longest) * pace + wait) }
            if entries[i].end > i + 1 { outer.append((Int(entries[i].end), pace, start, wait)) }
        }
    }
    /// Whether it is seen otherwise a moment later.
    public func isMoving(at time: Double) -> Bool { time < last }
}

import CA
import CG
import QuartzCore
import Testing

/// Random constraints on a few layers, once with Apple's Core Animation and once with ours.
@MainActor @Suite struct ConstraintTests {
    @Test func `constraints lead to the same places as Apple's`() {
        var seed: UInt64 = 7, wrong = 0
        func next(_ n: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int((seed >> 33) % UInt64(n)) }
        for round in 0..<400 {
            let apple = QuartzCore.CALayer(), own = CA.CALayer()
            apple.layoutManager = QuartzCore.CAConstraintLayoutManager(); own.layoutManager = CA.CAConstraintLayoutManager()
            apple.bounds = CoreGraphics.CGRect(x: 5, y: 10, width: 300, height: 200); own.bounds = CG.CGRect(x: 5, y: 10, width: 300, height: 200)
            var said: [String] = [], placed: [Set<Int>] = []
            for i in 0..<4 {
                let a = QuartzCore.CALayer(), b = CA.CALayer(), x = Double(next(100)), y = Double(next(100)), w = Double(next(50) + 10), h = Double(next(50) + 10)
                a.frame = CoreGraphics.CGRect(x: x, y: y, width: w, height: h); b.frame = CG.CGRect(x: x, y: y, width: w, height: h)
                a.name = "l\(i)"; b.name = "l\(i)"
                var used: [Int] = []
                for _ in 0..<next(5) {
                    // Apple's pays no attention to a length alone, so there is always something else first.
                    let axis = next(2) * 4, isSecond = used.contains { $0 & 4 == axis }, k = axis + (isSecond ? 3 : next(3)), s = axis + (isSecond ? 3 : next(4)), from = next(i + 1), name = from == i ? "superlayer" : "l\(from)", scale = [1, 1, 0.5][next(3)], offset = Double(next(40) - (isSecond ? 0 : 20))
                    // Nor to layers that nothing is said about.
                    if from < i, !placed[from].contains(axis) { continue }
                    // More than two along an axis contradict each other.
                    if used.contains(k) || used.filter({ $0 & 4 == axis }).count == 2 { continue }
                    used.append(k); said.append("l\(i).\(k) = \(name).\(s) * \(scale) + \(offset)")
                    a.addConstraint(QuartzCore.CAConstraint(attribute: .init(rawValue: Int32(k))!, relativeTo: name, attribute: .init(rawValue: Int32(s))!, scale: scale, offset: offset))
                    b.addConstraint(CA.CAConstraint(attribute: .init(rawValue: Int32(k))!, relativeTo: name, attribute: .init(rawValue: Int32(s))!, scale: scale, offset: offset))
                }
                placed.append(Set(used.map { $0 & 4 }))
                // From the back to the front, so that what others depend on comes last as well.
                if round % 2 == 0 { apple.addSublayer(a); own.addSublayer(b) } else { apple.insertSublayer(a, at: 0); own.insertSublayer(b, at: 0) }
            }
            apple.setNeedsLayout(); apple.layoutIfNeeded(); own.layoutIfNeeded()
            for (a, b) in zip(apple.sublayers ?? [], own.sublayers ?? []) {
                let f = a.frame, g = b.frame, d = max((f.minX - g.minX).magnitude, (f.minY - g.minY).magnitude, (f.width - g.width).magnitude, (f.height - g.height).magnitude)
                // Apple's makes whole numbers of them, and those of layers that depend on each other add up.
                if d > 2 { wrong += 1; if wrong < 6 { Issue.record("\(a.name ?? ""): \(g) instead of \(f), \(said)") } }
            }
        }
        #expect(wrong == 0)
    }
    @Test func `layers that wait for each other stay where they are`() {
        let root = CA.CALayer(), a = CA.CALayer(), b = CA.CALayer()
        root.layoutManager = CA.CAConstraintLayoutManager()
        a.name = "a"; b.name = "b"; a.frame = CG.CGRect(x: 1, y: 2, width: 3, height: 4); b.frame = a.frame
        a.addConstraint(CA.CAConstraint(attribute: .minX, relativeTo: "b", attribute: .maxX)); b.addConstraint(CA.CAConstraint(attribute: .minX, relativeTo: "a", attribute: .maxX))
        root.addSublayer(a); root.addSublayer(b); root.layoutIfNeeded()
        #expect(b.frame.minX == 4 && a.frame.minX == 7 && root.preferredFrameSize() == CG.CGSize(width: 10, height: 6))
    }
}

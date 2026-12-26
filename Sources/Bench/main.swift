// How long it takes to show ten thousand layers.
import CA
import CARendering
import CG
import GPU
import GPUMetal

let clock = ContinuousClock()
/// The middle of several, in milliseconds.
func middle(_ n: Int, _ f: (Int) throws -> Void) rethrows -> Double {
    var all: [Double] = []
    for i in 0..<n { let d = try clock.measure { try f(i) }.components; all.append(Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15) }
    return all.sorted()[n / 2]
}
func say(_ what: String, _ ms: Double) { print(what + String(repeating: " ", count: max(48 - what.count, 1)) + "\((ms * 1000).rounded() / 1000) ms") }

let count = 10_000, size = 1000
var gpu = try MetalDevice(), renderer = try CARenderer(&gpu)
let target = try gpu.makeTexture(width: size, height: size, format: .bgra8)
var root = CALayer(), context = CAContext(layer: root), all: [CALayer] = [], now = 0.0, graphics = 0.0
func draw(_ t: Double) throws {
    let f = try renderer.frame(atTime: t, width: size, height: size, with: &gpu)
    let ticket = try gpu.submit(f.before + [GPUPass(target: target, clearColor: .zero, draws: f.draws)])
    try gpu.wait(for: ticket); graphics = gpu.lastDuration * 1000
}
func frame(_ t: Double) throws { _ = try renderer.frame(atTime: t, width: size, height: size, with: &gpu) }

say("making \(count) layers", middle(1) { _ in
    root.frame = CGRect(x: 0, y: 0, width: size, height: size)
    for i in 0..<count {
        let l = CALayer()
        l.frame = CGRect(x: i % 100 * 10, y: i / 100 * 10, width: 9, height: 9); l.cornerRadius = 3; l.cornerCurve = .continuous
        l.backgroundColor = CGColor(srgbRed: CGFloat(i % 100) / 100, green: 0.5, blue: 0.5, alpha: 1)
        root.addSublayer(l); all.append(l)
    }
})
say("first commit", middle(1) { _ in renderer.apply(context.commit(atTime: 0)!) })
say("first frame", try middle(1) { _ in try frame(0) })
CATransaction.setDisableActions(true)
say("one layer changes: commit", middle(100) { i in all[i * 7].opacity = 0.5; now += 0.01; renderer.apply(context.commit(atTime: now)!) })
say("the frame after it", try middle(100) { i in all[i * 7].opacity = 0.6; now += 0.01; renderer.apply(context.commit(atTime: now)!); try frame(now) })
say("a frame in which nothing is new", try middle(100) { _ in try frame(now) })
say("all layers change: commit", middle(20) { i in for l in all { l.position.x += 0.1 }; now += 0.01; renderer.apply(context.commit(atTime: now)!) })
CATransaction.setDisableActions(false); CATransaction.setAnimationDuration(1000)
for l in all { l.opacity = 0.3; l.position.y += 20 }
now += 1; renderer.apply(context.commit(atTime: now)!)
let seconds = CommandLine.arguments.count > 1 ? 1000 : 100
say("a frame while all fade and move", try middle(seconds) { i in now += 0.01; try frame(now) })
say("    on the GPU", try middle(20) { _ in now += 0.01; try draw(now) } * 0 + graphics)

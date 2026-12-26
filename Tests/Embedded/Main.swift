// Layers, transactions and animations in a program without the Swift runtime. `Tools/audit.sh` builds and runs it.
import CA
import CG
import Timing

@main struct Main {
    static func main() {
        let root = CALayer(), line = CAShapeLayer(), context = CAContext(layer: root)
        root.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        line.path = CGPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10), transform: nil)
        root.addSublayer(line)
        var scene = CAScene()
        if let c = context.commit(atTime: 1) { scene.apply(c) }
        line.position = CGPoint(x: 80, y: 0)
        let spin = CASpringAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0; spin.toValue = 1
        line.add(spin, forKey: "spin")
        if let c = context.commit(atTime: 2) { scene.apply(c) }
        let half = line.presentation(atTime: 2.125).position.x, isRight = half > 20 && half < 79 && scene.isMoving(at: 2.1) && line.animationKeys()?.count == 2
        _ = context.commit(atTime: 9)
        print(isRight && line.animationKeys() == nil && context.commit(atTime: 10) == nil ? "Embedded: ok" : "Embedded: WRONG \(half)")
    }
}

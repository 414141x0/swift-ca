# swift-ca

Layers that move, with the API of Core Animation: a tree of layers, implicit and explicit animations, transactions, shapes, gradients, masks, shadows, filters, particles, text and space, painted by the GPU. Written from scratch in memory-safe Swift. It works in Embedded Swift, needs no run loop and no other process, and stands on [swift-cg](https://github.com/414141x0/swift-cg) and [swift-gpu](https://github.com/414141x0/swift-gpu) only, and for text on [swift-font](https://github.com/414141x0/swift-font).

```swift
import CA
import CARendering
import CG

let root = CALayer(), card = CALayer()
card.frame = CGRect(x: 20, y: 20, width: 200, height: 120)
card.backgroundColor = CGColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1)
card.cornerRadius = 28
card.cornerCurve = .continuous
root.addSublayer(card)

let context = CAContext(layer: root)
var renderer = try CARenderer(gpu)

card.position.x += 100                                                             // moves there in a quarter of a second
if let commit = context.commit(atTime: now) { renderer.apply(commit) }             // when something has changed
let frame = try renderer.frame(atTime: now, width: 800, height: 600)   // for every frame, on any thread
```

A commit is a value. Once the renderer has it, nobody has to do anything for things to move: every animation, springs too, is a function of time, so a frame that is late or missing changes nothing, and any moment can be painted.

| Module | |
|---|---|
| `CA` | `CALayer`, `CAShapeLayer`, `CAGradientLayer`, `CAReplicatorLayer`, `CATransformLayer`, `CAScrollLayer`, `CATiledLayer`, `CAEmitterLayer`, `CAConstraintLayoutManager`, `CADisplayLink`, `CABasicAnimation`, `CASpringAnimation`, `CAKeyframeAnimation`, `CAAnimationGroup`, `CATransition`, `CAFilter`, `CATransaction`, `CAMediaTiming`, `CATransform3D` |
| `CARendering` | `CARenderer`: paints a scene with any `GPUDevice`. `CAMetalLayer`: shows textures that you paint yourself |
| `CAText` | `CATextLayer`: text in any language, wrapped, aligned and cut as you like, with styles |
| `Timing` | `UnitCurve` and `Spring`, to use by themselves. Depends on nothing |

## How close it is

The tests build 65 scenes from one file, compiled once with Apple's Core Animation and once with this package, and compare the pictures: layers whose y points up, corners of both curves, clips in clips, perspective, masks, shadows, gradients, dashes, particles, transitions, and animations at a moment on their way. On average, a colour is less than a quarter of a level out of 255 apart, most of it because our edges are a little sharper.

## Where it differs

- Time and frames are yours. There is a `CAContext` for a tree, and `presentation(atTime:)` instead of `presentation()`.
- y points down, on every platform.
- Values of animations are anything that is `CAAnimatable`, not `Any`: numbers, points, sizes, rectangles, colours, transforms, paths, pictures. What can't be animated doesn't compile.
- `CALayerDelegate` answers with values: `display(_:)` says whether it has done it, and `action(for:forKey:)` is `.standard`, `.none` or an animation.
- Filters are `CAFilter`, such as `.gaussianBlur(radius: 8)` or `.saturation(0.5)`, and not those of Core Image. `filters`, `backgroundFilters` and `compositingFilter` take them.
- `CATextLayer` has no font until it gets one, and takes a `String` or an `AttributedText` of swift-font.
- `render(in:)` draws everything flat, without filters and particles.
- `superlayer` isn't there in Embedded Swift, which has no weak references.
- A shadow comes from the layer's rectangle, its shape or its `shadowPath`, and not from what is in it.
- `CATiledLayer` draws its tiles in the commit, as many as `CAContext.tilesPerCommit` says, the middle ones first, and not on threads of its own. What was there before stays until all that is seen is drawn.
- `CAMetalLayer` takes the device where it needs one: `nextDrawable(with: gpu)`, then `present(_:)`.
- `CADisplayLink` calls a closure, and belongs to a `CADisplay`, which is told by whoever knows the screen: `display.refresh(at:next:)`.
- `CAConstraint` may give a layer a length and nothing else, and may refer to a layer that nothing is said about. Apple's ignores both. Places aren't rounded to whole points.

## What isn't there

Of the 578 names in Apple's headers that aren't out of date, 465 are here. Most of the others are one of these:

- Light brighter than white: `toneMapMode`, `preferredDynamicRange`, `CAEDRMetadata`. `CAMetalLayer` has none of the settings for it either.
- `CAMetalDisplayLink`, and layers of other programs (`CARemoteLayerClient`).
- What is only there for archives and for values without types: `style`, `defaultValue(forKey:)`, `value(forKey:)` of a transaction.

And it doesn't talk to the window server, as nobody but the system can: what it paints is shown by a window's own layer.

## Speed

10,000 layers with round corners on an M4 Pro, 1000 × 1000 pixels, one thread, `swift run -c release Bench`. Apple's was measured with its `CARenderer` in the same way.

| | ms | Apple's |
|---|---|---|
| Making them | 6 | 28 |
| One changes: commit | 0.001 | 0.2 |
| All change: commit | 4.7 | 2.4 |
| A frame while all fade and move | 4.1 | 12 |
| of which the GPU | 0.5 | |
| A frame in which nothing is new | 0 | |

## Add it

```swift
.package(url: "https://github.com/414141x0/swift-ca.git", .upToNextMinor(from: "0.4.2"))
```

and `.product(name: "CA", package: "swift-ca")` and `"CARendering"` to the target. Needs Swift 6.4.

`Tools/audit.sh` compiles all of it as Embedded Swift, runs a program without the Swift runtime, whose layers belong to the main actor, and checks that nothing is unsafe. `swift test` runs the tests.

## Licence

MIT, see [LICENSE](LICENSE).

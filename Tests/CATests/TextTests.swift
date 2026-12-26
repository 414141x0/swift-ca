import CA
import CAText
import CG
import CoreText
import FontText
import Foundation
import QuartzCore
import Testing

private let file = "/System/Library/Fonts/Supplemental/Arial.ttf"

/// The same text in Apple's layer and in ours.
@MainActor @Suite(.enabled(if: FileManager.default.fileExists(atPath: file))) struct TextTests {
    nonisolated private struct Look: CustomTestStringConvertible, Sendable {
        var text = "Hamburgefonstiv", size = 20.0, wraps = false, cut = "none", side = "natural", box = CoreFoundation.CGSize(width: 220, height: 80)
        var testDescription: String { "\(text.prefix(12)) \(wraps ? "wrapped " : "")\(cut) \(side)" }
    }
    nonisolated private static let long = "The quick brown fox jumps over the lazy dog, and then it sleeps in the sun until evening."
    nonisolated private static let looks = [
        Look(), Look(side: "center"), Look(side: "right"), Look(text: "One\nTwo and three", side: "center"), Look(text: long), Look(text: long, cut: "end"), Look(text: long, cut: "start"), Look(text: long, cut: "middle"),
        Look(text: long, wraps: true), Look(text: long, wraps: true, side: "right"), Look(text: long, wraps: true, side: "justified"), Look(text: long, wraps: true, cut: "end", box: .init(width: 220, height: 50)),
    ]
    /// How much ink there is in each cell of 10 × 10 pixels.
    private func cells(_ p: [UInt8], _ w: Int, _ h: Int) -> [Double] {
        var out = [Double](repeating: 0, count: (w / 10) * (h / 10))
        for y in 0..<h / 10 * 10 { for x in 0..<w / 10 * 10 { out[y / 10 * (w / 10) + x / 10] += Double(p[(y * w + x) * 4 + 3]) / 25500 } }
        return out
    }

    @Test(arguments: looks) private func `text is where Apple's is`(_ look: Look) throws {
        let w = Int(look.box.width) * 2, h = Int(look.box.height) * 2
        let theirs = QuartzCore.CATextLayer(), font = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: file) as CFURL) as! [CTFontDescriptor]
        theirs.bounds = .init(origin: .zero, size: look.box); theirs.font = CTFontCreateWithFontDescriptor(font[0], look.size, nil); theirs.fontSize = look.size; theirs.string = look.text; theirs.contentsScale = 2
        theirs.isWrapped = look.wraps; theirs.truncationMode = .init(rawValue: look.cut); theirs.alignmentMode = .init(rawValue: look.side)
        let c = unsafe CoreGraphics.CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CoreGraphics.CGColorSpace(name: CoreGraphics.CGColorSpace.sRGB)!, bitmapInfo: 1)!
        // Its y points up.
        c.scaleBy(x: 2, y: 2)
        theirs.render(in: c)

        let ours = CAText.CATextLayer()
        ours.bounds = CG.CGRect(x: 0, y: 0, width: Double(look.box.width), height: Double(look.box.height)); ours.font = try Font(data: Array(Data(contentsOf: URL(fileURLWithPath: file)))); ours.fontSize = look.size; ours.string = look.text
        ours.isWrapped = look.wraps; ours.truncationMode = .init(rawValue: look.cut); ours.alignmentMode = .init(rawValue: look.side)
        let o = CG.CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CG.CGColorSpace(name: CG.CGColorSpace.sRGB)!, bitmapInfo: 1)!
        o.translateBy(x: 0, y: Double(h)); o.scaleBy(x: 2, y: -2)
        ours.draw(in: o)

        let a = cells(Array(c.makeImage()!.dataProvider!.data! as Data), w, h), b = cells(o.data!, w, h), all = a.reduce(0, +), far = zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) }
        if let dir = ProcessInfo.processInfo.environment["CA_PICTURES"] {
            let both = Array(c.makeImage()!.dataProvider!.data! as Data) + o.data!
            var ppm = Array("P6 \(w) \(h * 2) 255\n".utf8)
            for i in stride(from: 0, to: both.count, by: 4) { let v = UInt8(min(255, Int(both[i + 3]))); ppm += [v, v, v] }
            try Data(ppm).write(to: URL(fileURLWithPath: "\(dir)/text-\(look.cut)-\(look.side)-\(look.wraps)-\(Int(look.box.height))-\(look.text.count).ppm"))
        }
        // Cut in the middle, ours has room for one letter more. Apple's puts what is left of a long text on the last line, where it isn't seen.
        #expect(all > 0 && far / all < (look.cut == "middle" ? 0.35 : 0.25), "\(far / all), ink \(b.reduce(0, +) / all)")
        // Apple's doesn't know the size of lines that it breaks.
        if look.wraps { return }
        let x = theirs.preferredFrameSize(), y = ours.preferredFrameSize()
        #expect(abs(x.width - y.width) <= 1.5 && abs(x.height - y.height) <= 1.5, "\(x) \(y)")
    }
    @Test func `styles have colours of their own`() throws {
        let l = CAText.CATextLayer(), f = try Font(data: Array(Data(contentsOf: URL(fileURLWithPath: file))), size: 40)
        var t = AttributedText("II", TextAttributes(f, color: [1, 0, 0, 1]))
        t.append("II", TextAttributes(f, color: [0, 0, 1, 1]))
        l.attributedString = t
        l.bounds = CG.CGRect(origin: .zero, size: l.preferredFrameSize())
        #expect(l.needsDisplay())
        l.displayIfNeeded()
        let i = try #require(l.contents), p = i.dataProvider!.data!, half = i.width / 2
        var red = [0, 0], blue = [0, 0]
        for y in 0..<i.height { for x in 0..<i.width { let k = y * i.bytesPerRow + x * 4; red[x / half.advanced(by: 1)] += Int(p[k]); blue[x / half.advanced(by: 1)] += Int(p[k + 2]) } }
        #expect(red[0] > 1000 && red[1] == 0 && blue[0] == 0 && blue[1] > 1000)
    }
}

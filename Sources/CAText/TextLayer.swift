// CAText/TextLayer.swift
// A layer with text in it.

public import CA
public import CG
internal import FontCore
import _Concurrency
internal import FontDrawing
internal import FontLayout
public import FontText
internal import Raster

nonisolated public struct CATextLayerAlignmentMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// As the text's own direction has it.
    public static let natural = Self(rawValue: "natural"), left = Self(rawValue: "left"), right = Self(rawValue: "right"), center = Self(rawValue: "center"), justified = Self(rawValue: "justified")
}
nonisolated public struct CATextLayerTruncationMode: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let none = Self(rawValue: "none"), start = Self(rawValue: "start"), middle = Self(rawValue: "middle"), end = Self(rawValue: "end")
}

/// Shows text. It is drawn on the processor when something about it changes, and a picture from then on.
///
/// There is no font until you give it one, as this knows nothing about those of the system.
open class CATextLayer: CALayer {
    public override init() { super.init(); needsDisplayOnBoundsChange = true }

    /// All in ``font``, ``fontSize`` and ``foregroundColor``.
    public final var string: String? { didSet { setNeedsText() } }
    /// Text with fonts, colours and paragraphs of its own, which is shown instead of ``string``.
    public final var attributedString: AttributedText? { didSet { setNeedsText() } }
    public final var font: Font? { didSet { setNeedsText() } }
    public final var fontSize: CGFloat = 36 { didSet { if fontSize != oldValue { setNeedsText() } } }
    public final var foregroundColor: CGColor? = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) { didSet { setNeedsText() } }
    /// Whether lines end where the layer does.
    public final var isWrapped = false { didSet { if isWrapped != oldValue { setNeedsText() } } }
    /// What is left out of a text that doesn't fit.
    public final var truncationMode = CATextLayerTruncationMode.none { didSet { if truncationMode != oldValue { setNeedsText() } } }
    public final var alignmentMode = CATextLayerAlignmentMode.natural { didSet { if alignmentMode != oldValue { setNeedsText() } } }

    /// The text with its lines, and the size they were made for.
    private var made: (frame: Frame, size: CGSize)?
    private var painter = TextPainter()
    private final func setNeedsText() { made = nil; setNeedsDisplay() }

    /// The text's own size, with one line for each paragraph unless ``isWrapped``.
    open override func preferredFrameSize() -> CGSize {
        guard let text = styled else { return .zero }
        var setter = Framesetter(text)
        let s = setter.suggestedSize(width: isWrapped && bounds.width > 0 ? Float(bounds.width) : .infinity)
        return CGSize(width: CGFloat(s.width).rounded(.up), height: CGFloat(s.height).rounded(.up))
    }

    private final var styled: AttributedText? {
        guard var text = attributedString ?? string.flatMap({ s in font.map { AttributedText(s, TextAttributes($0.withSize(Float(fontSize)), color: rgba(foregroundColor))) } }) else { return nil }
        text.updateParagraphs(0..<text.count) { p in
            switch alignmentMode {
            case .left: p.alignment = .left
            case .right: p.alignment = .right
            case .center: p.alignment = .center
            case .justified: p.alignment = .justified
            default: break
            }
            switch truncationMode {
            case .start: p.truncation = .start
            case .middle: p.truncation = .middle
            case .end: p.truncation = .end
            default: break
            }
            if !isWrapped { p.wrapping = .none }
        }
        return text
    }

    open override func draw(in context: CGContext) {
        let b = bounds
        if made?.size != b.size {
            made = styled.map { text in
                var setter = Framesetter(text)
                return (setter.frame(in: Path(Rect2D(minX: 0, minY: 0, maxX: Float(b.width), maxY: Float(b.height)))), b.size)
            }
        }
        guard let made else { return }
        context.saveGState()
        context.translateBy(x: b.minX, y: b.minY)
        made.frame.draw(in: context, with: &painter)
        context.restoreGState()
    }
    private final func rgba(_ c: CGColor?) -> RGBA {
        guard let c = c?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil), let p = c.components, p.count == 4 else { return [0, 0, 0, 0] }
        return RGBA(Float(p[0]), Float(p[1]), Float(p[2]), Float(p[3]))
    }
}

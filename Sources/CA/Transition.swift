// CA/Transition.swift
// From what a layer was to what it is.

internal import Timing

nonisolated public struct CATransitionType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let fade = Self(rawValue: "fade"), moveIn = Self(rawValue: "moveIn"), push = Self(rawValue: "push"), reveal = Self(rawValue: "reveal")
}
/// Where it comes from.
nonisolated public struct CATransitionSubtype: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let fromLeft = Self(rawValue: "fromLeft"), fromRight = Self(rawValue: "fromRight"), fromTop = Self(rawValue: "fromTop"), fromBottom = Self(rawValue: "fromBottom")
}

/// Shows how a layer and all in it become what they are now. Whatever is changed before the next commit is part of it.
///
///     let turn = CATransition()
///     turn.type = .push; turn.subtype = .fromRight
///     pages.add(turn, forKey: nil)
///     pages.sublayers = [next]
open class CATransition: CAAnimation {
    public final var type = CATransitionType.fade
    public final var subtype: CATransitionSubtype?
    /// Only a part of the way, from 0 to 1.
    public final var startProgress: Float = 0, endProgress: Float = 1
    override var action: Track.Action { .transition(Transition(type: type, subtype: subtype ?? .fromLeft, start: Double(startProgress), end: Double(endProgress))) }
}

nonisolated package struct Transition: Sendable {
    package var type: CATransitionType, subtype: CATransitionSubtype, start: Double, end: Double
    /// What there was. Nobody changes it any more.
    package var before: Picture?

    package final class Picture: Sendable {
        package let scene: CAScene
        init(_ s: CAScene) { scene = s }
    }
}
nonisolated extension LayerRecord {
    /// The transition that is under way, and how far.
    package func transition(at t: Double) -> (transition: Transition, progress: Double)? {
        for a in tracks { if case .transition(let v) = a.action, let p = a.clock.progress(at: t) { return (v, v.start + (v.end - v.start) * (a.curve?.value(at: p.share) ?? p.share)) } }
        return nil
    }
}

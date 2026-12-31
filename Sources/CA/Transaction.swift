// CA/Transaction.swift
// Changes that belong together.

/// Says how layers get to what they are changed to.
///
/// Changing a layer that is shown animates it, over a quarter of a second. Within a transaction, that can be slower, faster, or not at all:
///
///     CATransaction.begin()
///     CATransaction.setDisableActions(true)
///     layer.position = finger
///     CATransaction.commit()
///
/// Nothing is shown before ``CAContext/commit(atTime:)``, whether or not there is a transaction.
public enum CATransaction {
    struct State { var isDisabled = false, duration: Double?, curve: CAMediaTimingFunction?, completion: Completion? }
    /// Waits for all animations that were added in a transaction.
    final class Completion {
        var left = 0, isClosed = false
        let block: () -> Void
        init(_ block: @escaping () -> Void) { self.block = block }
        func one(_ change: Int) { left += change; if isClosed && left == 0 { left = -1; block() } }
    }
    private static var stack = [State()]
    static var state: State { stack[stack.count - 1] }

    public static func begin() { var s = state; s.completion = nil; stack.append(s) }
    public static func commit() {
        guard stack.count > 1 else { return }
        let c = stack.removeLast().completion
        c?.isClosed = true; c?.one(0)
    }
    public static func setDisableActions(_ v: Bool) { stack[stack.count - 1].isDisabled = v }
    public static func disableActions() -> Bool { state.isDisabled }
    public static func setAnimationDuration(_ v: Double) { stack[stack.count - 1].duration = v }
    public static func animationDuration() -> Double { state.duration ?? 0.25 }
    public static func setAnimationTimingFunction(_ v: CAMediaTimingFunction?) { stack[stack.count - 1].curve = v }
    public static func animationTimingFunction() -> CAMediaTimingFunction? { state.curve }
    /// Runs something when the animations of this transaction are over, or at its end if there are none. Say it before you change anything.
    public static func setCompletionBlock(_ block: @escaping () -> Void) { stack[stack.count - 1].completion = Completion(block) }
    public static func completionBlock() -> (() -> Void)? { state.completion?.block }
}

// CA/DisplayLink.swift
// Work that is done in step with a screen.

/// How often something wants to be called, in times per second.
nonisolated public struct CAFrameRateRange: Hashable, Sendable {
    public var minimum: Float, maximum: Float, preferred: Float
    /// - Parameter preferred: 0 for as often as the maximum allows.
    public init(minimum: Float, maximum: Float, preferred: Float = 0) { self.minimum = minimum; self.maximum = maximum; self.preferred = preferred }
    /// As often as the screen shows something.
    public static let `default` = Self(minimum: 0, maximum: 0)
}

/// Calls a function whenever a screen shows something new, or every second or third time.
///
///     let link = CADisplayLink { link in wheel.transform = .rotation(link.targetTimestamp, x: 0, y: 0, z: 1) }
///     link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60)
///     link.add(to: display)
public final class CADisplayLink {
    private let update: (CADisplayLink) -> Void
    public init(_ update: @escaping (CADisplayLink) -> Void) { self.update = update }

    /// When the screen showed something the last time, and when what is made now is seen, in seconds.
    public private(set) var timestamp = 0.0, targetTimestamp = 0.0
    /// How long it is from one call to the next.
    public private(set) var duration = 0.0
    public var isPaused = false
    public var preferredFrameRateRange = CAFrameRateRange.default

    /// Keeps the link, and calls it from now on.
    public func add(to display: CADisplay) { invalidate(); display.links.append(self); isIn = true }
    fileprivate var isIn = false
    /// It isn't called any more.
    public func invalidate() { isIn = false }

    /// Out of how many refreshes one is for it.
    static func step(_ range: CAFrameRateRange, rate: Double) -> Int {
        let most = range.maximum > 0 ? Double(range.maximum) : rate, wish = min(range.preferred > 0 ? Double(range.preferred) : most, most)
        var best = 1, distance = Double.infinity
        for n in 1...max(Int((rate / max(wish, 1)).rounded(.up)), 1) {
            let r = rate / Double(n)
            // A hundredth more is still the same rate.
            if r > most * 1.01 { best = n + 1; continue }
            if r < Double(range.minimum) * 0.99, n > 1 { break }
            if (r - wish).magnitude < distance { best = n; distance = (r - wish).magnitude }
        }
        return best
    }
    fileprivate func refresh(_ time: Double, _ next: Double) {
        let period = next - time
        if isPaused || !(period > 0) { return }
        let n = Self.step(preferredFrameRateRange, rate: 1 / period)
        // Links that are as slow as each other are called at the same time, so that the frames in between are free.
        if n > 1, (time / period).rounded().truncatingRemainder(dividingBy: Double(n)) != 0 { return }
        timestamp = time; targetTimestamp = time + period * Double(n); duration = period * Double(n)
        update(self)
    }
}

/// A screen, for those who want to be called when it shows something.
///
/// Whoever knows the screen calls ``refresh(at:next:)``, for instance from the display link of a platform.
public final class CADisplay {
    fileprivate(set) var links: [CADisplayLink] = []
    public init() {}
    /// Whether somebody wants to be called. If not, the screen can rest.
    public var isWanted: Bool { links.contains { $0.isIn && !$0.isPaused } }
    /// - Parameters:
    ///   - time: When the screen showed something the last time.
    ///   - next: When it does so again.
    public func refresh(at time: Double, next: Double) {
        links.removeAll { !$0.isIn }
        for l in links where l.isIn { l.refresh(time, next) }
    }
}

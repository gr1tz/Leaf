import Foundation
import Observation
import QuartzCore

/// Scroll physics for the carousel, stepped once per display refresh.
///
/// All input (trackpad, wheel, keys, clicks, scrubber) only moves `target`; a critically damped
/// spring pulls `position` after it. Velocity survives target changes, so any motion can be
/// interrupted by any other input without a jump. When at rest the display link is paused.
@MainActor @Observable
final class FlowEngine {
    /// Fractional index of the cover at the centre. Changes every frame while moving.
    private(set) var position: Double = 0
    /// `position` rounded. Changes only when a new cover crosses the centre.
    private(set) var center = 0
    /// The selected index.
    private(set) var focused = 0
    /// `focused`, limited to ~10 updates a second, for UI too heavy to refresh during a fling.
    /// Deliberately not observable: any SwiftUI update outside the carousel makes the window
    /// re-evaluate its toolbar, which costs more than a 120 Hz frame. Use `onSettle`.
    @ObservationIgnored private(set) var settledFocus = 0
    @ObservationIgnored var onSettle: ((Int) -> Void)?

    /// Called when a swipe, wheel or the scroll bar has moved the selection.
    @ObservationIgnored var onScroll: (() -> Void)?

    /// Set by the stage view: starts the display link.
    @ObservationIgnored var wake: (() -> Void)?

    @ObservationIgnored private var count = 0
    @ObservationIgnored private var velocity = 0.0
    @ObservationIgnored private var target = 0.0
    /// While tracking, `target` is a free-moving value; otherwise it is always a whole index.
    @ObservationIgnored private(set) var isTracking = false
    @ObservationIgnored private var releaseTime: CFTimeInterval?
    @ObservationIgnored private var lastSettle: CFTimeInterval = 0

    private static let trackingStiffness = 45.0
    private static let settlingStiffness = 13.0
    /// Longer jumps skip ahead so the travel time stays short.
    private static let maxTravel = 14.0

    private var lastIndex: Int { max(0, count - 1) }

    // MARK: Input

    func reset(count: Int, index: Int) {
        self.count = count
        isTracking = false
        releaseTime = nil
        velocity = 0
        target = Double(min(max(index, 0), lastIndex))
        position = target
        updateIndices()
        setSettled(focused)
    }

    func select(_ index: Int) {
        guard count > 0 else { return }
        isTracking = false
        releaseTime = nil
        target = Double(min(max(index, 0), lastIndex))
        let gap = target - position
        if abs(gap) > Self.maxTravel {
            position = target - (gap < 0 ? -Self.maxTravel : Self.maxTravel)
        }
        start()
    }

    func move(by steps: Int) { select(focused + steps) }

    func scroll(by steps: Int) {
        move(by: steps)
        onScroll?()
    }

    func beginTracking() {
        guard count > 0 else { return }
        isTracking = true
        releaseTime = nil
        target = position
        start()
    }

    /// Moves by a fraction of a cover. Returns false once momentum has nothing left to do.
    @discardableResult
    func track(_ delta: Double, momentum: Bool = false) -> Bool {
        guard count > 0 else { return false }
        if !isTracking { beginTracking() }
        releaseTime = nil
        let overshoot = max(0 - target, target - Double(lastIndex), 0)
        if momentum && overshoot > 0 {
            release()
            return false
        }
        target += delta / (1 + overshoot * 5) // rubber band past either end
        start()
        return true
    }

    /// Snaps to the nearest cover after `delay`, unless more tracking input arrives first.
    func release(after delay: CFTimeInterval = 0) {
        guard isTracking else { return }
        if delay > 0 {
            releaseTime = CACurrentMediaTime() + delay
        } else {
            select(Int(target.rounded()))
            onScroll?()
        }
        start()
    }

    /// Scrubber: jump straight to a fraction (0...1) of the collection.
    func scrub(to fraction: Double) {
        guard count > 0 else { return }
        select(Int((min(max(fraction, 0), 1) * Double(lastIndex)).rounded()))
        onScroll?()
    }

    // MARK: Simulation

    /// Advances one frame. Returns false when everything is at rest.
    func step(_ dt: Double) -> Bool {
        let now = CACurrentMediaTime()
        if let releaseTime, now >= releaseTime { release() }

        // Closed-form critically damped spring: stable at any frame rate.
        let stiffness = isTracking ? Self.trackingStiffness : Self.settlingStiffness
        let offset = position - target
        let drift = (velocity + stiffness * offset) * dt
        let decay = exp(-stiffness * dt)
        velocity = (velocity - stiffness * drift) * decay
        position = target + (offset + drift) * decay

        let resting = abs(position - target) < 0.0005 && abs(velocity) < 0.005
        if resting {
            position = target
            velocity = 0
        }
        updateIndices()
        if settledFocus != focused, resting || now - lastSettle > 0.1 {
            lastSettle = now
            setSettled(focused)
        }
        return !resting || releaseTime != nil
    }

    private func start() {
        updateIndices()
        if let wake { wake() } else { position = target; updateIndices(); setSettled(focused) }
    }

    // Guarded writes, so observers are only invalidated by real changes.
    private func updateIndices() {
        let newCenter = min(max(Int(position.rounded()), 0), lastIndex)
        if center != newCenter { center = newCenter }
        let newFocus = min(max(Int(target.rounded()), 0), lastIndex)
        if focused != newFocus { focused = newFocus }
    }

    private func setSettled(_ index: Int) {
        guard settledFocus != index else { return }
        settledFocus = index
        onSettle?(index)
    }
}

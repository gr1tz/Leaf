import AppKit
import SwiftUI

enum Key {
    static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
    static let home: UInt16 = 115, end: UInt16 = 119
    static let enter: UInt16 = 36, keypadEnter: UInt16 = 76, space: UInt16 = 49
}

/// Invisible AppKit view behind the carousel. Provides what SwiftUI doesn't: a display link tied to
/// the current screen and raw scroll phases.
struct StageInput: NSViewRepresentable {
    let library: Library
    let metrics: StageMetrics

    func makeNSView(context: Context) -> StageNSView { StageNSView(library: library) }
    func updateNSView(_ view: StageNSView, context: Context) { view.metrics = metrics }
    static func dismantleNSView(_ view: StageNSView, coordinator: ()) { view.tearDown() }
}

@MainActor
final class StageNSView: NSView {
    var metrics = StageMetrics(size: .zero)
    private let library: Library
    private var engine: FlowEngine { library.engine }

    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    private var monitors: [Any] = []

    private enum Axis { case horizontal, vertical }
    private var gestureActive = false
    private var gestureAxis: Axis?
    private var ignoresMomentum = false
    private var videoSwipe: CGFloat = 0
    private var hasSwipedVideo = false

    init(library: Library) {
        self.library = library
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tearDown()
        guard window != nil else { return }

        adoptScreenColorSpace()
        library.quickLook.stage = self

        let link = displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        engine.wake = { [weak self] in
            guard let link = self?.link, link.isPaused else { return }
            self?.lastFrame = nil
            link.isPaused = false
        }

        // A monitor rather than a responder override: scrolling must work over the SwiftUI covers
        // drawn on top of this view.
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handleScroll(event) == true ? nil : event
            },
        ].compactMap { $0 }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties() // also sent when the display's colour space changes
        adoptScreenColorSpace()
    }

    private func adoptScreenColorSpace() {
        if let space = window?.screen?.colorSpace?.cgColorSpace, space.model == .rgb {
            library.covers.colorSpace = space
        }
    }

    func tearDown() {
        link?.invalidate()
        link = nil
        engine.wake = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    @objc private func frame(_ link: CADisplayLink) {
        // Clamped so a hitch slows the motion down rather than making it jump.
        let dt = lastFrame.map { min(link.targetTimestamp - $0, 1.0 / 20) } ?? link.duration
        lastFrame = link.targetTimestamp
        if !engine.step(dt) { link.isPaused = true }
    }

    /// Where Quick Look zooms from and to.
    var focusedCoverScreenFrame: NSRect {
        guard let window, let item = library.focusedItem else { return .zero }
        let art = library.covers.cached(item)?.artSize ?? CGSize(width: 1, height: 1)
        let size = metrics.displaySize(of: art)
        let rect = NSRect(x: bounds.midX - size.width / 2, y: metrics.floor - size.height,
                          width: size.width, height: size.height)
        return window.convertToScreen(convert(rect, to: nil))
    }

    // MARK: Scrolling

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard event.window === window else { return false }
        if library.player.isShowingVideo { return handleVideoSwipe(event) }
        let isInside = bounds.contains(convert(event.locationInWindow, from: nil))
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY

        // Notched mouse wheel: one cover per notch, a few if spun fast.
        guard event.hasPreciseScrollingDeltas else {
            guard isInside else { return false }
            let delta = abs(dx) > abs(dy) ? dx : dy
            if delta != 0 {
                let steps = min(max(Int(abs(delta).rounded()), 1), 4)
                engine.scroll(by: delta < 0 ? steps : -steps)
            }
            return true
        }

        // Smooth-scrolling mice send pixel deltas without phases, so settle when they go quiet.
        if event.phase.isEmpty && event.momentumPhase.isEmpty {
            guard isInside else { return false }
            engine.track(items(abs(dx) > abs(dy) ? dx : dy))
            engine.release(after: 0.12)
            return true
        }

        // Trackpad. A gesture belongs to the view it began in, even if the pointer leaves.
        if !event.phase.isDisjoint(with: [.mayBegin, .began]) {
            gestureActive = isInside
            gestureAxis = nil
            ignoresMomentum = false
        }
        guard gestureActive else { return false }

        if !event.momentumPhase.isEmpty {
            guard !ignoresMomentum else { return true }
            let delta = gestureAxis == .vertical ? dy : dx
            if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                engine.release()
            } else if abs(delta) < 1.5 && event.momentumPhase == .changed {
                // Let the spring finish instead of waiting out the long, slow tail.
                ignoresMomentum = true
                engine.release()
            } else if engine.track(items(delta), momentum: true) {
                engine.release(after: 0.12)
            } else {
                ignoresMomentum = true
            }
            return true
        }

        if event.phase == .ended || event.phase == .cancelled {
            engine.release(after: 0.05) // momentum, if any, starts within this window
        } else if dx != 0 || dy != 0 {
            let axis = gestureAxis ?? (abs(dy) > abs(dx) ? .vertical : .horizontal)
            gestureAxis = axis
            engine.track(items(axis == .vertical ? dy : dx))
        }
        return true
    }

    /// The covers are hidden behind a video, so each sideways swipe moves by exactly one.
    private func handleVideoSwipe(_ event: NSEvent) -> Bool {
        if !event.phase.isDisjoint(with: [.mayBegin, .began]) {
            gestureActive = bounds.contains(convert(event.locationInWindow, from: nil))
            gestureAxis = nil
            videoSwipe = 0
            hasSwipedVideo = false
        }
        guard gestureActive, !(event.phase.isEmpty && event.momentumPhase.isEmpty) else { return false }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if gestureAxis == nil, dx != 0 || dy != 0 { gestureAxis = abs(dy) > abs(dx) ? .vertical : .horizontal }
        guard gestureAxis == .horizontal else { return false }
        if event.momentumPhase.isEmpty { videoSwipe += dx }
        if !hasSwipedVideo, abs(videoSwipe) > 40 {
            hasSwipedVideo = true
            engine.scroll(by: videoSwipe < 0 ? 1 : -1)
        }
        return true
    }

    private func items(_ points: CGFloat) -> Double { -points / metrics.pointsPerItem }
}

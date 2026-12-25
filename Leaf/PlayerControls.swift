import AVKit
import SwiftUI

/// Flat back, play and forward buttons.
struct TransportControls: View {
    let player: Player
    var body: some View {
        HStack(spacing: 14) {
            button("Previous Track", "backward.fill", 16) { player.previous() }.disabled(player.current == nil)
            button(player.isPlaying ? "Pause" : "Play", player.isPlaying ? "pause.fill" : "play.fill", 23) { player.togglePlay() }
            button("Next Track", "forward.fill", 16) { player.next() }.disabled(player.current == nil)
        }
    }

    private func button(_ name: String, _ symbol: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Fixed width, so nothing shifts when Play turns into Pause.
            Image(systemName: symbol).font(.system(size: size)).frame(width: size + 8, height: 30)
        }
        .buttonStyle(FlatGlyphButton())
        .accessibilityLabel(name)
        .help(name)
    }
}

private struct FlatGlyphButton: ButtonStyle {
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isOn ? Color(red: 0.1, green: 0.42, blue: 0.88) : Color(white: !isEnabled ? 0.62 : configuration.isPressed ? 0.1 : 0.34))
            .shadow(color: .white.opacity(0.8), radius: 0, y: 1)
            .contentShape(Rectangle())
    }
}

/// The system's AirPlay menu, drawn in the toolbar's grey.
struct AirPlayButton: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = player
        view.isRoutePickerButtonBordered = false
        view.setRoutePickerButtonColor(NSColor(white: 0.34, alpha: 1), for: .normal)
        return view
    }
    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}

/// Plays the current song over and over.
struct LoopButton: View {
    let player: Player
    var body: some View {
        let isOn = player.repeatMode == .one
        Button { player.repeatMode = isOn ? .off : .one } label: {
            Image(systemName: "repeat.1").font(.system(size: 14, weight: .semibold)).frame(width: 24, height: 30)
        }
        .buttonStyle(FlatGlyphButton(isOn: isOn))
        .accessibilityLabel("Loop Song")
        .accessibilityValue(isOn ? "On" : "Off")
        .help(isOn ? "Stop looping this song" : "Loop this song")
    }
}

/// Mouse tracking for sliders in the toolbar. A SwiftUI drag gesture loses to window dragging
/// there; an AppKit view doesn't.
private struct DragTrack: NSViewRepresentable {
    let onDrag: (CGFloat) -> Void
    var onEnd: () -> Void = {}

    final class TrackView: NSView {
        var onDrag: (CGFloat) -> Void = { _ in }
        var onEnd: () -> Void = {}
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { mouseDragged(with: event) }
        override func mouseDragged(with event: NSEvent) { onDrag(convert(event.locationInWindow, from: nil).x) }
        override func mouseUp(with event: NSEvent) { onEnd() }
    }

    func makeNSView(context: Context) -> TrackView { TrackView() }
    func updateNSView(_ view: TrackView, context: Context) {
        view.onDrag = onDrag
        view.onEnd = onEnd
    }
}

struct VolumeSlider: View {
    let player: Player
    var body: some View {
        HStack(spacing: 5) {
            GeometryReader { proxy in
                let travel = max(proxy.size.width - 13, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.72).shadow(.inner(color: .black.opacity(0.4), radius: 1, y: 1))).frame(height: 5)
                    Capsule().fill(Color(white: 0.45)).frame(width: travel * player.volume + 6.5, height: 5)
                    Circle().fill(LinearGradient(colors: [.white, Color(white: 0.7)], startPoint: .top, endPoint: .bottom))
                        .overlay(Circle().strokeBorder(Color(white: 0.35), lineWidth: 1))
                        .frame(width: 13, height: 13)
                        .offset(x: travel * player.volume)
                }
                .frame(maxHeight: .infinity)
                .overlay { DragTrack { x in player.volume = min(max((x - 6.5) / travel, 0), 1) } }
            }
            .frame(width: 78)
        }
        .foregroundStyle(Color(white: 0.25))
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(player.volume.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { player.volume = min(max(player.volume + ($0 == .increment ? 0.1 : -0.1), 0), 1) }
    }
}

/// The leaf from the app icon, split along its middle, with a stem.
private struct LeafShape: Shape {
    func path(in rect: CGRect) -> Path {
        let blade = rect.height * 0.88, gap = rect.width * 0.03
        return Path { path in
            for side in [-1.0, 1.0] {
                let edge = (0...30).map { step in
                    let t = Double(step) / 30
                    let width = pow(max(sin(.pi * pow(t, 1.22)), 0), 0.95) * (rect.width / 2 - gap)
                    return CGPoint(x: rect.midX + side * (gap + width), y: rect.minY + t * blade)
                }
                path.addLines(edge)
                path.closeSubpath()
            }
            path.addRect(CGRect(x: rect.midX - gap * 1.6, y: rect.minY + blade, width: gap * 3.2, height: rect.height - blade))
        }
    }
}

/// The silver display with the current track and its progress.
struct TrackDisplay: View {
    let player: Player

    var body: some View {
        VStack(spacing: 1) {
            if let item = player.current {
                Text(item.title).font(Retro.font(11, bold: true))
                Text(item.media.map { [$0.artist, $0.album].filter { !$0.isEmpty }.joined(separator: " — ") } ?? " ")
                    .font(Retro.font(10))
                ProgressRow(player: player)
            } else {
                LeafShape().fill(Color(white: 0.33)).frame(width: 21, height: 30)
                    .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
                    .accessibilityHidden(true)
            }
        }
        .lineLimit(1)
        .foregroundStyle(Color(white: 0.12))
        .padding(.horizontal, 12)
        .frame(maxWidth: 560, maxHeight: .infinity)
        .background(LinearGradient(
            stops: [.init(color: Color(red: 0.70, green: 0.73, blue: 0.79), location: 0),
                    .init(color: Color(red: 0.88, green: 0.90, blue: 0.93), location: 0.55),
                    .init(color: Color(red: 0.95, green: 0.96, blue: 0.97), location: 1)],
            startPoint: .top, endPoint: .bottom))
        .overlay(Rectangle().strokeBorder(Color(white: 0.55), lineWidth: 1))
    }
}

/// Separate, so that only this redraws as time passes.
private struct ProgressRow: View {
    let player: Player
    @State private var scrub: Double?

    var body: some View {
        let fraction = scrub ?? (player.duration > 0 ? min(player.time / player.duration, 1) : 0)
        let time = scrub.map { $0 * player.duration } ?? player.time
        HStack(spacing: 6) {
            Text(clockText(time)).frame(width: 44, alignment: .trailing)
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Rectangle().strokeBorder(Color(white: 0.25), lineWidth: 1)
                    Color(white: 0.25).opacity(0.25).frame(width: width * fraction)
                    Rectangle().fill(Color(white: 0.12)).frame(width: 6, height: 6).rotationEffect(.degrees(45))
                        .offset(x: (width - 6) * fraction)
                }
                .overlay {
                    DragTrack { x in
                        scrub = min(max(x / width, 0), 1)
                    } onEnd: {
                        if let scrub { player.seek(to: scrub * player.duration) }
                        scrub = nil
                    }
                    .padding(.vertical, -5)
                }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            Text("-" + clockText(player.duration - time)).frame(width: 44, alignment: .leading)
        }
        .font(Retro.font(10))
        .monospacedDigit()
    }
}

/// The video, in place of the covers while it plays.
struct VideoStage: View {
    let player: Player
    var body: some View {
        ZStack(alignment: .topTrailing) {
            VideoSurface(player: player.avPlayer)
            Button("Close Video", systemImage: "xmark.circle.fill") { player.stop() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 20))
                .foregroundStyle(.white, .black.opacity(0.6))
                .padding(10)
        }
        .background(.black)
    }
}

private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.updatesNowPlayingInfoCenter = false
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }
}

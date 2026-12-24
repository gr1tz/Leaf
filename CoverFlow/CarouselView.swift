import SwiftUI

/// Geometry derived from the stage size.
struct StageMetrics: Equatable {
    /// Covers are fitted into a square of this side.
    let side: CGFloat
    /// Distance from the top of the stage to the line the covers stand on.
    let floor: CGFloat
    /// Distance between neighbouring side covers.
    let spacing: CGFloat
    /// Extra distance between the centre cover and its neighbours.
    let gap: CGFloat
    /// Covers to keep alive on each side of the centre.
    let reach: Int

    init(size: CGSize) {
        side = max(60, min(size.height * 0.78, size.width * 0.5, 560))
        floor = max(side + size.height * 0.03, size.height * 0.81)
        spacing = side * 0.23
        gap = side * 0.5
        reach = max(3, Int(((size.width / 2 - gap) / spacing).rounded(.up)) + 2)
    }

    var pointsPerItem: CGFloat { max(40, spacing * 0.8) }

    /// Points per pixel; tiny images are shown at most at 1 point per pixel.
    func scale(for art: CGSize) -> CGFloat { min(side / max(art.width, art.height), 1) }

    func displaySize(of art: CGSize) -> CGSize {
        // A unit size stands for "unknown" and fills the square.
        let scale = max(art.width, art.height) <= 1 ? side : scale(for: art)
        return CGSize(width: art.width * scale, height: art.height * scale)
    }
}

struct CarouselView: View {
    let library: Library

    var body: some View {
        GeometryReader { proxy in
            let metrics = StageMetrics(size: proxy.size)
            ZStack {
                Color.black
                StageInput(library: library, metrics: metrics)
                // An overlay, because the reflections are taller than the stage and must not stretch it.
                Color.clear.overlay(alignment: .top) { covers(metrics) }
                CaptionView(library: library)
                    .padding(.horizontal, 24)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, metrics.floor + 9)
                AquaScroller(engine: library.engine, count: library.items.count)
                    .frame(width: proxy.size.width * 0.76)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 17)
            }
        }
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    // Reads `engine.center`, not `position`: this runs once per cover passed, not once per frame.
    private func covers(_ metrics: StageMetrics) -> some View {
        let items = library.items
        let center = library.engine.center
        let lower = max(0, min(center - metrics.reach, items.count))
        let upper = max(lower, min(center + metrics.reach + 1, items.count))
        let visible = (lower..<upper).map { Slot(index: $0, item: items[$0]) }

        return ZStack(alignment: .top) {
            ForEach(visible) { slot in
                CoverView(item: slot.item, index: slot.index, metrics: metrics, library: library)
            }
        }
        .padding(.top, metrics.floor - metrics.side)
    }

    private struct Slot: Identifiable {
        let index: Int
        let item: FileItem
        var id: URL { item.id }
    }
}

private struct CoverView: View {
    let item: FileItem
    let index: Int
    let metrics: StageMetrics
    let library: Library
    @State private var loaded: (key: String, cover: Cover)?

    var body: some View {
        let cover = library.covers.cached(item) ?? (loaded?.key == item.cacheKey ? loaded?.cover : nil)
        CoverFace(cover: cover ?? .placeholder, metrics: metrics)
            .onTapGesture {
                NSApp.keyWindow?.makeFirstResponder(nil) // leave the search field
                // First click brings a cover to the centre; a double-click there opens it.
                if index == library.engine.focused {
                    if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { library.open(item) }
                } else {
                    library.engine.select(index)
                }
            }
            .onDrag { NSItemProvider(object: item.url as NSURL) } preview: {
                DragPreview(cover: cover ?? .placeholder)
            }
            .contextMenu { FileActions(item: item, index: index, library: library) }
            .accessibilityElement()
            .accessibilityLabel(item.name)
            .accessibilityAddTraits(.isButton)
            .animation(.easeOut(duration: 0.18), value: cover == nil)
            .modifier(CoverPose(engine: library.engine, index: index, metrics: metrics))
            .task(id: item.cacheKey) {
                if let cover = await library.covers.cover(for: item) { loaded = (item.cacheKey, cover) }
            }
    }
}

/// The bitmap, standing on the floor line of a square box with room below for the reflection.
private struct CoverFace: View {
    let cover: Cover
    let metrics: StageMetrics

    var body: some View {
        let scale = metrics.scale(for: cover.artSize)
        let pad = CGFloat(Cover.padding) * scale
        let art = CGSize(width: cover.artSize.width * scale, height: cover.artSize.height * scale)
        Image(decorative: cover.image, scale: 1)
            .resizable()
            .frame(width: CGFloat(cover.image.width) * scale, height: CGFloat(cover.image.height) * scale)
            .id(ObjectIdentifier(cover))
            .transition(.opacity)
            .contentShape(Path(CGRect(x: pad, y: pad, width: art.width, height: art.height)))
            .offset(y: metrics.side - art.height - pad)
            .frame(width: metrics.side, height: metrics.side * (1 + Cover.reflection), alignment: .top)
    }
}

/// Places one cover in 3D. The only per-frame work: a handful of these small bodies.
private struct CoverPose: ViewModifier {
    let engine: FlowEngine
    let index: Int
    let metrics: StageMetrics

    func body(content: Content) -> some View {
        let distance = Double(index) - engine.position
        let near = min(max(distance, -1), 1)
        // Smoothstep: covers ease out of the row and square up as they reach the centre.
        let turn = near.magnitude * near.magnitude * (3 - 2 * near.magnitude) * (near < 0 ? -1 : 1)
        content
            .scaleEffect(1 - 0.2 * turn.magnitude, anchor: UnitPoint(x: 0.5, y: 0.62))
            .rotation3DEffect(
                .degrees(-60 * turn), axis: (x: 0, y: 1, z: 0),
                anchor: UnitPoint(x: 0.5, y: 0.5 / (1 + Cover.reflection)), perspective: 0.55)
            .offset(x: distance * metrics.spacing + turn * metrics.gap)
            .zIndex(-distance.magnitude)
    }
}

private struct FileActions: View {
    let item: FileItem
    let index: Int
    let library: Library

    var body: some View {
        if item.isPlayable {
            Button("Play") { library.player.play(item, in: library.items) }
        }
        Button(library.isMedia ? "Open in Default App" : "Open") {
            if library.isMedia { NSWorkspace.shared.open(item.url) } else { library.open(item) }
        }
        Button("Quick Look") {
            library.engine.select(index)
            library.quickLook.toggle()
        }
        Button("Show in Finder") { library.reveal(item) }
    }
}

private struct DragPreview: View {
    let cover: Cover
    var body: some View {
        let pad = Cover.padding
        let art = CGRect(x: pad, y: pad, width: Int(cover.artSize.width), height: Int(cover.artSize.height))
        Image(decorative: cover.image.cropping(to: art) ?? cover.image, scale: 1)
            .resizable()
            .scaledToFit()
            .frame(width: 128, height: 128)
    }
}

private struct CaptionView: View {
    let library: Library
    var body: some View {
        VStack(spacing: 2) {
            Text(library.focusedItem?.title ?? " ")
            if let artist = library.focusedItem?.media?.artist, !artist.isEmpty { Text(artist) }
        }
            .font(Retro.font(library.isMedia ? 12 : 13))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.middle)
            .shadow(color: .black, radius: 2)
            .allowsHitTesting(false)
    }
}

/// The black glass scroll bar under the covers.
private struct AquaScroller: View {
    let engine: FlowEngine
    let count: Int

    var body: some View {
        HStack(spacing: 0) {
            arrow("arrowtriangle.left.fill", "Previous") { engine.move(by: -1) }
            GeometryReader { proxy in
                let width = proxy.size.width
                let thumb = max(44, width / CGFloat(max(count, 1)))
                let travel = max(width - thumb, 1)
                let progress = min(max(engine.position / Double(max(count - 1, 1)), 0), 1)
                Capsule()
                    .fill(LinearGradient(stops: [
                        .init(color: Color(white: 0.42), location: 0), .init(color: Color(white: 0.16), location: 0.48),
                        .init(color: .black, location: 0.5), .init(color: Color(white: 0.13), location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(Color(white: 0.75), lineWidth: 1))
                    .frame(width: thumb)
                    .offset(x: travel * progress)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        engine.scrub(to: (drag.location.x - thumb / 2) / travel)
                    })
            }
            arrow("arrowtriangle.right.fill", "Next") { engine.move(by: 1) }
        }
        .frame(height: 15)
        .background(Capsule().fill(Color(white: 0.35).opacity(0.55)))
        .overlay(Capsule().strokeBorder(Color(white: 0.6), lineWidth: 1))
        .opacity(count > 1 ? 1 : 0)
    }

    private func arrow(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 7)).foregroundStyle(.white.opacity(0.85))
                .frame(width: 22, height: 15).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }
}

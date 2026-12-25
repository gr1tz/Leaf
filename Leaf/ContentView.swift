import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var library: Library
    @State private var isDropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            RetroToolbar(library: library)
            HStack(spacing: 0) {
                SidebarView(library: library).frame(width: 190)
                Color(white: 0.5).frame(width: 1)
                browser
            }
            statusBar
        }
        .background(WindowSetup())
        .background(KeyInput(library: library))
        .ignoresSafeArea()
        .frame(minWidth: 950, minHeight: 520)
        .preferredColorScheme(.light)
        .overlay {
            if isDropTarget {
                Rectangle().strokeBorder(Color(red: 0.22, green: 0.46, blue: 0.84), lineWidth: 4)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], delegate: FolderDrop(library: library, isTargeted: $isDropTarget))
        .navigationTitle(library.title)
        .fileImporter(isPresented: $library.isPickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): library.open(url)
            case .failure(let error): library.errorMessage = error.localizedDescription
            }
        }
        .alert("Leaf", isPresented: Binding(
            get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } }
        )) {} message: { Text(library.errorMessage ?? "") }
    }

    @ViewBuilder private var browser: some View {
        if library.shownMode == .coverFlow {
            BrowserSplit(library: library)
        } else {
            Group {
                switch library.shownMode {
                case .icons: IconGrid(library: library)
                case .columns: ColumnBrowser(library: library)
                default: FileList(library: library)
                }
            }
            .overlay {
                // The columns stay useful when the folder is empty.
                if library.shownMode != .columns { EmptyNote(library: library).foregroundStyle(Color(white: 0.45)) }
            }
            .overlay { if library.player.isShowingVideo { VideoStage(player: library.player) } }
        }
    }

    private var statusBar: some View {
        Text(status)
            .font(Retro.font(11))
            .foregroundStyle(Color(white: 0.15))
            .frame(maxWidth: .infinity)
            .frame(height: library.isMedia ? 27 : 22)
            .background(Retro.metal(active: true))
            .overlay(alignment: .leading) { if library.isMedia { playModes.padding(.leading, 10) } }
            .overlay(alignment: .top) { Retro.line.frame(height: 1) }
    }

    private var playModes: some View {
        let player = library.player
        return HStack(spacing: 0) {
            Button { player.isShuffling.toggle() } label: {
                Image(systemName: "shuffle").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(player.isShuffling ? Color.blue : Color(white: 0.25))
            }
            .buttonStyle(MetalButton(edge: .leading))
            .accessibilityLabel("Shuffle").accessibilityValue(player.isShuffling ? "On" : "Off").help("Shuffle")
            Button {
                player.repeatMode = switch player.repeatMode { case .off: .all; case .all: .one; case .one: .off }
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(player.repeatMode == .off ? Color(white: 0.25) : Color.blue)
            }
            .buttonStyle(MetalButton(edge: .trailing))
            .accessibilityLabel("Repeat").help("Repeat: off, all, one")
            .accessibilityValue(player.repeatMode == .off ? "Off" : player.repeatMode == .all ? "All" : "One")
        }
    }

    private var status: String {
        if library.isLoading { return "Loading…" }
        let total = library.totalCount.formatted()
        if library.items.count != library.totalCount { return "\(library.items.count.formatted()) of \(total) items" }
        if library.isTruncated { return "First \(total) items" }
        if library.isMedia {
            let seconds = library.items.reduce(0) { $0 + ($1.media?.duration ?? 0) }
            let bytes = library.items.reduce(0) { $0 + $1.size }
            return "\(total) items, \(clockText(seconds)) total time, \(bytes.formatted(.byteCount(style: .file)))"
        }
        return library.totalCount == 1 ? "1 item" : "\(total) items"
    }
}

/// Covers above, list below, resized with the grip at the bottom of the stage.
private struct BrowserSplit: View {
    let library: Library
    @State private var fraction = 0.68

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let stage = min(max(height * fraction, 200), max(200, height - 90))
            VStack(spacing: 0) {
                CarouselView(library: library)
                    .overlay { EmptyNote(library: library).foregroundStyle(.white.opacity(0.7)).environment(\.colorScheme, .dark) }
                    .overlay { if library.player.isShowingVideo { VideoStage(player: library.player) } }
                    .overlay(alignment: .bottom) { grip(height: height) }
                    .frame(height: stage)
                FileList(library: library)
            }
            .coordinateSpace(.named("split"))
        }
    }

    private func grip(height: CGFloat) -> some View {
        VStack(spacing: 1.5) {
            ForEach(0..<3, id: \.self) { _ in Color(white: 0.7).frame(width: 15, height: 1) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 15)
        .contentShape(Rectangle())
        .pointerStyle(.rowResize)
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("split")).onChanged {
            fraction = min(max($0.location.y / max(height, 1), 0.2), 0.9)
        })
    }
}

private struct EmptyNote: View {
    let library: Library

    var body: some View {
        if library.items.isEmpty {
            if library.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Text(library.query.isEmpty ? "No items" : "No items match “\(library.query)”").font(Retro.font(13))
            }
        }
    }
}

/// Accepts folders only, so files dragged out of the carousel don't light up the window.
private struct FolderDrop: DropDelegate {
    let library: Library
    @Binding var isTargeted: Bool

    private var folder: URL? {
        let urls = NSPasteboard(name: .drag).readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            return values?.isDirectory == true && values?.isPackage != true
        }
    }

    func validateDrop(info: DropInfo) -> Bool { folder != nil }
    func dropEntered(info: DropInfo) { isTargeted = true }
    func dropExited(info: DropInfo) { isTargeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }
    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        guard let folder else { return false }
        library.open(folder)
        return true
    }
}

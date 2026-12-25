import SwiftUI

/// The four ways to look at a folder, in the order of the toolbar's View buttons.
enum ViewMode: String, CaseIterable, Identifiable {
    case icons = "Icons", list = "List", columns = "Columns", coverFlow = "Cover Flow"
    var id: Self { self }
}

/// The toolbar's segmented View switch.
struct ViewSwitch: View {
    @Bindable var library: Library

    var body: some View {
        HStack(spacing: -1) {
            ForEach(ViewMode.allCases) { mode in
                Button { library.viewMode = mode } label: { ViewGlyph(mode: mode).frame(width: 13, height: 11) }
                    .buttonStyle(MetalButton(
                        edge: mode == .icons ? .leading : mode == .coverFlow ? .trailing : .middle,
                        isOn: library.viewMode == mode))
                    .accessibilityLabel("View as \(mode.rawValue)")
                    .accessibilityAddTraits(library.viewMode == mode ? .isSelected : [])
                    .help("View as \(mode.rawValue)")
            }
        }
    }
}

private struct ViewGlyph: View {
    let mode: ViewMode

    var body: some View {
        switch mode {
        case .icons:
            Path { path in
                for x in [1.5, 8.5] { for y in [0.5, 6.5] { path.addRect(CGRect(x: x, y: y, width: 3, height: 3.5)) } }
            }.stroke(lineWidth: 1)
        case .list:
            Path { path in for y in 0..<4 { path.addRect(CGRect(x: 0, y: Double(y) * 3 + 0.5, width: 13, height: 1)) } }
        case .columns:
            Path { path in for x in 0..<3 { path.addRect(CGRect(x: 0.5 + Double(x) * 4, y: 0.5, width: 4, height: 10)) } }
                .stroke(lineWidth: 1)
        case .coverFlow:
            Path { path in
                path.addRect(CGRect(x: 3.5, y: 1.5, width: 6, height: 8))
                for x in [0, 2, 10.5, 12.5] { path.addRect(CGRect(x: x, y: 1, width: 0.75, height: 9)) }
            }
        }
    }
}

// MARK: Icons

struct IconGrid: View {
    let library: Library
    private static let cell = CGSize(width: 124, height: 136)

    var body: some View {
        GeometryReader { proxy in
            let columns = max(1, Int((proxy.size.width - 24) / Self.cell.width))
            let items = library.items
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns), spacing: 0) {
                        ForEach(items.indices, id: \.self) { index in
                            IconCell(item: items[index], index: index, library: library)
                                .frame(height: Self.cell.height)
                        }
                    }
                    .padding(12)
                }
                .onAppear { reader.scrollTo(library.engine.focused, anchor: .center) }
                .onChange(of: library.engine.focused) { _, index in reader.scrollTo(index) }
            }
            .id(library.location)
            .onChange(of: columns, initial: true) { library.gridColumns = columns }
        }
        .background(.white)
    }
}

private struct IconCell: View {
    let item: FileItem
    let index: Int
    let library: Library

    var body: some View {
        let isSelected = library.engine.focused == index
        VStack(spacing: 4) {
            Thumbnail(item: item, library: library)
                .frame(width: 84, height: 84)
                .padding(5)
                .background(RoundedRectangle(cornerRadius: 7).fill(.black.opacity(isSelected ? 0.14 : 0)))
            Text(item.title).font(Retro.font(11)).multilineTextAlignment(.center).lineLimit(2).truncationMode(.middle)
                .foregroundStyle(isSelected ? .white : .black)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? Retro.row : .clear))
                .padding(.horizontal, 4)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .fileRow(item, library: library) { library.engine.select(index) }
        .contextMenu { FileActions(item: item, index: index, library: library) }
    }
}

/// A small preview of the file, or its icon until that is ready.
private struct Thumbnail: View {
    let item: FileItem
    let library: Library
    @State private var loaded: (key: String, image: CGImage)?

    var body: some View {
        Group {
            if let image = library.covers.cachedThumbnail(item) ?? (loaded?.key == item.cacheKey ? loaded?.image : nil) {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
                    .shadow(color: .black.opacity(item.isFolder ? 0 : 0.35), radius: 1.5, y: 1)
            } else {
                Image(nsImage: TypeIcons.icon(for: item.type)).resizable().scaledToFit()
            }
        }
        .task(id: item.cacheKey) {
            if let image = await library.covers.thumbnail(for: item) { loaded = (item.cacheKey, image) }
        }
    }
}

// MARK: Columns

/// One column per folder on the way to the current one, then what the selected item holds.
struct ColumnBrowser: View {
    let library: Library

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(columns, id: \.self) { folder in
                    FolderColumn(library: library, folder: folder, next: next(after: folder))
                        .frame(width: 215)
                    Color(white: 0.75).frame(width: 1)
                }
                if let item = library.focusedItem, !item.isFolder {
                    FilePreview(item: item, library: library).frame(width: 270)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .defaultScrollAnchor(.trailing, for: .initialOffset)
        .defaultScrollAnchor(.trailing, for: .sizeChanges)
        .background(.white)
    }

    /// Folder paths; an empty one stands for the results of a saved search.
    private var columns: [String] {
        var paths = library.folder.map { Self.ancestry(of: $0.path) } ?? [""]
        if let item = library.focusedItem, item.isFolder { paths.append(item.url.path) }
        return paths
    }

    private func next(after folder: String) -> String? {
        let columns = columns
        return columns.firstIndex(of: folder).flatMap { columns.indices.contains($0 + 1) ? columns[$0 + 1] : nil }
    }

    /// From the home folder or the disk down to `path`.
    static func ancestry(of path: String) -> [String] {
        let home = URL.homeDirectory.path, parts = path.split(separator: "/")
        var root = "/"
        if path == home || path.hasPrefix(home + "/") {
            root = home
        } else if parts.count >= 2, parts[0] == "Volumes" {
            root = "/Volumes/\(parts[1])"
        }
        var paths = [root]
        for part in path.dropFirst(root.count).split(separator: "/") {
            paths.append((paths.last == "/" ? "" : paths[paths.count - 1]) + "/" + part)
        }
        return paths
    }
}

private struct FolderColumn: View {
    let library: Library
    let folder: String
    /// The folder shown in the column to the right.
    let next: String?
    @State private var loaded: [FileItem] = []

    private struct LoadKey: Equatable { let isCurrent: Bool, sort: FileSort }

    /// The column with the window's selection. Its files come sorted and filtered from the library.
    private var isCurrent: Bool { folder == library.folder?.path ?? "" }

    var body: some View {
        let isCurrent = isCurrent
        let items = isCurrent && !(library.isLoading && library.items.isEmpty) ? library.items : loaded
        let selected = isCurrent ? library.engine.focused : items.firstIndex { $0.url.path == next }
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { index in
                        row(items[index], index: index, isCurrent: isCurrent, isSelected: index == selected)
                    }
                }
            }
            .onChange(of: selected, initial: true) { if let selected { reader.scrollTo(selected) } }
        }
        // Kept for when the selection moves on to another column.
        .onChange(of: library.revision, initial: true) {
            if self.isCurrent, !library.isLoading, library.query.isEmpty { loaded = library.items }
        }
        .task(id: LoadKey(isCurrent: isCurrent, sort: library.sort)) {
            guard !isCurrent else { return }
            // Folders that are only passed with the arrow keys are never read.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            let url = URL(filePath: folder), sort = library.sort
            let files = await Task.detached(priority: .userInitiated) {
                (try? FolderScanner.scan(url, recursive: false).items.sorted(using: sort)) ?? []
            }.value
            if !Task.isCancelled { loaded = files }
        }
    }

    @ViewBuilder private func row(_ item: FileItem, index: Int, isCurrent: Bool, isSelected: Bool) -> some View {
        let isBlue = isSelected && isCurrent
        let content = HStack(spacing: 5) {
            Image(nsImage: TypeIcons.icon(for: item.type)).resizable().frame(width: 16, height: 16)
            Text(item.title).font(Retro.font(12)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if item.isFolder {
                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 7)).opacity(isBlue ? 1 : 0.5)
            }
        }
        .foregroundStyle(isBlue ? .white : .black)
        .padding(.horizontal, 8)
        .frame(height: 19)
        .background(isBlue ? Retro.row : Color(white: 0.82).opacity(isSelected ? 1 : 0))
        .contentShape(Rectangle())
        .fileRow(item, library: library) {
            if isCurrent { library.engine.select(index) } else { library.open(URL(filePath: folder), selecting: item.url) }
        }
        if isCurrent {
            content.contextMenu { FileActions(item: item, index: index, library: library) }
        } else {
            content.contextMenu { Button("Show in Finder") { library.reveal(item) } }
        }
    }
}

private struct FilePreview: View {
    let item: FileItem
    let library: Library

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Thumbnail(item: item, library: library).frame(width: 190, height: 190)
                Text(item.title).font(Retro.font(12, bold: true)).multilineTextAlignment(.center)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                    detail("Kind", item.kind)
                    detail("Size", item.sizeText)
                    detail("Modified", item.dateText)
                }
            }
            .foregroundStyle(.black)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    private func detail(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).font(Retro.font(11)).foregroundStyle(Color(white: 0.45)).gridColumnAlignment(.trailing)
            Text(value).font(Retro.font(11))
        }
    }
}

private extension View {
    /// Click selects, double-click opens, dragging takes the file along.
    func fileRow(_ item: FileItem, library: Library, select: @escaping () -> Void) -> some View {
        onTapGesture {
            NSApp.keyWindow?.makeFirstResponder(nil) // leave the search field
            if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { library.open(item) } else { select() }
        }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { select() }
    }
}

// MARK: Keyboard

/// Window-wide keys. They must work in every view, whatever has the focus.
struct KeyInput: NSViewRepresentable {
    let library: Library

    func makeNSView(context: Context) -> KeyView { KeyView(library: library) }
    func updateNSView(_ view: KeyView, context: Context) {}
    static func dismantleNSView(_ view: KeyView, coordinator: ()) { view.tearDown() }

    @MainActor
    final class KeyView: NSView {
        private let library: Library
        private var monitor: Any?

        init(library: Library) {
            self.library = library
            super.init(frame: .zero)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tearDown()
            guard let window else { return }
            library.quickLook.install(in: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }

        func tearDown() {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil,
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
            // Leave typing in the search field alone.
            if window.firstResponder is NSText { return false }
            let mode = library.shownMode
            // An empty folder still has a way back in the column view.
            if mode == .columns, event.keyCode == Key.left { return library.leaveColumn() }
            guard !library.items.isEmpty else { return false }

            let engine = library.engine
            switch event.keyCode {
            case Key.right where mode == .columns:
                if let item = library.focusedItem, item.isFolder { library.open(item) }
                return true
            case Key.up, Key.down:
                // Next to the covers, and once clicked, the list handles these itself.
                if mode == .coverFlow || window.firstResponder is NSTableView { return false }
                let step = mode == .icons ? library.gridColumns : 1
                let index = engine.focused + (event.keyCode == Key.up ? -step : step)
                if library.items.indices.contains(index) { engine.select(index) }
            case Key.left: engine.move(by: -1)
            case Key.right: engine.move(by: 1)
            case Key.home: engine.select(0)
            case Key.end: engine.select(library.items.count - 1)
            case Key.space:
                // As in iTunes, Space plays and pauses in the media library.
                if !event.isARepeat { if library.isMedia { library.player.togglePlay() } else { library.quickLook.toggle() } }
                return true
            case Key.enter, Key.keypadEnter:
                if !event.isARepeat { library.openFocused() }
                return true
            default: return false
            }
            library.playbackFollowsSelection()
            return true
        }
    }
}

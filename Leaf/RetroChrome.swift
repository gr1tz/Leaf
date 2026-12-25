import SwiftUI

/// Colours and fonts of the 2009-era Finder.
enum Retro {
    static func font(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom("Lucida Grande", fixedSize: size).weight(bold ? .bold : .regular)
    }
    static let sidebar = Color(red: 0.855, green: 0.882, blue: 0.906)
    static let line = Color(white: 0.32)
    static let selection = LinearGradient(
        colors: [Color(red: 0.36, green: 0.58, blue: 0.84), Color(red: 0.10, green: 0.34, blue: 0.68)],
        startPoint: .top, endPoint: .bottom)
    /// Selected files.
    static let row = Color(red: 0.22, green: 0.459, blue: 0.843)
    static func silver(active: Bool) -> LinearGradient {
        LinearGradient(colors: active ? [Color(white: 0.95), Color(white: 0.79)] : [Color(white: 0.97), Color(white: 0.9)],
                       startPoint: .top, endPoint: .bottom)
    }
    static func metal(active: Bool) -> LinearGradient {
        LinearGradient(colors: active ? [Color(white: 0.79), Color(white: 0.59)] : [Color(white: 0.93), Color(white: 0.82)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// Title bar and toolbar in one piece of brushed grey.
struct RetroToolbar: View {
    @Bindable var library: Library
    @Environment(\.appearsActive) private var isActive
    @FocusState private var isSearching: Bool

    var body: some View {
        Group {
            if library.isMedia { mediaBar } else { finderBar }
        }
        .frame(height: library.isMedia ? 62 : 68)
        .background {
            (library.isMedia ? Retro.silver(active: isActive) : Retro.metal(active: isActive))
                .overlay(alignment: .top) { Color.white.opacity(0.5).frame(height: 1) }
                .overlay(alignment: .bottom) { Retro.line.frame(height: 1) }
                .overlay { WindowDragArea() }
        }
        .onChange(of: library.searchRequests) { isSearching = true }
    }

    @ViewBuilder private var finderButtons: some View {
                item("Back") {
                    HStack(spacing: 0) {
                        Button { library.goBack() } label: { Image(systemName: "arrowtriangle.left.fill").font(.system(size: 9)).frame(width: 14) }
                            .buttonStyle(MetalButton(edge: .leading)).disabled(library.backStack.isEmpty)
                           .accessibilityLabel("Back")
                        Button { library.goForward() } label: { Image(systemName: "arrowtriangle.right.fill").font(.system(size: 9)).frame(width: 14) }
                            .buttonStyle(MetalButton(edge: .trailing)).disabled(library.forwardStack.isEmpty)
                           .accessibilityLabel("Forward")
                    }
                }
                item("View") { ViewSwitch(library: library) }
                item("Open") {
                    Button { library.isPickingFolder = true } label: { Image(systemName: "folder.fill").frame(width: 24) }
                        .accessibilityLabel("Open Folder")
                }
                item("Quick Look") {
                    Button { library.quickLook.toggle() } label: { Image(systemName: "eye.fill").frame(width: 24) }
                        .disabled(library.items.isEmpty).accessibilityLabel("Quick Look")
                }
                item("Action") {
                    menu("gearshape.fill", label: "Action") {
                        Button("Open") { library.openFocused() }
                        Button("Quick Look") { library.quickLook.toggle() }
                        Button("Show in Finder") { if let item = library.focusedItem { library.reveal(item) } }
                    }
                    .disabled(library.items.isEmpty)
                }
                item("Arrange") {
                    menu("arrow.up.arrow.down", label: "Arrange") { arrangeMenu }
                }
    }

    private var finderBar: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 5) {
                    Image(nsImage: titleIcon).resizable().frame(width: 16, height: 16)
                    Text(library.title).font(Retro.font(13)).lineLimit(1).truncationMode(.middle)
                        .shadow(color: .white.opacity(0.5), radius: 0, y: 1)
                }
                .foregroundStyle(Color(white: isActive ? 0.1 : 0.45))
                .padding(.horizontal, 80)
                .allowsHitTesting(false)
                HStack { WindowButtons(); Spacer() }.padding(.leading, 8)
            }
            .frame(height: 23)

            HStack(alignment: .top, spacing: 18) {
                finderButtons
                if library.player.current != nil { playback }
                Spacer(minLength: 0)
                item("Search") { searchField }
            }
            .buttonStyle(MetalButton())
            .padding(.horizontal, 14)
            .padding(.top, 3)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// One row, after iTunes 11.
    private var mediaBar: some View {
        HStack(spacing: 16) {
            TransportControls(player: library.player).padding(.leading, 74)
            VolumeSlider(player: library.player)
            AirPlayButton(player: library.player.avPlayer).frame(width: 22, height: 22).help("AirPlay")
            LoopButton(player: library.player)
            TrackDisplay(player: library.player).frame(maxWidth: .infinity)
            searchField
        }
        .padding(.trailing, 14)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .topLeading) { WindowButtons().padding(.leading, 8).padding(.top, 7) }
    }

    private var playback: some View {
        HStack(spacing: 16) {
            TransportControls(player: library.player)
            LoopButton(player: library.player)
            TrackDisplay(player: library.player).frame(height: 44).frame(maxWidth: .infinity)
        }
        .offset(y: -6)
    }

    private var titleIcon: NSImage {
        library.folder.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .folder)
    }

    @ViewBuilder private var arrangeMenu: some View {
        Picker("Sort By", selection: Binding(
            get: { library.sort.field },
            set: { library.sort = FileSort(field: $0, order: $0.naturalOrder) }
        )) {
            ForEach(FileSort.Field.files) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.inline)
        Picker("Order", selection: $library.sort.order) {
            Text("Ascending").tag(SortOrder.forward)
            Text("Descending").tag(SortOrder.reverse)
        }
        .pickerStyle(.inline)
        Divider()
        Toggle("Include Subfolders", isOn: $library.includesSubfolders)
    }

    private func menu(_ symbol: String, label: String, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 6))
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
    }

    private func item(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 2) {
            content().frame(height: 23)
            Text(label).font(Retro.font(11)).foregroundStyle(Color(white: isActive ? 0.1 : 0.45))
                .shadow(color: .white.opacity(0.4), radius: 0, y: 1)
                .accessibilityHidden(true)
        }
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .bold)).foregroundStyle(.gray)
            TextField("", text: $library.query, prompt: library.isMedia ? Text("Search Library") : nil)
                .textFieldStyle(.plain)
                .font(Retro.font(12))
                .foregroundStyle(.black)
                .focused($isSearching)
                .accessibilityLabel("Filter by name")
                // Return hands the keyboard back to the covers.
                .onSubmit { NSApp.keyWindow?.makeFirstResponder(nil) }
                .onExitCommand { library.query = ""; NSApp.keyWindow?.makeFirstResponder(nil) }
            if !library.query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { library.query = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.gray)
            }
        }
        .padding(.horizontal, 7)
        // Folder windows give the playing track some of the room.
        .frame(width: library.isMedia ? 170 : library.player.current == nil ? 200 : 130, height: 21)
        .background(Capsule().fill(.white.shadow(.inner(color: .black.opacity(0.45), radius: 1.5, y: 1))))
        .overlay(Capsule().strokeBorder(Color(white: 0.42), lineWidth: 1))
    }
}

struct MetalButton: ButtonStyle {
    enum Edge { case leading, middle, trailing, both }
    var edge = Edge.both
    /// The chosen button of a group.
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let left: CGFloat = edge == .leading || edge == .both ? 4 : 0, right: CGFloat = edge == .trailing || edge == .both ? 4 : 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: left, bottomLeadingRadius: left, bottomTrailingRadius: right, topTrailingRadius: right)
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(Color(white: isOn ? 1 : isEnabled ? 0.2 : 0.6))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(shape.fill(LinearGradient(
                colors: isOn ? [Color(white: 0.36), Color(white: 0.5)] : configuration.isPressed ? [Color(white: 0.55), Color(white: 0.7)] : [Color(white: 0.99), Color(white: 0.76)],
                startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(Color(white: 0.4), lineWidth: 1))
            .shadow(color: .white.opacity(0.45), radius: 0, y: 1)
            .contentShape(Rectangle())
    }
}

/// Aqua gel close, minimise and zoom buttons.
private struct WindowButtons: View {
    @Environment(\.appearsActive) private var isActive
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 7) {
            gel("Close", "xmark", Color(red: 0.93, green: 0.27, blue: 0.23)) { $0.performClose(nil) }
            gel("Minimize", "minus", Color(red: 0.96, green: 0.70, blue: 0.16)) { $0.miniaturize(nil) }
            gel("Zoom", "plus", Color(red: 0.38, green: 0.74, blue: 0.24)) { $0.performZoom(nil) }
        }
        .onHover { isHovering = $0 }
    }

    private func gel(_ name: String, _ symbol: String, _ color: Color, action: @escaping (NSWindow) -> Void) -> some View {
        Button {
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) { action(window) }
        } label: {
            ZStack {
                Circle().fill(isActive || isHovering ? color : Color(white: 0.8))
                Circle().fill(RadialGradient(colors: [.white.opacity(0.75), .clear], center: UnitPoint(x: 0.5, y: 1), startRadius: 0, endRadius: 8))
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 8, height: 5).offset(y: -3)
                if isHovering { Image(systemName: symbol).font(.system(size: 7, weight: .black)).foregroundStyle(.black.opacity(0.6)) }
                Circle().strokeBorder(.black.opacity(0.45), lineWidth: 0.8)
            }
            .frame(width: 13, height: 13)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// Moves the window, or zooms it on a double-click.
private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

/// Removes the modern title bar so the retro one can take its place.
struct WindowSetup: NSViewRepresentable {
    final class SetupView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.appearance = NSAppearance(named: .aqua)
            hideTitleBar()
            // The system would drag the window from anywhere in the title bar's strip, even from
            // the volume slider. `WindowDragArea` does it instead, from the empty parts only.
            window.isMovable = false
            // SwiftUI brings the buttons back when it updates the window.
            NotificationCenter.default.removeObserver(self)
            NotificationCenter.default.addObserver(
                self, selector: #selector(hideTitleBar), name: NSWindow.didUpdateNotification, object: window)
            // Otherwise the search field takes the keyboard when the window opens.
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }

        @objc private func hideTitleBar() {
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window?.standardWindowButton(kind) else { continue }
                if !button.isHidden { button.isHidden = true }
                if let bar = button.superview?.superview, !bar.isHidden { bar.isHidden = true }
            }
        }
    }
    func makeNSView(context: Context) -> SetupView { SetupView() }
    func updateNSView(_ view: SetupView, context: Context) {}
}

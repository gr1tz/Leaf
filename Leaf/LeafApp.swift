import SwiftUI

@main
struct LeafApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var library = Library()

    var body: some Scene {
        Window("Leaf", id: "main") {
            ContentView(library: library)
                // Folders dropped on the Dock icon or opened from Finder.
                .onOpenURL { library.open($0) }
                .task { library.restoreLastFolder() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 740)
        .commands {
            CommandGroup(before: .toolbar) {
                Picker("View", selection: $library.viewMode) {
                    ForEach(Array(ViewMode.allCases.enumerated()), id: \.element) { index, mode in
                        Text("as \(mode.rawValue)").tag(mode)
                            .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                    }
                }
                .pickerStyle(.inline).labelsHidden()
                .disabled(library.isMedia)
                Divider()
            }
            CommandMenu("Go") {
                Button("Back") { library.goBack() }.keyboardShortcut("[").disabled(library.backStack.isEmpty)
                Button("Forward") { library.goForward() }.keyboardShortcut("]").disabled(library.forwardStack.isEmpty)
                Divider()
                Button("Music") { library.go(to: .search(.music)) }.keyboardShortcut("1")
                Button("Movies") { library.go(to: .search(.films)) }.keyboardShortcut("2")
            }
            CommandMenu("Controls") {
                Button("Play or Pause") { library.player.togglePlay() }.keyboardShortcut("p")
                Button("Next Track") { library.player.next() }.keyboardShortcut(.rightArrow)
                Button("Previous Track") { library.player.previous() }.keyboardShortcut(.leftArrow)
                Button("Stop") { library.player.stop() }.keyboardShortcut(".")
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Folder…") { library.isPickingFolder = true }
                    .keyboardShortcut("o")
                Button("Reload") { library.reload() }
                    .keyboardShortcut("r")
                Button("Find") { library.searchRequests += 1 }
                    .keyboardShortcut("f")
                Divider()
                Button("Open Selected File") { library.openFocused() }
                    .keyboardShortcut(.downArrow)
                    .disabled(library.items.isEmpty)
                Button("Quick Look") { library.quickLook.toggle() }
                    .keyboardShortcut("y")
                    .disabled(library.items.isEmpty)
                Button("Show in Finder") { if let item = library.focusedItem { library.reveal(item) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(library.items.isEmpty)
            }
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

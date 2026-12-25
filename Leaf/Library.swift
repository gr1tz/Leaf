import AppKit
import Observation

/// Something the window can show.
enum Location: Hashable, Sendable {
    case folder(URL)
    case search(SmartSearch)
}

/// The current location: scanning, sorting, filtering, selection and file actions.
@MainActor @Observable
final class Library {
    let engine = FlowEngine()
    let covers = CoverStore()
    let player = Player()
    @ObservationIgnored let quickLook = QuickLookController()

    private(set) var location: Location?
    private(set) var backStack: [Location] = []
    private(set) var forwardStack: [Location] = []
    /// Counts ⌘F presses; the search field watches it.
    var searchRequests = 0
    /// Sorted and filtered.
    private(set) var items: [FileItem] = [] { didSet { revision += 1 } }
    /// Counts changes to `items`, so the list can tell when to reload without comparing arrays.
    private(set) var revision = 0
    private(set) var totalCount = 0
    private(set) var isTruncated = false
    private(set) var isLoading = false
    var errorMessage: String?
    /// How folders and saved searches are shown.
    var viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: viewModeKey) ?? "") ?? .coverFlow {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: Self.viewModeKey) }
    }
    /// Music and Movies always show covers.
    var shownMode: ViewMode { isMedia ? .coverFlow : viewMode }
    /// Icons per row, for the up and down keys.
    @ObservationIgnored var gridColumns = 1
    var isPickingFolder = false

    var query = "" { didSet { if query != oldValue { arrange() } } }
    var sort = FileSort() { didSet { if sort != oldValue { arrange() } } }
    var includesSubfolders = false { didSet { if includesSubfolders != oldValue { reload() } } }

    @ObservationIgnored private var otherSort = FileSort(field: .artist)
    @ObservationIgnored private var allItems: [FileItem] = []
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var arrangeTask: Task<Void, Never>?
    @ObservationIgnored private var followTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    /// The file to select once its folder has loaded.
    @ObservationIgnored private var pendingSelection: String?
    private static let bookmarkKey = "folderBookmark"
    private static let viewModeKey = "viewMode"

    /// The list's table, updated directly when the selection settles.
    @ObservationIgnored var selectListRow: ((Int) -> Void)?

    init() {
        quickLook.library = self
        engine.onSettle = { [weak self] index in
            self?.selectListRow?(index)
            self?.quickLook.refresh()
        }
        player.onError = { [weak self] in self?.errorMessage = $0 }
        engine.onScroll = { [weak self] in self?.playbackFollowsSelection() }
        // The covers follow the music.
        player.onTrackChange = { [weak self] in self?.select($0.id) }
        player.defaultSource = { [weak self] in
            guard let self, let item = focusedItem, item.isPlayable else { return nil }
            return (item, items)
        }
    }

    var focusedItem: FileItem? { items.indices.contains(engine.focused) ? items[engine.focused] : nil }

    var folder: URL? {
        if case .folder(let url) = location { url } else { nil }
    }

    /// Music or Movies: the iTunes face of the window.
    var isMedia: Bool {
        if case .search(let search) = location { search.isLibrary } else { false }
    }

    var title: String {
        switch location {
        case .folder(let url): url.path
        case .search(let search): search.rawValue
        case nil: "Leaf"
        }
    }

    // MARK: Navigation

    func open(_ url: URL, selecting item: URL? = nil) {
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            errorMessage = "“\(url.lastPathComponent)” isn’t a folder that can be opened."
            return
        }
        go(to: .folder(url.standardizedFileURL), selecting: item)
    }

    /// Steps out to the enclosing column. False if this is the first one.
    func leaveColumn() -> Bool {
        guard let folder, ColumnBrowser.ancestry(of: folder.path).count > 1 else { return false }
        open(folder.deletingLastPathComponent(), selecting: folder)
        return true
    }

    func go(to destination: Location, selecting item: URL? = nil) {
        guard destination != location else { return }
        if let location { backStack.append(location) }
        forwardStack = []
        show(destination, selecting: item)
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        if let location { forwardStack.append(location) }
        show(previous)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        if let location { backStack.append(location) }
        show(next)
    }

    private func show(_ destination: Location, selecting item: URL? = nil) {
        pendingSelection = item?.path
        let wasMedia = isMedia
        location = destination
        if isMedia != wasMedia { (sort, otherSort) = (otherSort, sort) }
        arrangeTask?.cancel()
        cancelFollow()
        allItems = []
        items = []
        totalCount = 0
        engine.reset(count: 0, index: 0)
        query = ""
        watcher?.cancel()
        watcher = nil
        if let folder {
            if let bookmark = try? folder.bookmarkData() {
                UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            }
            watch(folder)
        }
        reload()
    }

    /// Reopens the last folder, or the home folder if there is none.
    func restoreLastFolder() {
        guard location == nil else { return }
        let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) ?? Data()
        var isStale = false
        if let url = try? URL(resolvingBookmarkData: data, options: .withoutUI, bookmarkDataIsStale: &isStale),
           FileManager.default.fileExists(atPath: url.path) {
            open(url)
        } else {
            open(.homeDirectory)
        }
    }

    func reload() {
        guard let location else { return }
        scanTask?.cancel()
        isLoading = true
        let recursive = includesSubfolders
        scanTask = Task {
            let scan = Task.detached(priority: .userInitiated) {
                switch location {
                case .folder(let url): try FolderScanner.scan(url, recursive: recursive)
                case .search(let search): try search.run()
                }
            }
            do {
                let result = try await withTaskCancellationHandler { try await scan.value } onCancel: { scan.cancel() }
                guard !Task.isCancelled else { return }
                allItems = result.items
                isTruncated = result.truncated
                arrange()
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                errorMessage = "Couldn’t show “\(title)”. \(error.localizedDescription)"
            }
        }
    }

    private func arrange() {
        arrangeTask?.cancel()
        let source = allItems, sort = sort
        let query = query.trimmingCharacters(in: .whitespaces)
        arrangeTask = Task {
            let result = await Task.detached(priority: .userInitiated) {
                let matches = query.isEmpty ? source : source.filter {
                    $0.name.localizedStandardContains(query) || $0.media.map {
                        [$0.title, $0.artist, $0.album].contains { $0.localizedStandardContains(query) }
                    } == true
                }
                return matches.sorted(using: sort)
            }.value
            guard !Task.isCancelled else { return }
            let selected = pendingSelection ?? focusedItem?.url.path
            pendingSelection = nil
            items = result
            totalCount = source.count
            isLoading = false
            engine.reset(count: result.count, index: result.firstIndex { $0.url.path == selected } ?? 0)
            quickLook.refresh()
        }
    }

    /// Picks up files added, removed or renamed directly inside the folder.
    private func watch(_ url: URL) {
        watcher?.cancel()
        watcher = nil
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: .main)
        var pending: Task<Void, Never>?
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                pending?.cancel()
                pending = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    if !Task.isCancelled { self?.reload() }
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    // MARK: Actions

    func select(_ id: FileItem.ID) {
        if let index = items.firstIndex(where: { $0.id == id }) { engine.select(index) }
    }

    /// Call after a key or a swipe moves the selection: if one of these files is playing, playback moves too.
    func playbackFollowsSelection() {
        let wasPending = followTask != nil
        cancelFollow()
        guard player.isPlaying || wasPending, let item = focusedItem, item.isPlayable,
              let current = player.current, current.id != item.id,
              items.contains(where: { $0.id == current.id }) else { return }
        followTask = Task {
            // Holding an arrow key or swiping repeatedly plays only the file it stops on.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            followTask = nil
            // Mid-swipe, letting go calls this again.
            if player.isPlaying, !engine.isTracking { player.play(item, in: items) }
        }
    }

    private func cancelFollow() {
        followTask?.cancel()
        followTask = nil
    }

    func openFocused() {
        if let item = focusedItem { open(item) }
    }

    func open(_ item: FileItem) {
        if item.isFolder { return open(item.url) }
        if isMedia { return player.play(item, in: items) }
        if !NSWorkspace.shared.open(item.url) {
            errorMessage = "No app could open “\(item.name)”."
        }
    }

    func reveal(_ item: FileItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
}

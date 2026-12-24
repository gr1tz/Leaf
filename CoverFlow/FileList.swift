import SwiftUI
import UniformTypeIdentifiers

/// The compact list under the carousel, kept in step with its selection.
struct FileList: View {
    let library: Library

    var body: some View {
        FileTable(library: library, revision: library.revision, sort: library.sort,
                  isMedia: library.isMedia, playing: library.player.current?.id)
    }
}

/// `NSTableView` rather than SwiftUI's `Table`, whose selection updates take time proportional to
/// the row count (20 ms and more at 5,000 files), which drops frames while the carousel moves.
private struct FileTable: NSViewRepresentable {
    let library: Library
    let revision: Int
    let sort: FileSort
    let isMedia: Bool
    let playing: FileItem.ID?

    fileprivate static let columns: [(field: FileSort.Field, width: CGFloat, minWidth: CGFloat)] = [
        (.name, 380, 180), (.modified, 180, 100), (.size, 90, 60), (.type, 180, 80),
        (.time, 60, 50), (.artist, 170, 80), (.album, 190, 80), (.genre, 110, 60),
    ]

    func makeCoordinator() -> Coordinator { Coordinator(library: library) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = StripedTableView()
        table.style = .plain
        table.rowHeight = 19
        table.intercellSpacing = NSSize(width: 6, height: 0)
        table.headerView?.frame.size.height = 18
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel("Files")
        for (field, width, minWidth) in Self.columns {
            let column = NSTableColumn(identifier: .init(field.rawValue))
            column.headerCell = AquaHeaderCell(textCell: field.rawValue)
            if field == .size || field == .time { column.headerCell.alignment = .right }
            column.width = width
            column.minWidth = minWidth
            column.sortDescriptorPrototype = NSSortDescriptor(
                key: field.rawValue, ascending: field.naturalOrder == .forward)
            table.addTableColumn(column)
        }

        let coordinator = context.coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.openClicked)
        table.setDraggingSourceOperationMask([.copy, .link, .generic], forLocal: false)
        let menu = NSMenu()
        for (title, action) in [
            ("Open", #selector(Coordinator.openClicked)),
            ("Quick Look", #selector(Coordinator.previewClicked)),
            ("Show in Finder", #selector(Coordinator.revealClicked)),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = coordinator
        }
        table.menu = menu
        coordinator.table = table
        library.selectListRow = { [weak coordinator] in coordinator?.select($0) }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(revision: revision, sort: sort, isMedia: isMedia, playing: playing)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuItemValidation {
        private let library: Library
        weak var table: NSTableView?
        private var items: [FileItem] = []
        private var revision = -1
        /// True while the table is being changed to match the library, not by the user.
        private var isSyncing = false
        private var playing: FileItem.ID?

        init(library: Library) { self.library = library }

        func update(revision: Int, sort: FileSort, isMedia: Bool, playing: FileItem.ID?) {
            guard let table else { return }
            isSyncing = true
            defer { isSyncing = false }

            // Every column exists from the start; each mode shows its own.
            var columnsChanged = false
            for column in table.tableColumns {
                let fields = isMedia ? FileSort.Field.media : FileSort.Field.files
                let isHidden = !fields.contains { $0.rawValue == column.identifier.rawValue }
                if column.isHidden != isHidden {
                    column.isHidden = isHidden
                    columnsChanged = true
                }
            }
            // After layout, when the list knows its width.
            if columnsChanged { DispatchQueue.main.async { [weak self] in self?.fitNameColumn() } }
            if playing != self.playing {
                self.playing = playing
                table.reloadData(forRowIndexes: IndexSet(items.indices), columnIndexes: [0])
            }
            let descriptor = NSSortDescriptor(key: sort.field.rawValue, ascending: sort.order == .forward)
            if table.sortDescriptors.first != descriptor { table.sortDescriptors = [descriptor] }
            if revision != self.revision {
                self.revision = revision
                items = library.items
                table.reloadData()
                select(library.engine.settledFocus)
            }
        }

        /// Gives the name column whatever the other visible columns leave over.
        private func fitNameColumn() {
            guard let table, let width = table.enclosingScrollView?.contentSize.width,
                  let name = table.tableColumns.first else { return }
            let others = table.tableColumns.dropFirst().filter { !$0.isHidden }
                .reduce(0) { $0 + $1.width + table.intercellSpacing.width }
            name.width = max(name.minWidth, width - others - table.intercellSpacing.width)
        }

        func select(_ selected: Int) {
            // A selection that settles before SwiftUI delivers new items waits for `update`.
            guard let table, revision == library.revision else { return }
            let wasSyncing = isSyncing
            isSyncing = true
            defer { isSyncing = wasSyncing }
            if items.indices.contains(selected), table.selectedRow != selected {
                table.selectRowIndexes([selected], byExtendingSelection: false)
                table.scrollRowToVisible(selected)
            }
        }

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let field = FileSort.Field(rawValue: column.identifier.rawValue) else { return nil }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView
                ?? makeCell(field, column.identifier)
            let item = items[row]
            cell.textField?.stringValue = switch field {
            case .name: item.title
            case .modified: item.dateText
            case .size: item.sizeText
            case .type: item.kind
            case .time: item.media.map { $0.duration > 0 ? clockText($0.duration) : "" } ?? ""
            case .artist: item.media?.artist ?? ""
            case .album: item.media?.album ?? ""
            case .genre: item.media?.genre ?? ""
            }
            cell.imageView?.image = item.id == playing
                ? NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Playing")
                : TypeIcons.icon(for: item.type)
            return cell
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { AquaRowView() }

        private func makeCell(_ field: FileSort.Field, _ identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingMiddle
            text.font = AquaHeaderCell.lucida(12)
            text.textColor = .labelColor
            if field == .size || field == .time { text.alignment = .right }
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            var leading = cell.leadingAnchor
            if field == .name {
                let icon = NSImageView()
                icon.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(icon)
                cell.imageView = icon
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 16),
                    icon.heightAnchor.constraint(equalToConstant: 16),
                ])
                leading = icon.trailingAnchor
            }
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: leading, constant: field == .name ? 6 : 2),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        // MARK: User input

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncing, let table else { return }
            if table.selectedRow >= 0 {
                library.engine.select(table.selectedRow)
                // Clicking a row only selects it; the arrow keys also change the song.
                if NSApp.currentEvent?.type == .keyDown { library.playbackFollowsSelection() }
            } else if items.indices.contains(library.engine.focused) {
                // Clicking below the last row clears the selection; the carousel always has one.
                table.selectRowIndexes([library.engine.focused], byExtendingSelection: false)
            }
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !isSyncing, let first = tableView.sortDescriptors.first,
                  let field = first.key.flatMap(FileSort.Field.init) else { return }
            library.sort = FileSort(field: field, order: first.ascending ? .forward : .reverse)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            items[row].url as NSURL
        }

        private var clickedItem: FileItem? {
            guard let row = table?.clickedRow, items.indices.contains(row) else { return nil }
            return items[row]
        }

        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { clickedItem != nil }

        @objc func openClicked() { if let item = clickedItem { library.open(item) } }
        @objc func revealClicked() { if let item = clickedItem { library.reveal(item) } }
        @objc func previewClicked() {
            guard let row = table?.clickedRow, items.indices.contains(row) else { return }
            library.engine.select(row)
            library.quickLook.toggle()
        }
    }
}

/// Pale blue stripes that continue below the last row.
private final class StripedTableView: NSTableView {
    override func drawBackground(inClipRect clip: NSRect) {
        NSColor.white.setFill()
        clip.fill()
        NSColor(srgbRed: 0.929, green: 0.953, blue: 0.996, alpha: 1).setFill()
        var row = max(0, Int(clip.minY / rowHeight))
        while CGFloat(row) * rowHeight < clip.maxY {
            if row % 2 == 1 {
                NSRect(x: clip.minX, y: CGFloat(row) * rowHeight, width: clip.width, height: rowHeight).fill()
            }
            row += 1
        }
    }
}

private final class AquaRowView: NSTableRowView {
    // The selection mirrors the covers, so it stays blue whatever has the keyboard.
    override var isEmphasized: Bool { get { true } set {} }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(srgbRed: 0.22, green: 0.459, blue: 0.843, alpha: 1).setFill()
        bounds.fill()
    }
}

private final class AquaHeaderCell: NSTableHeaderCell {
    static func lucida(_ size: CGFloat) -> NSFont { NSFont(name: "Lucida Grande", size: size) ?? .systemFont(ofSize: size) }

    override func draw(withFrame frame: NSRect, in view: NSView) {
        let sorted = (view as? NSTableHeaderView)?.tableView?.sortDescriptors.first
        let isSorted = sorted?.key == stringValue
        let colors: [NSColor] = isSorted
            ? [NSColor(srgbRed: 0.80, green: 0.89, blue: 0.97, alpha: 1), NSColor(srgbRed: 0.45, green: 0.68, blue: 0.90, alpha: 1)]
            : [NSColor(white: 1, alpha: 1), NSColor(white: 0.88, alpha: 1)]
        NSGradient(colors: colors)?.draw(in: frame, angle: view.isFlipped ? 90 : -90)
        NSColor(white: 0.68, alpha: 1).setFill()
        NSRect(x: frame.minX, y: frame.maxY - 1, width: frame.width, height: 1).fill()
        NSRect(x: frame.maxX - 1, y: frame.minY, width: 1, height: frame.height).fill()

        let text = NSAttributedString(string: stringValue, attributes: [.font: Self.lucida(11), .foregroundColor: NSColor.black])
        let size = text.size()
        let inset: CGFloat = stringValue == FileSort.Field.name.rawValue ? 30 : 6
        let x = alignment == .right ? frame.maxX - size.width - (isSorted ? 18 : 6) : frame.minX + inset
        text.draw(at: NSPoint(x: x, y: frame.midY - size.height / 2))

        if isSorted {
            let up = sorted?.ascending == true, midX = frame.maxX - 10
            let base = frame.midY + (up ? 3 : -3), tip = frame.midY + (up ? -3 : 3)
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: midX - 3.5, y: base))
            arrow.line(to: NSPoint(x: midX + 3.5, y: base))
            arrow.line(to: NSPoint(x: midX, y: tip))
            NSColor(srgbRed: 0.2, green: 0.36, blue: 0.56, alpha: 1).setFill()
            arrow.fill()
        }
    }

    override func highlight(_ flag: Bool, withFrame frame: NSRect, in view: NSView) { draw(withFrame: frame, in: view) }
}

@MainActor
private enum TypeIcons {
    private static var icons: [UTType: NSImage] = [:]
    static func icon(for type: UTType) -> NSImage {
        if let icon = icons[type] { return icon }
        let icon = NSWorkspace.shared.icon(for: type)
        icons[type] = icon
        return icon
    }
}

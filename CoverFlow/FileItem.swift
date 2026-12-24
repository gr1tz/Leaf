import Foundation
import UniformTypeIdentifiers

struct FileItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let type: UTType
    let kind: String
    let modified: Date
    let size: Int
    /// A plain folder, which opens inside the app. Packages count as files.
    let isFolder: Bool
    /// Set for songs and videos in the media library.
    var media: MediaInfo?

    var id: URL { url }
    var isAudio: Bool { type.conforms(to: .audio) }
    var isVideo: Bool { type.conforms(to: .movie) }
    var isPlayable: Bool { isAudio || isVideo }
    /// The song's name if it has one, otherwise the file's.
    var title: String {
        if let title = media?.title, !title.isEmpty { return title }
        return media == nil ? name : url.deletingPathExtension().lastPathComponent
    }

    /// Includes the date so that edited files get a fresh thumbnail.
    var cacheKey: String { "\(url.path)|\(modified.timeIntervalSinceReferenceDate)" }

    var sizeText: String { isFolder ? "--" : size.formatted(.byteCount(style: .file)) }
    var dateText: String { modified.formatted(date: .abbreviated, time: .shortened) }
}

struct FileSort: SortComparator, Hashable, Sendable {
    enum Field: String, CaseIterable, Identifiable, Sendable {
        case name = "Name", modified = "Date Modified", type = "Kind", size = "Size"
        case time = "Time", artist = "Artist", album = "Album", genre = "Genre"
        static let files: [Self] = [.name, .modified, .size, .type]
        static let media: [Self] = [.name, .time, .artist, .album, .genre]
        var id: Self { self }
        /// Newest and largest first are the useful defaults.
        var naturalOrder: SortOrder { self == .modified || self == .size ? .reverse : .forward }
    }

    var field: Field = .name
    var order: SortOrder = .forward

    func compare(_ a: FileItem, _ b: FileItem) -> ComparisonResult {
        let result: ComparisonResult = switch field {
        case .name: .orderedSame
        case .modified: Self.compare(a.modified, b.modified)
        case .type: a.kind.localizedStandardCompare(b.kind)
        case .size: Self.compare(a.size, b.size)
        case .time: Self.compare(a.media?.duration ?? 0, b.media?.duration ?? 0)
        case .artist: Self.compareTags(a, b, \.artist).then(Self.compareTags(a, b, \.album)).then(Self.compareTracks(a, b))
        case .album: Self.compareTags(a, b, \.album).then(Self.compareTracks(a, b))
        case .genre: Self.compareTags(a, b, \.genre).then(Self.compareTags(a, b, \.artist))
        }
        // Ties always read A to Z, whatever the direction of the main field.
        if result == .orderedSame, field != .name { return a.title.localizedStandardCompare(b.title) }
        let directed = field == .name ? a.title.localizedStandardCompare(b.title) : result
        guard order == .reverse else { return directed }
        return switch directed {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
    }

    private static func compareTracks(_ a: FileItem, _ b: FileItem) -> ComparisonResult {
        compare(a.media?.track ?? 0, b.media?.track ?? 0)
    }

    /// Untagged files go after tagged ones.
    private static func compareTags(_ a: FileItem, _ b: FileItem, _ tag: KeyPath<MediaInfo, String>) -> ComparisonResult {
        let x = a.media?[keyPath: tag] ?? "", y = b.media?[keyPath: tag] ?? ""
        if x.isEmpty != y.isEmpty { return x.isEmpty ? .orderedDescending : .orderedAscending }
        return x.localizedStandardCompare(y)
    }

    private static func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }
}

private extension ComparisonResult {
    func then(_ next: @autoclosure () -> ComparisonResult) -> ComparisonResult { self == .orderedSame ? next() : self }
}

enum FolderScanner {
    static let limit = 20_000

    /// Lists visible items. When recursive, only the files, since folders are already expanded.
    static func scan(_ folder: URL, recursive: Bool) throws -> (items: [FileItem], truncated: Bool) {
        // The enumerator swallows errors, so check up front that the folder can be read.
        guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileReadUnknown)
        }
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !recursive {
            _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            options.insert(.skipsSubdirectoryDescendants)
        }
        guard let files = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys), options: options
        ) else { throw CocoaError(.fileReadUnknown) }

        var items: [FileItem] = []
        for case let url as URL in files {
            try Task.checkCancellation()
            guard let item = item(at: url), !(recursive && item.isFolder) else { continue }
            if items.count == limit { return (items, true) }
            items.append(item)
        }
        return (items, false)
    }

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .contentTypeKey, .contentModificationDateKey,
        .fileSizeKey, .localizedNameKey,
    ]

    static func item(at url: URL) -> FileItem? {
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let type = values.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
        return FileItem(
            url: url,
            name: values.localizedName ?? url.lastPathComponent,
            type: type,
            kind: type.localizedDescription ?? url.pathExtension.uppercased(),
            modified: values.contentModificationDate ?? .distantPast,
            size: values.fileSize ?? 0,
            isFolder: values.isDirectory == true && values.isPackage != true
        )
    }
}

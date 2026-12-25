import CoreServices
import SwiftUI

/// The sidebar's media libraries and saved searches, answered by Spotlight.
enum SmartSearch: String, CaseIterable, Identifiable, Sendable {
    case today = "Today", yesterday = "Yesterday", pastWeek = "Past Week"
    case music = "Music", films = "Movies"
    case images = "All Images", movies = "All Movies", documents = "All Documents"

    var id: Self { self }
    static let libraries: [Self] = [.music, .films]
    static let saved: [Self] = [.today, .yesterday, .pastWeek, .images, .movies, .documents]
    /// Shown the iTunes way, with playback.
    var isLibrary: Bool { Self.libraries.contains(self) }

    var icon: Image {
        switch self {
        case .today, .yesterday, .pastWeek: Self.clock
        case .music: Image(systemName: "music.note")
        case .films: Image(systemName: "film")
        default: Self.ring
        }
    }

    private static let clock = glyph { context in
        context.stroke(Path(ellipseIn: CGRect(x: 1.8, y: 1.8, width: 9.4, height: 9.4)), with: .color(.black), lineWidth: 1.1)
        let hands = Path { $0.addLines([CGPoint(x: 6.4, y: 3.4), CGPoint(x: 6.4, y: 6.65), CGPoint(x: 9.1, y: 6.65)]) }
        context.stroke(hands, with: .color(.black), lineWidth: 1)
    }
    private static let ring = glyph { context in
        context.stroke(Path(ellipseIn: CGRect(x: 2.6, y: 2.6, width: 7.8, height: 7.8)), with: .color(.black), lineWidth: 2.7)
    }
    /// A 13-point sidebar symbol, tinted by the row.
    private static func glyph(_ draw: @escaping (inout GraphicsContext) -> Void) -> Image {
        Image(size: CGSize(width: 13, height: 13), renderer: draw).renderingMode(.template)
    }

    var tint: Color {
        switch self {
        case .today, .yesterday, .pastWeek: Color(red: 0.42, green: 0.455, blue: 0.5)
        case .music, .films: Color(red: 0.16, green: 0.42, blue: 0.75)
        default: Color(red: 0.5, green: 0.4, blue: 0.72)
        }
    }

    private var predicate: String {
        let used = "kMDItemLastUsedDate"
        return switch self {
        case .today: "\(used) >= $time.today"
        case .yesterday: "\(used) >= $time.yesterday && \(used) < $time.today"
        case .pastWeek: "\(used) >= $time.today(-7)"
        case .images: "kMDItemContentTypeTree == 'public.image'"
        case .music: "kMDItemContentTypeTree == 'public.audio'"
        case .movies, .films: "kMDItemContentTypeTree == 'public.movie'"
        case .documents: "kMDItemContentTypeTree == 'public.composite-content' || kMDItemContentTypeTree == 'public.text'"
        }
    }

    /// Blocks until Spotlight answers; call off the main thread.
    func run() throws -> (items: [FileItem], truncated: Bool) {
        guard let query = MDQueryCreate(nil, predicate as CFString, nil, nil) else { throw CocoaError(.featureUnsupported) }
        MDQuerySetSearchScope(query, [kMDQueryScopeHome] as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { throw CocoaError(.featureUnsupported) }

        let library = URL.homeDirectory.path + "/Library/"
        var items: [FileItem] = []
        for index in 0..<MDQueryGetResultCount(query) {
            try Task.checkCancellation()
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let entry = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(entry, kMDItemPath) as? String,
                  !path.hasPrefix(library), !path.contains("/."), !path.contains("/node_modules/"),
                  var item = FolderScanner.item(at: URL(filePath: path)), !item.isFolder else { continue }
            // Spotlight takes TypeScript sources for MPEG transport streams.
            if ["ts", "mts", "cts"].contains(item.url.pathExtension.lowercased()), item.size < 1 << 20 { continue }
            if isLibrary { item.media = MediaInfo(entry) }
            if items.count == FolderScanner.limit { return (items, true) }
            items.append(item)
        }
        return (items, false)
    }
}

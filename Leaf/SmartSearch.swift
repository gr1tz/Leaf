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
        default: Self.smartFolder
        }
    }

    /// A white clock face in a ring that darkens toward the bottom.
    private static let clock = drawing { context in
        let face = Path(ellipseIn: CGRect(x: 1.4, y: 1.4, width: 13.2, height: 13.2))
        context.fill(face, with: .color(.white))
        context.stroke(face, with: vertical(Color(white: 0.68), Color(white: 0.4), from: 1, to: 15), lineWidth: 1.15)
        let hands = Path { $0.addLines([CGPoint(x: 7.5, y: 3), CGPoint(x: 7.5, y: 8.4), CGPoint(x: 11.8, y: 8.4)]) }
        context.stroke(hands, with: .color(Color(white: 0.45)), lineWidth: 1)
    }

    /// The lavender smart folder with a gear on its front.
    private static let smartFolder = drawing { context in
        let edge = Color(red: 0.49, green: 0.45, blue: 0.64)
        let folder = Path {
            $0.addLines([(0.5, 14.9), (0.5, 3.4), (1.4, 3.4), (1.4, 1.9), (2, 1.4), (5.9, 1.4), (6.5, 1.9), (6.9, 3.4), (15.5, 3.4), (15.5, 14.9)]
                .map { CGPoint(x: $0.0, y: $0.1) })
            $0.closeSubpath()
        }
        context.fill(folder, with: vertical(Color(red: 0.88, green: 0.85, blue: 0.97), Color(red: 0.66, green: 0.61, blue: 0.85), from: 3, to: 15))
        context.stroke(folder, with: vertical(edge.opacity(0.85), edge, from: 1, to: 15), lineWidth: 1)
        var gear = Path(ellipseIn: CGRect(x: 5.1, y: 6.2, width: 5.8, height: 5.8))
        gear.addEllipse(in: CGRect(x: 7, y: 8.1, width: 2, height: 2))
        let ink = GraphicsContext.Shading.color(Color(red: 0.53, green: 0.47, blue: 0.73))
        context.fill(gear, with: ink, style: FillStyle(eoFill: true))
        for tooth in 0..<8 {
            let angle = Double(tooth) * .pi / 4
            let line = Path {
                $0.move(to: CGPoint(x: 8 + 2.6 * cos(angle), y: 9.1 + 2.6 * sin(angle)))
                $0.addLine(to: CGPoint(x: 8 + 4 * cos(angle), y: 9.1 + 4 * sin(angle)))
            }
            context.stroke(line, with: ink, lineWidth: 1.4)
        }
    }

    private static func vertical(_ top: Color, _ bottom: Color, from: CGFloat, to: CGFloat) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: [top, bottom]), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to))
    }
    /// A full-color, 16-point sidebar icon.
    private static func drawing(_ draw: @escaping (inout GraphicsContext) -> Void) -> Image {
        Image(size: CGSize(width: 16, height: 16), renderer: draw).renderingMode(.original)
    }

    /// Colors the single-color symbols; the drawn icons bring their own.
    var tint: Color? { isLibrary ? Color(red: 0.16, green: 0.42, blue: 0.75) : nil }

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

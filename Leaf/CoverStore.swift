import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing

/// A cover and its floor reflection, rendered into one bitmap.
///
/// Baking the reflection means a cover is a single textured layer on screen: no live masks or
/// offscreen passes, which is what keeps every frame cheap.
final class Cover: Sendable {
    /// Transparent border, in pixels, so rotated edges are antialiased.
    static let padding = 2
    /// Reflection height relative to the cover's longer side.
    static let reflection = 0.32

    let image: CGImage
    /// Size of the artwork alone, in pixels.
    let artSize: CGSize

    /// `colorSpace` must be an RGB space.
    init?(_ source: CGImage, colorSpace: CGColorSpace) {
        let width = source.width, height = source.height
        guard width > 0, height > 0 else { return nil }
        let pad = Self.padding
        let mirror = min(height, Int(Double(max(width, height)) * Self.reflection))
        guard let context = CGContext(
            data: nil, width: width + 2 * pad, height: height + mirror + 2 * pad,
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        let floor = CGFloat(pad + mirror) // y axis points up
        context.draw(source, in: CGRect(x: pad, y: pad + mirror, width: width, height: height))

        context.saveGState()
        context.clip(to: CGRect(x: pad, y: pad, width: width, height: mirror))
        context.saveGState()
        context.translateBy(x: 0, y: floor)
        context.scaleBy(x: 1, y: -1)
        context.draw(source, in: CGRect(x: pad, y: 0, width: width, height: height))
        context.restoreGState()
        // Fade to the stage's black instead of to transparent, so near covers still hide far ones.
        context.setBlendMode(.sourceAtop)
        let fade = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [CGColor(gray: 0, alpha: 0.6), CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(
            fade, start: CGPoint(x: 0, y: floor), end: CGPoint(x: 0, y: pad), options: [])
        context.restoreGState()

        guard let image = context.makeImage() else { return nil }
        self.image = image
        artSize = CGSize(width: width, height: height)
    }

    var cost: Int { image.bytesPerRow * image.height }

    /// Neutral card shown until the real artwork arrives.
    static let placeholder: Cover = {
        let side = 480
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [CGColor(gray: 0.12, alpha: 1), CGColor(gray: 0.24, alpha: 1)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [])
        return Cover(context.makeImage()!, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
    }()
}

/// Loads covers off the main thread and keeps recent ones in memory.
@MainActor
final class CoverStore {
    private let cache = NSCache<NSString, Cover>()

    /// The display's colour space. Covers are baked in it, off the main thread; otherwise SwiftUI
    /// converts each one as it appears and the main thread waits, dropping frames. Covers cached
    /// before a move to another display still show correct colours.
    var colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    private let thumbnails = NSCache<NSString, CGImage>()

    init() {
        cache.totalCostLimit = 192 << 20
        thumbnails.totalCostLimit = 64 << 20
    }

    func cachedThumbnail(_ item: FileItem) -> CGImage? { thumbnails.object(forKey: item.cacheKey as NSString) }

    /// A small picture for the icon and column views.
    func thumbnail(for item: FileItem) async -> CGImage? {
        if let hit = cachedThumbnail(item) { return hit }
        try? await Task.sleep(for: .milliseconds(40))
        guard !Task.isCancelled, let image = await CoverLoader.image(for: item, maxPixels: 384) else { return nil }
        thumbnails.setObject(image, forKey: item.cacheKey as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    func cached(_ item: FileItem) -> Cover? { cache.object(forKey: item.cacheKey as NSString) }

    /// Cancelling the calling task (the cover left the screen) abandons the work.
    func cover(for item: FileItem) async -> Cover? {
        if let hit = cached(item) { return hit }
        // Covers that merely fly past never start loading.
        try? await Task.sleep(for: .milliseconds(40))
        guard !Task.isCancelled else { return nil }
        guard let cover = await CoverLoader.load(item, colorSpace: colorSpace) else { return nil }
        cache.setObject(cover, forKey: item.cacheKey as NSString, cost: cover.cost)
        return cover
    }
}

private enum CoverLoader {
    @concurrent static func load(_ item: FileItem, colorSpace: CGColorSpace) async -> Cover? {
        await image(for: item, maxPixels: 1024).flatMap { Cover($0, colorSpace: colorSpace) }
    }

    @concurrent static func image(for item: FileItem, maxPixels: Int) async -> CGImage? {
        if item.isAudio, let art = await Artwork.data(for: item.url), let image = decode(art, maxPixels) { return image }
        for kind in [QLThumbnailGenerator.Request.RepresentationTypes.thumbnail, .icon] {
            if Task.isCancelled { return nil }
            if let image = await quickLook(item.url, kind, maxPixels) { return image }
        }
        return nil
    }

    private static func quickLook(_ url: URL, _ kind: QLThumbnailGenerator.Request.RepresentationTypes, _ maxPixels: Int) async -> CGImage? {
        let side = CGFloat(maxPixels) / 2
        // Only `cancel` is called from another thread, which the generator supports.
        nonisolated(unsafe) let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: kind)
        return await withTaskCancellationHandler {
            try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(request)
        }
    }

    private static func decode(_ data: Data, _ maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }
}

/// Artwork embedded in audio files.
enum Artwork {
    static func data(for url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        if let metadata = try? await asset.load(.commonMetadata) {
            for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork) {
                if let data = try? await item.load(.dataValue) { return data }
            }
        }
        // AVFoundation reads FLAC tags but not its picture blocks.
        return url.pathExtension.lowercased() == "flac" ? flacPicture(in: url) : nil
    }

    /// Finds the front cover, or failing that the first picture, in a FLAC file's metadata blocks.
    static func flacPicture(in url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func read(_ count: Int) -> [UInt8]? {
            guard let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return [UInt8](data)
        }
        guard read(4) == Array("fLaC".utf8) else { return nil }

        var fallback: Data?
        while let header = read(4) {
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            if header[0] & 0x7F == 6 {
                guard let block = read(length) else { break }
                if let picture = parsePicture(block) {
                    if picture.isFrontCover { return picture.data }
                    fallback = fallback ?? picture.data
                }
            } else {
                guard let offset = try? file.offset(),
                      (try? file.seek(toOffset: offset + UInt64(length))) != nil else { break }
            }
            if header[0] & 0x80 != 0 { break } // last metadata block
        }
        return fallback
    }

    private static func parsePicture(_ block: [UInt8]) -> (isFrontCover: Bool, data: Data)? {
        var cursor = 0
        func integer() -> Int? {
            guard cursor + 4 <= block.count else { return nil }
            defer { cursor += 4 }
            return block[cursor..<cursor + 4].reduce(0) { $0 << 8 | Int($1) }
        }
        guard let type = integer(), let mimeLength = integer() else { return nil }
        cursor += mimeLength
        guard let descriptionLength = integer() else { return nil }
        cursor += descriptionLength + 16 // width, height, depth, colour count
        guard let length = integer(), length > 0, cursor + length <= block.count else { return nil }
        return (type == 3, Data(block[cursor..<cursor + length]))
    }
}

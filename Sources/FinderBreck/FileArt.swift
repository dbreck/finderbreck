import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers
import FinderBreckCore

enum FileFacts {
    static let rasterExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "heif", "tiff", "tif", "bmp", "ico", "icns", "jxl"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    static let convertibleVideoExtensions: Set<String> = VideoConversion.supportedExtensions
    static let documentExtensions: Set<String> = ["svg", "pdf", "psd", "ai", "eps", "webm", "ttf", "otf", "ttc", "woff", "woff2", "key", "pages", "numbers", "docx", "pptx", "xlsx"]
    static let imageExtensions = rasterExtensions.union(["svg"])

    /// Online-only Dropbox, Drive and iCloud files. Reading one downloads it, which a preview must never do.
    static func isOnlineOnly(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }

    /// A folder or package that brings its own icon, which tinting must not replace.
    static func hasCustomIcon(_ url: URL) -> Bool {
        let path = url.path
        // macOS folder customization, then the classic custom-icon bit.
        if getxattr(path, "com.apple.icon.folder#S", nil, 0, 0, 0) > 0 { return true }
        var info = [UInt8](repeating: 0, count: 32)
        if getxattr(path, "com.apple.FinderInfo", &info, 32, 0, 0) >= 10, info[8] & 0x04 != 0 { return true }
        if access(path + "/Icon\r", F_OK) == 0 { return true }
        if let values = try? url.resourceValues(forKeys: [.isPackageKey, .isVolumeKey]), values.isPackage == true || values.isVolume == true { return true }
        return systemFolders.contains(url.standardizedFileURL.path)
    }
    private static let systemFolders: Set<String> = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return Set(["/", "/Applications", "/System", "/Library", "/Users", home]
            + ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music", "Public"].map { home + "/" + $0 })
    }()

    /// Pixel size of a picture or video, upright. Reads headers only.
    static func pixelSize(of url: URL) async -> CGSize? {
        let ext = url.pathExtension.lowercased()
        guard !isOnlineOnly(url) else { return nil }
        if ext == "svg" { return (try? String(contentsOf: url, encoding: .utf8)).flatMap(svgSize) }
        if rasterExtensions.contains(ext) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int else { return nil }
            let sideways = (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            return sideways ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        }
        if videoExtensions.contains(ext), let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
           let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) {
            let upright = size.applying(transform)
            return CGSize(width: abs(upright.width), height: abs(upright.height))
        }
        return nil
    }

    /// `width` and `height` when they are plain lengths, otherwise the `viewBox`.
    static func svgSize(_ svg: String) -> CGSize? {
        guard let open = svg.range(of: "<svg", options: .caseInsensitive), let close = svg[open.upperBound...].firstIndex(of: ">") else { return nil }
        let tag = String(svg[open.upperBound..<close])
        func attribute(_ name: String) -> String? {
            guard let match = tag.range(of: "(?<![\\w-])\(name)\\s*=\\s*[\"'][^\"']*[\"']", options: [.regularExpression, .caseInsensitive]) else { return nil }
            return tag[match].split(whereSeparator: { $0 == "\"" || $0 == "'" }).dropFirst().first.map(String.init)
        }
        func length(_ name: String) -> Double? {
            guard let raw = attribute(name)?.trimmingCharacters(in: .whitespaces) else { return nil }
            return Double(raw.hasSuffix("px") ? String(raw.dropLast(2)) : raw)
        }
        if let width = length("width"), let height = length("height"), width > 0, height > 0 { return CGSize(width: width, height: height) }
        let box = (attribute("viewBox") ?? "").split(whereSeparator: { $0 == "," || $0.isWhitespace }).compactMap { Double($0) }
        return box.count == 4 && box[2] > 0 && box[3] > 0 ? CGSize(width: box[2], height: box[3]) : nil
    }
}

struct Thumbnail: @unchecked Sendable {
    /// What transparent artwork needs behind it to stay visible: a black logo disappears on a dark window.
    enum Tone { case opaque, light, dark, mixed }
    let image: NSImage
    let tone: Tone
    @MainActor func backing(darkWindow: Bool) -> NSColor? {
        switch tone {
        case .dark where darkWindow: return NSColor(white: 0.93, alpha: 1)
        case .light where !darkWindow: return NSColor(white: 0.28, alpha: 1)
        default: return nil
        }
    }
}

/// Icons, thumbnails and picture sizes for file views. Icons are immediate. The rest arrives when it is ready.
@MainActor final class FileArt {
    static let shared = FileArt()

    // MARK: Icons

    private let icons = NSCache<NSString, NSImage>()

    /// Ordinary files and folders never touch the disk here, so scrolling doesn't wait on a slow drive.
    func icon(for item: BrowserItem) -> NSImage {
        if item.brokenLink { return cached("broken") { NSWorkspace.shared.icon(for: .symbolicLink) } }
        if item.browsable && !item.customIcon { return AppTheme.shared.folderIcon }
        if !item.directory, !item.ext.isEmpty, let type = UTType(filenameExtension: item.ext) {
            return cached("." + item.ext) { NSWorkspace.shared.icon(for: type) }
        }
        return cached(item.url.path + "|\(item.modified.timeIntervalSince1970)") { NSWorkspace.shared.icon(forFile: item.url.path) }
    }
    private func cached(_ key: String, _ make: () -> NSImage) -> NSImage {
        if let known = icons.object(forKey: key as NSString) { return known }
        let image = make()
        icons.setObject(image, forKey: key as NSString)
        return image
    }

    // MARK: Thumbnails

    /// Work for one cell. Cancel it when the cell moves on, so fast scrolling doesn't build a backlog.
    @MainActor final class Request {
        fileprivate var task: Task<Void, Never>?
        func cancel() { task?.cancel() }
    }
    private final class Box { let value: Thumbnail?; init(_ value: Thumbnail?) { self.value = value } }
    private let thumbnails: NSCache<NSString, Box> = { let cache = NSCache<NSString, Box>(); cache.totalCostLimit = 192 * 1024 * 1024; return cache }()
    private let gate = Gate(limit: max(3, ProcessInfo.processInfo.activeProcessorCount / 3))

    static func hasThumbnail(_ item: BrowserItem) -> Bool {
        !item.directory && !item.brokenLink && item.size > 0
            && (FileFacts.rasterExtensions.contains(item.ext) || FileFacts.videoExtensions.contains(item.ext) || FileFacts.documentExtensions.contains(item.ext))
    }
    /// Steps, so dragging the size slider reuses what is already there.
    private static func pixels(_ points: CGFloat, scale: CGFloat) -> Int { [64, 128, 256, 512, 1024].first { CGFloat($0) >= points * scale } ?? 1024 }

    /// Returns a cached thumbnail, or nil after starting one that arrives through `ready`.
    func thumbnail(for item: BrowserItem, points: CGFloat, scale: CGFloat, request: inout Request?, ready: @escaping @MainActor (Thumbnail) -> Void) -> Thumbnail? {
        request?.cancel(); request = nil
        guard Self.hasThumbnail(item) else { return nil }
        let pixels = Self.pixels(points, scale: scale)
        let base = "\(item.url.path)|\(item.modified.timeIntervalSince1970)|\(item.size)|", key = (base + String(pixels)) as NSString
        if let known = thumbnails.object(forKey: key) { return known.value }
        let next = Request(), url = item.url, gate = gate
        next.task = Task {
            guard await gate.enter() else { return }
            let made = Task.isCancelled ? nil : await Self.make(url, pixels: pixels)
            await gate.leave()
            guard !Task.isCancelled else { return }
            thumbnails.setObject(Box(made), forKey: key, cost: made == nil ? 64 : pixels * pixels * 4)
            if let made { ready(made) }
        }
        request = next
        // A smaller version already in memory beats a generic icon while the right size loads.
        for smaller in [512, 256, 128, 64] where smaller < pixels {
            if let known = thumbnails.object(forKey: (base + String(smaller)) as NSString)?.value { return known }
        }
        return nil
    }

    nonisolated static func make(_ url: URL, pixels: Int) async -> Thumbnail? {
        let link = DirectoryListing.linkTarget(of: url) ?? url
        guard !FileFacts.isOnlineOnly(link) else { return nil }
        if FileFacts.rasterExtensions.contains(link.pathExtension.lowercased()),
           let source = CGImageSourceCreateWithURL(link as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceShouldCacheImmediately: true
           ] as [CFString: Any] as CFDictionary) { return wrap(image) }
        let request = QLThumbnailGenerator.Request(fileAt: link, size: CGSize(width: pixels, height: pixels), scale: 1, representationTypes: .thumbnail)
        guard let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage else { return nil }
        return wrap(image)
    }
    nonisolated private static func wrap(_ image: CGImage) -> Thumbnail {
        Thumbnail(image: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)), tone: tone(of: image))
    }
    /// Averages a tiny copy: is there transparency, and is what's drawn mostly dark or mostly light?
    nonisolated static func tone(of image: CGImage) -> Thumbnail.Tone {
        switch image.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: return .opaque; default: break }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .opaque }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        var alpha = 0.0, luma = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            alpha += Double(pixels[index + 3])
            luma += 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1]) + 0.0722 * Double(pixels[index + 2])
        }
        guard alpha > 0, alpha < Double(side * side) * 255 * 0.97 else { return .opaque }
        let average = luma / alpha
        return average < 0.32 ? .dark : average > 0.78 ? .light : .mixed
    }

    // MARK: On-demand column metadata

    private let sizes = NSCache<NSString, NSString>()
    private let columnValues = NSCache<NSString, NSString>()

    /// "1920 × 1080", or nil while it loads. Empty when the file has no pixel size.
    func dimensions(of item: BrowserItem, request: inout Request?, ready: @escaping @MainActor (String) -> Void) -> String? {
        request?.cancel(); request = nil
        guard !item.directory, !item.brokenLink, FileFacts.imageExtensions.contains(item.ext) || FileFacts.videoExtensions.contains(item.ext) else { return "" }
        let key = "\(item.url.path)|\(item.modified.timeIntervalSince1970)|\(item.size)" as NSString
        if let known = sizes.object(forKey: key) { return known as String }
        let next = Request(), url = item.url, gate = gate
        next.task = Task {
            guard await gate.enter() else { return }
            let size = Task.isCancelled ? nil : await Task.detached(priority: .utility) { await FileFacts.pixelSize(of: url) }.value
            await gate.leave()
            guard !Task.isCancelled else { return }
            let label = size.map { "\(Int($0.width.rounded())) × \(Int($0.height.rounded()))" } ?? ""
            sizes.setObject(label as NSString, forKey: key)
            ready(label)
        }
        request = next
        return nil
    }

    /// Loads expensive column metadata off the main thread, caching per `(column, path, mtime, size)`.
    func columnValue(for column: ListColumnID, of item: BrowserItem, request: inout Request?, ready: @escaping @MainActor (String) -> Void) -> String? {
        if column == .dimensions { return dimensions(of: item, request: &request, ready: ready) }
        request?.cancel(); request = nil
        let key = "\(column.rawValue)|\(item.url.path)|\(item.modified.timeIntervalSince1970)|\(item.size)" as NSString
        if let known = columnValues.object(forKey: key) { return known as String }
        let next = Request(), gate = gate
        next.task = Task {
            guard await gate.enter() else { return }
            let computed: String = Task.isCancelled ? "" : await Task.detached(priority: .utility) {
                switch column {
                case .application: return BrowserItemMetadata.defaultApplication(for: item)
                case .comments: return BrowserItemMetadata.finderComment(for: item)
                case .rating: return BrowserItemMetadata.ratingLabel(for: item)
                case .version: return BrowserItemMetadata.versionString(for: item)
                case .info:
                    let quick = BrowserItemMetadata.infoSummary(for: item)
                    if !quick.isEmpty { return quick }
                    if !item.directory, !item.brokenLink, FileFacts.videoExtensions.contains(item.ext) || item.ext == "svg",
                       let size = await FileFacts.pixelSize(of: item.url) {
                        return "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
                    }
                    return ""
                default: return ""
                }
            }.value
            await gate.leave()
            guard !Task.isCancelled else { return }
            columnValues.setObject(computed as NSString, forKey: key)
            ready(computed)
        }
        request = next
        return nil
    }

    /// Lets a few requests run at once, newest first: those are the rows on screen now.
    private actor Gate {
        private var free: Int
        private var waiting: [(id: Int, resume: CheckedContinuation<Bool, Never>)] = []
        private var last = 0
        init(limit: Int) { free = limit }
        /// False when the caller was cancelled while it waited.
        func enter() async -> Bool {
            if Task.isCancelled { return false }
            if free > 0 { free -= 1; return true }
            last += 1
            let id = last
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if Task.isCancelled { continuation.resume(returning: false) } else { waiting.append((id, continuation)) }
                }
            } onCancel: { Task { await self.drop(id) } }
        }
        private func drop(_ id: Int) {
            guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
            waiting.remove(at: index).resume.resume(returning: false)
        }
        func leave() {
            if let next = waiting.popLast() { next.resume.resume(returning: true) } else { free += 1 }
        }
    }
}

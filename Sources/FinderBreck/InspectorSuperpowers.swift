import SwiftUI
import AppKit
import AVFoundation
import QuickLookThumbnailing
import ImageIO
import CoreText
import FinderBreckCore

struct MediaInfo: Sendable {
    let pixelWidth: Int?
    let pixelHeight: Int?
    let colorSpace: String?
    let dpi: Int?
    let hasAlpha: Bool
    let paletteHex: [String]
    let isSVG: Bool
    let isFont: Bool
    let fontFamily: String?
    let fontPostScript: String?
    let codePreview: String?
    let codeLineCount: Int?
    var isVideo: Bool = false
    var durationSeconds: Double? = nil

    var aspectRatioLabel: String? {
        guard let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 else { return nil }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let d = gcd(w, h)
        let rw = w / d, rh = h / d
        if rw <= 32 && rh <= 32 { return "\(rw):\(rh)" }
        return String(format: "%.2f:1", Double(w) / Double(h))
    }

    var durationLabel: String? {
        guard let seconds = durationSeconds, seconds.isFinite, seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

enum MediaInspectorAnalyzer {
    private static let rasterExt: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "tiff", "tif", "bmp", "ico"]
    private static let fontExt: Set<String> = ["ttf", "otf", "ttc"]
    private static let codeExt: Set<String> = ["swift", "ts", "tsx", "js", "jsx", "mjs", "php", "css", "scss", "sass", "html", "htm", "json", "md", "markdown", "yaml", "yml", "xml", "sh", "zsh", "py", "sql", "txt", "env", "toml"]

    static func analyze(_ url: URL, isDirectory: Bool) -> MediaInfo? {
        guard !isDirectory else { return nil }
        let ext = url.pathExtension.lowercased()

        if ext == "svg" {
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let dims = parseSVGDimensions(text)
            let hexes = extractSVGColors(text)
            return MediaInfo(
                pixelWidth: dims?.0, pixelHeight: dims?.1, colorSpace: "Vector (SVG)", dpi: nil, hasAlpha: true,
                paletteHex: hexes, isSVG: true, isFont: false, fontFamily: nil, fontPostScript: nil,
                codePreview: String(text.prefix(6000)), codeLineCount: text.components(separatedBy: .newlines).count
            )
        }

        if rasterExt.contains(ext) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
            let w = props[kCGImagePropertyPixelWidth] as? Int
            let h = props[kCGImagePropertyPixelHeight] as? Int
            let dpi = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue
            let colorModel = props[kCGImagePropertyColorModel] as? String
            let profile = props[kCGImagePropertyProfileName] as? String
            let alpha = (props[kCGImagePropertyHasAlpha] as? Bool) ?? false
            let palette = extractDominantHexColors(source: source)
            return MediaInfo(
                pixelWidth: w, pixelHeight: h, colorSpace: profile ?? colorModel, dpi: dpi, hasAlpha: alpha,
                paletteHex: palette, isSVG: false, isFont: false, fontFamily: nil, fontPostScript: nil,
                codePreview: nil, codeLineCount: nil
            )
        }

        if FileFacts.convertibleVideoExtensions.contains(ext) && !FileFacts.isOnlineOnly(url) {
            let asset = AVURLAsset(url: url)
            let videoTrack = asset.tracks(withMediaType: .video).first
            let upright = videoTrack.map { $0.naturalSize.applying($0.preferredTransform) }
            let w = upright.map { Int(abs($0.width).rounded()) }.flatMap { $0 > 0 ? $0 : nil }
            let h = upright.map { Int(abs($0.height).rounded()) }.flatMap { $0 > 0 ? $0 : nil }
            let duration = CMTimeGetSeconds(asset.duration)
            return MediaInfo(
                pixelWidth: w, pixelHeight: h, colorSpace: nil, dpi: nil, hasAlpha: false,
                paletteHex: [], isSVG: false, isFont: false, fontFamily: nil, fontPostScript: nil,
                codePreview: nil, codeLineCount: nil, isVideo: true,
                durationSeconds: duration.isFinite && duration > 0 ? duration : nil
            )
        }

        if fontExt.contains(ext) {
            if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
               let first = descriptors.first {
                let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String
                let psName = CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String
                return MediaInfo(
                    pixelWidth: nil, pixelHeight: nil, colorSpace: nil, dpi: nil, hasAlpha: false,
                    paletteHex: [], isSVG: false, isFont: true, fontFamily: family, fontPostScript: psName,
                    codePreview: nil, codeLineCount: nil
                )
            }
        }

        if codeExt.contains(ext) {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int, size <= 512 * 1024,
                  let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { return nil }
            let lines = text.components(separatedBy: .newlines)
            let preview = lines.prefix(60).joined(separator: "\n")
            return MediaInfo(
                pixelWidth: nil, pixelHeight: nil, colorSpace: nil, dpi: nil, hasAlpha: false,
                paletteHex: [], isSVG: false, isFont: false, fontFamily: nil, fontPostScript: nil,
                codePreview: String(preview.prefix(4000)), codeLineCount: lines.count
            )
        }

        return nil
    }

    private static func extractDominantHexColors(source: CGImageSource) -> [String] {
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 48,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else { return [] }
        let width = cg.width, height = cg.height
        guard width > 0, height > 0 else { return [] }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var buckets: [Int: (r: Int, g: Int, b: Int, count: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = pixels[i + 3]
            if a < 128 { continue }
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            if var existing = buckets[key] {
                existing.r += r; existing.g += g; existing.b += b; existing.count += 1
                buckets[key] = existing
            } else {
                buckets[key] = (r, g, b, 1)
            }
        }

        let sorted = buckets.values.sorted { $0.count > $1.count }
        var chosen: [(Int, Int, Int)] = []
        for entry in sorted {
            let r = entry.r / entry.count, g = entry.g / entry.count, b = entry.b / entry.count
            let tooClose = chosen.contains { abs($0.0 - r) + abs($0.1 - g) + abs($0.2 - b) < 55 }
            if !tooClose {
                chosen.append((r, g, b))
                if chosen.count >= 6 { break }
            }
        }
        return chosen.map { String(format: "#%02X%02X%02X", $0.0, $0.1, $0.2) }
    }

    private static func parseSVGDimensions(_ svg: String) -> (Int, Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"viewBox=["'][\d.\-]+\s+[\d.\-]+\s+([\d.]+)\s+([\d.]+)["']"#),
              let match = regex.firstMatch(in: svg, range: NSRange(svg.startIndex..., in: svg)),
              let r1 = Range(match.range(at: 1), in: svg),
              let r2 = Range(match.range(at: 2), in: svg),
              let w = Double(svg[r1]), let h = Double(svg[r2]) else { return nil }
        return (Int(w.rounded()), Int(h.rounded()))
    }

    private static func extractSVGColors(_ svg: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"#[0-9A-Fa-f]{6}\b"#) else { return [] }
        let matches = regex.matches(in: svg, range: NSRange(svg.startIndex..., in: svg))
        var seen = Set<String>(), out: [String] = []
        for m in matches {
            if let r = Range(m.range, in: svg) {
                let hex = String(svg[r]).uppercased()
                if seen.insert(hex).inserted {
                    out.append(hex)
                    if out.count >= 6 { break }
                }
            }
        }
        return out
    }
}

struct InspectorView: View {
    let item: BrowserItem?
    let folderRevision: Int
    var onEditTags: ((URL) -> Void)?
    var onEditText: ((URL) -> Void)?
    var onConvertImage: ((URL) -> Void)?
    var onConvertVideo: ((URL) -> Void)?
    var onCopyPath: ((URL, PathCopyFormat) -> Void)?

    @State private var metadata: FileMetadata?
    @State private var media: MediaInfo?
    @State private var thumbnail: NSImage?
    @State private var loadedURL: URL?
    @State private var tagLabels = [String]()
    @State private var metadataError: String?
    @State private var copiedHex: String?
    @State private var refresh = 0

    private static let fastImageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "tiff", "tif", "bmp", "ico"]

    private static func generateThumbnail(for url: URL, isDirectory: Bool) async -> NSImage? {
        if isDirectory { return nil }
        let ext = url.pathExtension.lowercased()
        if fastImageExtensions.contains(ext) {
            let cg: CGImage? = await Task.detached(priority: .utility) {
                guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 640
                ]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            }.value
            if let cg {
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 480, height: 320),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.nsImage)
            }
        }
    }

    private var metadataKey: String {
        "\(item?.url.path ?? "")|\(item?.modified.timeIntervalSince1970 ?? 0)|\(item?.size ?? 0)|\(refresh)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Inspector", systemImage: "info.circle").font(.ui(13, weight: .semibold))
                    Spacer()
                    if item != nil {
                        Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Refresh Info")
                    }
                }

                if let item {
                    previewArea(for: item)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.ui(14, weight: .semibold)).textSelection(.enabled)
                        HStack(spacing: 6) {
                            TagDotsView(colors: item.tagColors, dotSize: 8)
                            if !tagLabels.isEmpty {
                                Text(tagLabels.joined(separator: ", ")).font(.ui(11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let onEditTags {
                                Button("Tags…") { onEditTags(item.url) }.controlSize(.mini)
                            }
                        }
                    }

                    // Design & Dev Superpowers Card
                    if let media {
                        mediaSuperpowersCard(media, url: item.url)
                    }

                    Divider()

                    // Core info
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("Kind", value: item.kind)
                        LabeledContent("Size", value: item.sizeLabel)
                        LabeledContent("Modified", value: item.modified.formatted(date: .abbreviated, time: .shortened))
                        if let metadata {
                            LabeledContent("Created", value: metadata.created.formatted(date: .abbreviated, time: .shortened))
                            LabeledContent("Allocated", value: ByteCountFormatter.string(fromByteCount: metadata.allocatedBytes, countStyle: .file))
                            LabeledContent("Permissions", value: metadata.octalPermissions + " · " + metadata.permissionSummary)
                        }
                    }

                    // Quick Copy Path pills
                    if let onCopyPath {
                        HStack(spacing: 6) {
                            Button("Copy Path") { onCopyPath(item.url, .posix) }.controlSize(.small)
                            Button("Terminal") { onCopyPath(item.url, .terminal) }.controlSize(.small)
                            Button("~/") { onCopyPath(item.url, .tilde) }.controlSize(.small)
                            Button("Relative") { onCopyPath(item.url, .relative) }.controlSize(.small)
                        }
                    }

                    if let metadata {
                        DisclosureGroup("Technical Details") {
                            VStack(alignment: .leading, spacing: 4) {
                                LabeledContent("Accessed", value: metadata.accessed.formatted(date: .abbreviated, time: .shortened))
                                LabeledContent("Meta changed", value: metadata.metadataChanged.formatted(date: .abbreviated, time: .shortened))
                                LabeledContent("Owner / Group", value: "\(metadata.ownerID) : \(metadata.groupID)")
                                LabeledContent("Hard links", value: String(metadata.linkCount))
                                LabeledContent("Inode", value: String(metadata.inode))
                                LabeledContent("Flags", value: String(format: "0x%08x", metadata.flags))
                                if let target = metadata.linkTarget {
                                    Text("Link target: " + target).textSelection(.enabled).foregroundStyle(.secondary)
                                }
                            }.padding(.top, 4)
                        }
                        DisclosureGroup("Extended Attributes (\(metadata.extendedAttributes.count))") {
                            ForEach(metadata.extendedAttributes, id: \.name) { attribute in
                                VStack(alignment: .leading) {
                                    Text(attribute.name).textSelection(.enabled)
                                    Text("\(attribute.bytes) bytes").foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
                            }
                            if metadata.extendedAttributes.isEmpty { Text("None").foregroundStyle(.secondary) }
                        }
                        DisclosureGroup("Access Control List") {
                            Text(metadata.accessControlList ?? "No ACL available")
                                .font(.ui(10, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        ForEach(metadata.detailWarnings, id: \.self) { Text($0).foregroundStyle(.orange) }
                    }
                    if let metadataError { Text(metadataError).foregroundStyle(.red) }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("LOCATION").font(.ui(10, weight: .semibold)).foregroundStyle(.secondary)
                        Text(item.url.path).font(.ui(11)).textSelection(.enabled).foregroundStyle(.secondary)
                        HStack {
                            Button("Reveal in Finder") { DefaultFileBrowserManager.revealInAppleFinder([item.url]) }.controlSize(.small)
                            ShareLink(item: item.url) { Label("Share", systemImage: "square.and.arrow.up") }.controlSize(.small)
                        }
                    }
                } else {
                    ContentUnavailableView("Select a file", systemImage: "doc.text.magnifyingglass", description: Text("Preview, palette swatches, code, and metadata appear here."))
                }
                Spacer()
            }
            .font(.ui(11))
            .padding(14)
        }
        .frame(maxHeight: .infinity)
        .background(.background)
        .clipped()
        .task(id: metadataKey) {
            guard let current = item else {
                metadata = nil
                media = nil
                thumbnail = nil
                loadedURL = nil
                metadataError = nil
                tagLabels = []
                copiedHex = nil
                return
            }
            let url = current.url, isDir = current.directory
            // Keep existing metadata/preview in place during the brief off-main-thread load
            // so switching files performs one atomic swap with zero flicker or layout jump.
            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }
            async let labelsTask = Task.detached { (try? FileTags.labels(url)) ?? [] }.value
            async let metaTask = Task.detached { Result { try FileMetadata(url: url) } }.value
            async let mediaTask = Task.detached(priority: .utility) { MediaInspectorAnalyzer.analyze(url, isDirectory: isDir) }.value
            async let thumbTask = Self.generateThumbnail(for: url, isDirectory: isDir)

            let (labels, metaResult, mediaValue, thumbImage) = await (labelsTask, metaTask, mediaTask, thumbTask)
            guard !Task.isCancelled else { return }
            if loadedURL != url { copiedHex = nil }
            loadedURL = url
            tagLabels = labels
            media = mediaValue
            thumbnail = thumbImage
            switch metaResult {
            case .success(let value):
                metadata = value
                metadataError = nil
            case .failure(let error):
                metadata = nil
                metadataError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func previewArea(for item: BrowserItem) -> some View {
        if item.directory {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.16))
                Image(nsImage: AppTheme.shared.icon(for: item.url, isDirectory: true))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 112, height: 112)
                    .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipShape(.rect(cornerRadius: 8))
        } else if let media, media.isFont {
            VStack(alignment: .leading, spacing: 8) {
                Text("Aa Bb Cc 123")
                    .font(.custom(media.fontPostScript ?? media.fontFamily ?? "", size: 28))
                Text("The quick brown fox jumps over the lazy dog.")
                    .font(.custom(media.fontPostScript ?? media.fontFamily ?? "", size: 15))
                    .foregroundStyle(.secondary)
                if let family = media.fontFamily {
                    Text(family).font(.ui(10)).foregroundStyle(.tertiary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 180, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
        } else if let media, let code = media.codePreview, !media.isSVG {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView([.horizontal, .vertical]) {
                    Text(code)
                        .font(.ui(10.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 180)
                .background(Color.black.opacity(0.28), in: .rect(cornerRadius: 8))
                HStack {
                    if let lines = media.codeLineCount {
                        Text("\(lines) lines").font(.ui(10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let onEditText {
                        Button("Edit File…") { onEditText(item.url) }.controlSize(.mini)
                    }
                }
            }
        } else if let thumbnail {
            ZStack {
                if media?.hasAlpha == true || media?.isSVG == true {
                    CheckerboardView().clipShape(.rect(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.22))
                }
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(6)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipShape(.rect(cornerRadius: 8))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.16))
                Image(nsImage: AppTheme.shared.icon(for: item.url, isDirectory: false))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .shadow(color: .black.opacity(0.28), radius: 6, y: 3)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .clipShape(.rect(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func mediaSuperpowersCard(_ media: MediaInfo, url: URL) -> some View {
        if media.pixelWidth != nil || !media.paletteHex.isEmpty || media.isSVG || media.isVideo {
            VStack(alignment: .leading, spacing: 8) {
                if let w = media.pixelWidth, let h = media.pixelHeight {
                    HStack(spacing: 8) {
                        Label("\(w) × \(h) px", systemImage: media.isVideo ? "film" : "aspectratio").font(.ui(11, weight: .semibold))
                        if let ratio = media.aspectRatioLabel {
                            Text(ratio).font(.ui(10)).padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(.quaternary, in: .rect(cornerRadius: 4))
                        }
                        if let duration = media.durationLabel {
                            Text(duration).font(.ui(10).monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if let dpi = media.dpi { Text("\(dpi) DPI").font(.ui(10)).foregroundStyle(.secondary) }
                    }
                } else if media.isVideo, let duration = media.durationLabel {
                    Label("Video · \(duration)", systemImage: "film").font(.ui(11, weight: .semibold))
                }
                if let cs = media.colorSpace {
                    Text(cs + (media.hasAlpha ? " · Alpha" : "")).font(.ui(10)).foregroundStyle(.secondary)
                }

                if !media.paletteHex.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("PALETTE (click to copy)").font(.ui(9.5, weight: .semibold)).foregroundStyle(.secondary)
                            Spacer()
                            if let copiedHex {
                                Text("Copied \(copiedHex)").font(.ui(10, design: .monospaced)).foregroundStyle(.green)
                            }
                        }
                        HStack(spacing: 6) {
                            ForEach(media.paletteHex, id: \.self) { hex in
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(hex, forType: .string)
                                    copiedHex = hex
                                } label: {
                                    VStack(spacing: 3) {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Color(hex: hex) ?? .gray)
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                                            }
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.4), .black.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                                            }
                                            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                                            .frame(height: 24)
                                        Text(hex.dropFirst())
                                            .font(.ui(8.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain).help("Copy \(hex)")
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    if media.isSVG {
                        Button("Copy <svg>") {
                            if let raw = try? String(contentsOf: url, encoding: .utf8) {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(raw, forType: .string)
                                copiedHex = "<svg>"
                            }
                        }.controlSize(.mini)
                        Button("Copy Data URI") {
                            if let raw = try? String(contentsOf: url, encoding: .utf8),
                               let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                                NSPasteboard.general.clearContents(); NSPasteboard.general.setString("data:image/svg+xml," + encoded, forType: .string)
                                copiedHex = "Data URI"
                            }
                        }.controlSize(.mini)
                    } else if media.isVideo, let onConvertVideo {
                        Button("Convert Video…") { onConvertVideo(url) }.controlSize(.mini)
                    } else if let onConvertImage {
                        Button("Optimize / WebP…") { onConvertImage(url) }.controlSize(.mini)
                    }
                }
            }
            .padding(10)
            .skeuoRecessed(cornerRadius: 8)
        }
    }
}

private struct CheckerboardView: View {
    var body: some View {
        Canvas { ctx, size in
            let tile: CGFloat = 10
            let rows = Int(ceil(size.height / tile))
            let cols = Int(ceil(size.width / tile))
            for r in 0..<rows {
                for c in 0..<cols {
                    let dark = (r + c).isMultiple(of: 2)
                    ctx.fill(
                        Path(CGRect(x: CGFloat(c) * tile, y: CGFloat(r) * tile, width: tile, height: tile)),
                        with: .color(dark ? Color.gray.opacity(0.25) : Color.gray.opacity(0.12))
                    )
                }
            }
        }
    }
}

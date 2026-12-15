import Foundation
import Darwin
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

public enum ImageOutputFormat: String, CaseIterable, Codable, Sendable {
    case png = "PNG"
    case jpeg = "JPEG"
    case webp = "WebP"
    case avif = "AVIF"
    case heic = "HEIC"
    case tiff = "TIFF"

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .webp: return "webp"
        case .avif: return "avif"
        case .heic: return "heic"
        case .tiff: return "tiff"
        }
    }

    public var supportsQuality: Bool {
        switch self {
        case .jpeg, .webp, .avif, .heic: return true
        case .png, .tiff: return false
        }
    }

    var type: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        case .webp: return "org.webmproject.webp"
        case .avif: return "public.avif"
        case .heic: return UTType.heic.identifier
        case .tiff: return UTType.tiff.identifier
        }
    }
}

public struct ImageConversionOptions: Codable, Sendable, Hashable {
    public var format: ImageOutputFormat
    public var maximumDimension: Int
    public var quality: Double
    public init(format: ImageOutputFormat = .webp, maximumDimension: Int = 0, quality: Double = 0.85) {
        self.format = format; self.maximumDimension = maximumDimension; self.quality = quality
    }
}

public enum ImageConversion {
    static let fileLimit = 32 * 1024 * 1024

    public static func preview(sources: [URL], destination: URL, options: ImageConversionOptions) throws -> OperationPlan {
        try validateOptions(options)
        let operations: [FileOperation] = try sources.map { source in
            let stamp = try FileStamp(url: source)
            _ = try readImage(source, expected: stamp)
            let base = source.deletingPathExtension().lastPathComponent
            let suffix = source.pathExtension.lowercased() == options.format.fileExtension ? " converted" : ""
            return .convertImage(
                source: source,
                destination: destination.appendingPathComponent(base + suffix + "." + options.format.fileExtension),
                expected: stamp,
                options: options
            )
        }
        let plan = OperationPlan(operations: operations); try plan.validate(); return plan
    }

    static func validateOptions(_ options: ImageConversionOptions) throws {
        guard (0...16_384).contains(options.maximumDimension), options.quality.isFinite, (0...1).contains(options.quality) else {
            throw failure("Invalid image size or quality.")
        }
        if options.format == .webp && findCWebP() == nil {
            throw failure("WebP conversion requires cwebp (install via brew install webp).")
        }
    }

    static func validateSource(_ url: URL, expected: FileStamp) throws {
        guard url.isFileURL, expected.mode & S_IFMT == S_IFREG else { throw FileEngineError.unsupportedItem(url.path) }
        guard expected.size <= fileLimit else { throw failure("Image inputs must be at most 32 MiB.") }
        guard try FileStamp(url: url) == expected else { throw FileEngineError.changedSource(url.path) }
    }

    private static func findCWebP() -> URL? {
        for candidate in ["/opt/homebrew/bin/cwebp", "/usr/local/bin/cwebp"] {
            if FileManager.default.isExecutableFile(atPath: candidate) { return URL(fileURLWithPath: candidate) }
        }
        return nil
    }

    private static func readImage(_ url: URL, expected: FileStamp) throws -> (CGImageSource, Int, Int) {
        try validateSource(url, expected: expected)
        let fd = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW) }
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_dev == expected.identity.device, info.st_ino == expected.identity.inode else {
            throw FileEngineError.changedSource(url.path)
        }
        let data = try handle.read(upToCount: fileLimit + 1) ?? Data()
        guard data.count <= fileLimit, try FileStamp(url: url) == expected else { throw FileEngineError.changedSource(url.path) }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 16_384, height <= 16_384, Int64(width) * Int64(height) <= 40_000_000 else {
            throw failure("Use a single-frame image up to 40 megapixels and 16,384 pixels per side. Animated and multipage files are refused.")
        }
        return (source, width, height)
    }

    static func convert(source url: URL, destination: URL, expected: FileStamp, options: ImageConversionOptions) throws {
        try validateOptions(options)
        let (source, width, height) = try readImage(url, expected: expected)
        let maximum = options.maximumDimension == 0 ? max(width, height) : min(options.maximumDimension, max(width, height))
        let settings: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary) else {
            throw failure("Image decoding failed.")
        }
        if options.format == .jpeg {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw failure("Cannot prepare JPEG pixels.")
            }
            let rectangle = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); context.fill(rectangle); context.draw(image, in: rectangle)
            guard let flattened = context.makeImage() else { throw failure("Cannot flatten JPEG transparency.") }
            image = flattened
        }

        let staging = destination.deletingLastPathComponent().appendingPathComponent(".FinderBreck-image-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }

        if options.format == .webp {
            guard let cwebp = findCWebP() else { throw failure("cwebp is unavailable.") }
            let tempPNG = destination.deletingLastPathComponent().appendingPathComponent("fb-stage-" + UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: tempPNG) }
            let pngData = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(pngData, UTType.png.identifier as CFString, 1, nil) else {
                throw failure("Cannot stage PNG for WebP encoding.")
            }
            CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: 1] as CFDictionary)
            guard CGImageDestinationFinalize(writer) else { throw failure("Staging PNG failed.") }
            try (pngData as Data).write(to: tempPNG, options: .withoutOverwriting)

            let process = Process()
            let errPipe = Pipe()
            process.executableURL = cwebp
            let q = max(1, min(100, Int((options.quality * 100).rounded())))
            process.arguments = ["-quiet", "-q", String(q), "-metadata", "none", tempPNG.path, "-o", staging.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errPipe
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: staging.path) else {
                let errText = String(decoding: (try? errPipe.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
                throw failure("WebP encoding failed: \(errText)")
            }
        } else {
            let output = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(output, options.format.type as CFString, 1, nil) else {
                throw failure("Output format \(options.format.rawValue) is unavailable on this system.")
            }
            // Export pixels and color information only; do not carry source EXIF/GPS metadata.
            let encodedQuality = options.format == .avif ? min(options.quality, 0.99) : options.quality
            CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: 1, kCGImageDestinationLossyCompressionQuality: encodedQuality] as CFDictionary)
            guard CGImageDestinationFinalize(writer) else { throw failure("Image encoding failed.") }
            try (output as Data).write(to: staging, options: .withoutOverwriting)
        }

        try validateSource(url, expected: expected)
        try FileManager.default.moveItem(at: staging, to: destination)
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "FinderBreck.Image", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

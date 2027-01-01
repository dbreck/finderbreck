import Foundation
import Darwin
@preconcurrency import AVFoundation

public enum VideoOutputFormat: String, CaseIterable, Codable, Sendable {
    case mp4 = "MP4"
    case mov = "MOV"
    case m4v = "M4V"
    case webm = "WebM"
    case gif = "GIF"
    case m4a = "M4A Audio"

    public var fileExtension: String {
        switch self {
        case .mp4: return "mp4"
        case .mov: return "mov"
        case .m4v: return "m4v"
        case .webm: return "webm"
        case .gif: return "gif"
        case .m4a: return "m4a"
        }
    }

    public var isAudioOnly: Bool { self == .m4a }

    public var supportsCodecSelection: Bool {
        switch self {
        case .mp4, .mov: return true
        case .m4v, .webm, .gif, .m4a: return false
        }
    }

    public var supportsResolution: Bool { !isAudioOnly }

    public var supportsMute: Bool {
        switch self {
        case .mp4, .mov, .m4v, .webm: return true
        case .gif, .m4a: return false
        }
    }

    public var supportsFastStart: Bool {
        switch self {
        case .mp4, .mov, .m4v: return true
        case .webm, .gif, .m4a: return false
        }
    }

    public var requiresFFmpeg: Bool {
        switch self {
        case .webm, .gif: return true
        case .mp4, .mov, .m4v, .m4a: return false
        }
    }

    var avFileType: AVFileType? {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        case .m4v: return .m4v
        case .m4a: return .m4a
        case .webm, .gif: return nil
        }
    }
}

public enum VideoResolution: String, CaseIterable, Codable, Sendable {
    case original = "Original"
    case p1080 = "1080p"
    case p720 = "720p"
    case compact = "Compact"

    /// Maximum (width, height) bounding box for landscape/portrait scaling without upscaling.
    var maxBoundingBox: (long: Int, short: Int)? {
        switch self {
        case .original: return nil
        case .p1080: return (1920, 1080)
        case .p720: return (1280, 720)
        case .compact: return (854, 480)
        }
    }

    var gifMaxWidth: Int {
        switch self {
        case .original: return 800
        case .p1080: return 720
        case .p720: return 640
        case .compact: return 480
        }
    }
}

public enum VideoCodec: String, CaseIterable, Codable, Sendable {
    case h264 = "H.264"
    case hevc = "HEVC"
}

public struct VideoConversionOptions: Codable, Sendable, Hashable {
    public var format: VideoOutputFormat
    public var resolution: VideoResolution
    public var codec: VideoCodec
    public var stripAudio: Bool
    public var optimizeForWeb: Bool

    public init(
        format: VideoOutputFormat = .mp4,
        resolution: VideoResolution = .original,
        codec: VideoCodec = .h264,
        stripAudio: Bool = false,
        optimizeForWeb: Bool = true
    ) {
        self.format = format
        self.resolution = resolution
        self.codec = codec
        self.stripAudio = stripAudio
        self.optimizeForWeb = optimizeForWeb
    }

    /// macOS has HEVC export presets for the original size and 1080p only. Smaller sizes come out as H.264.
    public var supportsHEVC: Bool {
        format.supportsCodecSelection && (resolution == .original || resolution == .p1080)
    }

    /// The codec the new file will really have.
    public var effectiveCodec: VideoCodec { supportsHEVC ? codec : .h264 }
}

public enum VideoConversion {
    /// Extensions recognized as convertible video files.
    public static let supportedExtensions: Set<String> = [
        "mov", "mp4", "m4v", "webm", "mkv", "avi", "flv", "wmv", "mts", "m2ts", "ts", "3gp", "ogv"
    ]
    /// Extensions natively readable by AVFoundation without needing ffmpeg.
    private static let nativeInputExtensions: Set<String> = ["mov", "mp4", "m4v", "3gp"]

    public static var isFFmpegAvailable: Bool { findFFmpeg() != nil }

    public static func preview(sources: [URL], destination: URL, options: VideoConversionOptions) throws -> OperationPlan {
        guard !sources.isEmpty else { throw failure("Select at least one video file to convert.") }
        try validateOptions(options)
        let operations: [FileOperation] = try sources.map { source in
            let stamp = try FileStamp(url: source)
            try validateSource(source, expected: stamp, options: options)
            let base = source.deletingPathExtension().lastPathComponent
            let suffix = source.pathExtension.lowercased() == options.format.fileExtension ? " converted" : ""
            return .convertVideo(
                source: source,
                destination: destination.appendingPathComponent(base + suffix + "." + options.format.fileExtension),
                expected: stamp,
                options: options
            )
        }
        let plan = OperationPlan(operations: operations)
        try plan.validate()
        return plan
    }

    static func validateOptions(_ options: VideoConversionOptions) throws {
        if options.format.requiresFFmpeg && findFFmpeg() == nil {
            throw failure("\(options.format.rawValue) conversion requires ffmpeg (install via brew install ffmpeg).")
        }
    }

    static func validateSource(_ url: URL, expected: FileStamp, options: VideoConversionOptions? = nil) throws {
        guard url.isFileURL, expected.mode & S_IFMT == S_IFREG else {
            throw FileEngineError.unsupportedItem(url.path)
        }
        guard expected.size > 0 else {
            throw failure("“\(url.lastPathComponent)” is empty.")
        }
        guard try FileStamp(url: url) == expected else {
            throw FileEngineError.changedSource(url.path)
        }
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            throw failure("“\(url.lastPathComponent)” is not a supported video file.")
        }

        let asset = AVURLAsset(url: url)
        let videoTracks = asset.tracks(withMediaType: .video)
        let audioTracks = asset.tracks(withMediaType: .audio)
        let nativelyReadable = !videoTracks.isEmpty || (options?.format.isAudioOnly == true && !audioTracks.isEmpty)

        if let options, options.format.isAudioOnly {
            if nativelyReadable && audioTracks.isEmpty {
                throw failure("“\(url.lastPathComponent)” has no audio track to extract.")
            }
            if !nativelyReadable && findFFmpeg() == nil {
                throw failure("Converting “\(url.lastPathComponent)” requires ffmpeg (install via brew install ffmpeg).")
            }
        } else if !nativelyReadable {
            if !nativeInputExtensions.contains(ext) {
                if findFFmpeg() == nil {
                    throw failure("Converting .\(ext) videos requires ffmpeg (install via brew install ffmpeg).")
                }
            } else {
                throw failure("“\(url.lastPathComponent)” could not be read as a video file.")
            }
        }
    }

    static func convert(
        source url: URL,
        destination: URL,
        expected: FileStamp,
        options: VideoConversionOptions,
        control: CopyControl? = nil
    ) throws {
        try validateOptions(options)
        try validateSource(url, expected: expected, options: options)
        if let control, !control.checkpoint() {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ECANCELED))
        }

        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".FinderBreck-video-" + UUID().uuidString + "." + options.format.fileExtension)
        defer { try? FileManager.default.removeItem(at: staging) }

        let asset = AVURLAsset(url: url)
        let canUseNative = options.format.avFileType != nil
            && (!asset.tracks(withMediaType: .video).isEmpty || (options.format.isAudioOnly && !asset.tracks(withMediaType: .audio).isEmpty))

        if canUseNative {
            try convertWithAVFoundation(asset: asset, staging: staging, options: options, control: control)
        } else {
            try convertWithFFmpeg(source: url, staging: staging, options: options, control: control)
        }

        if let control, control.isCancelled {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ECANCELED))
        }
        guard FileManager.default.fileExists(atPath: staging.path) else {
            throw failure("Video conversion produced no output file.")
        }
        try validateSource(url, expected: expected, options: options)
        try FileManager.default.moveItem(at: staging, to: destination)
    }

    // MARK: - Native AVFoundation Engine

    private static func convertWithAVFoundation(
        asset: AVURLAsset,
        staging: URL,
        options: VideoConversionOptions,
        control: CopyControl?
    ) throws {
        guard let outputFileType = options.format.avFileType else {
            throw failure("Output format \(options.format.rawValue) is not supported by AVFoundation.")
        }

        // Build either the original asset or a video-only composition when muting audio.
        let exportAsset: AVAsset
        if options.stripAudio && options.format.supportsMute {
            let composition = AVMutableComposition()
            let videoTracks = asset.tracks(withMediaType: .video)
            guard !videoTracks.isEmpty else {
                throw failure("No video track found.")
            }
            for sourceTrack in videoTracks {
                guard let destTrack = composition.addMutableTrack(
                    withMediaType: .video,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else { continue }
                try destTrack.insertTimeRange(sourceTrack.timeRange, of: sourceTrack, at: .zero)
                destTrack.preferredTransform = sourceTrack.preferredTransform
            }
            exportAsset = composition
        } else {
            exportAsset = asset
        }

        let naturalSize = uprightVideoSize(of: asset)
        let preset = selectAVPreset(for: exportAsset, naturalSize: naturalSize, options: options)

        guard let session = AVAssetExportSession(asset: exportAsset, presetName: preset) else {
            throw failure("Unable to initialize video export session.")
        }
        guard session.supportedFileTypes.contains(outputFileType) else {
            // Fall back to ffmpeg if available when AVFoundation refuses the preset/container pair.
            if findFFmpeg() != nil {
                try convertWithFFmpeg(source: asset.url, staging: staging, options: options, control: control)
                return
            }
            throw failure("macOS cannot export this video as \(options.format.rawValue) with the selected settings.")
        }

        session.outputURL = staging
        session.outputFileType = outputFileType
        session.shouldOptimizeForNetworkUse = options.format.supportsFastStart && options.optimizeForWeb

        let semaphore = DispatchSemaphore(value: 0)
        session.exportAsynchronously {
            semaphore.signal()
        }

        while semaphore.wait(timeout: .now() + .milliseconds(100)) == .timedOut {
            if let control, control.isCancelled {
                session.cancelExport()
            }
        }

        switch session.status {
        case .completed:
            return
        case .cancelled:
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ECANCELED))
        case .failed:
            let detail = session.error?.localizedDescription ?? "Unknown export error."
            throw failure("Video export failed: \(detail)")
        default:
            throw failure("Video export ended unexpectedly.")
        }
    }

    private static func uprightVideoSize(of asset: AVAsset) -> CGSize? {
        guard let track = asset.tracks(withMediaType: .video).first else { return nil }
        let upright = track.naturalSize.applying(track.preferredTransform)
        let w = abs(upright.width), h = abs(upright.height)
        return w > 0 && h > 0 ? CGSize(width: w, height: h) : nil
    }

    private static func selectAVPreset(for asset: AVAsset, naturalSize: CGSize?, options: VideoConversionOptions) -> String {
        if options.format == .m4a {
            return AVAssetExportPresetAppleM4A
        }

        let compatible = Set(AVAssetExportSession.exportPresets(compatibleWith: asset))
        let useHEVC = options.effectiveCodec == .hevc

        // Never upscale: if the source is already smaller than the target resolution, keep original size.
        let effectiveResolution: VideoResolution
        if let size = naturalSize, let box = options.resolution.maxBoundingBox {
            let long = Int(max(size.width, size.height).rounded())
            let short = Int(min(size.width, size.height).rounded())
            if long <= box.long && short <= box.short && options.resolution != .compact {
                effectiveResolution = .original
            } else {
                effectiveResolution = options.resolution
            }
        } else {
            effectiveResolution = options.resolution
        }

        let preferred: [String]
        if useHEVC {
            switch effectiveResolution {
            case .original:
                preferred = [AVAssetExportPresetHEVCHighestQuality, AVAssetExportPresetHighestQuality]
            case .p1080:
                preferred = [AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1920x1080, AVAssetExportPresetHEVCHighestQuality]
            case .p720, .compact:
                preferred = [] // `effectiveCodec` is H.264 at these sizes.
            }
        } else {
            switch effectiveResolution {
            case .original:
                preferred = [AVAssetExportPresetHighestQuality]
            case .p1080:
                preferred = [AVAssetExportPreset1920x1080, AVAssetExportPresetHighestQuality]
            case .p720:
                preferred = [AVAssetExportPreset1280x720, AVAssetExportPresetHighestQuality]
            case .compact:
                preferred = [AVAssetExportPresetMediumQuality, AVAssetExportPreset960x540, AVAssetExportPresetHighestQuality]
            }
        }

        for candidate in preferred where compatible.contains(candidate) {
            return candidate
        }
        return compatible.contains(AVAssetExportPresetHighestQuality) ? AVAssetExportPresetHighestQuality : (preferred.first ?? AVAssetExportPresetHighestQuality)
    }

    // MARK: - Optional FFmpeg Engine (WebM, GIF, MKV/AVI/WebM inputs)

    private static func findFFmpeg() -> URL? {
        for candidate in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"] {
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return URL(fileURLWithPath: candidate)
            }
        }
        return nil
    }

    private static func convertWithFFmpeg(
        source: URL,
        staging: URL,
        options: VideoConversionOptions,
        control: CopyControl?
    ) throws {
        guard let ffmpeg = findFFmpeg() else {
            throw failure("\(options.format.rawValue) conversion requires ffmpeg (install via brew install ffmpeg).")
        }

        var args = ["-y", "-nostdin", "-hide_banner", "-loglevel", "error", "-i", source.path]

        switch options.format {
        case .mp4, .mov, .m4v:
            if let vf = ffmpegScaleFilter(for: options.resolution) {
                args += ["-vf", vf]
            }
            if options.effectiveCodec == .hevc {
                args += ["-c:v", "libx265", "-crf", "24", "-preset", "medium", "-tag:v", "hvc1", "-pix_fmt", "yuv420p"]
            } else {
                args += ["-c:v", "libx264", "-crf", options.resolution == .compact ? "25" : "20", "-preset", "medium", "-pix_fmt", "yuv420p"]
            }
            if options.stripAudio {
                args += ["-an"]
            } else {
                args += ["-c:a", "aac", "-b:a", "192k"]
            }
            if options.optimizeForWeb {
                args += ["-movflags", "+faststart"]
            }

        case .webm:
            if let vf = ffmpegScaleFilter(for: options.resolution) {
                args += ["-vf", vf]
            }
            args += ["-c:v", "libvpx-vp9", "-crf", options.resolution == .compact ? "35" : "30", "-b:v", "0", "-row-mt", "1", "-pix_fmt", "yuv420p"]
            if options.stripAudio {
                args += ["-an"]
            } else {
                args += ["-c:a", "libopus", "-b:a", "128k"]
            }

        case .gif:
            let maxW = options.resolution.gifMaxWidth
            let filter = "fps=12,scale='min(\(maxW),iw)':-1:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5"
            args += ["-vf", filter, "-loop", "0"]

        case .m4a:
            args += ["-vn", "-c:a", "aac", "-b:a", "192k"]
        }

        args.append(staging.path)

        let process = Process()
        let errPipe = Pipe()
        process.executableURL = ffmpeg
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        try process.run()

        while process.isRunning {
            if let control, control.isCancelled {
                process.terminate()
                process.waitUntilExit()
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ECANCELED))
            }
            Thread.sleep(forTimeInterval: 0.1)
        }

        guard process.terminationStatus == 0 else {
            let errText = String(decoding: (try? errPipe.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw failure("Video conversion failed\(errText.isEmpty ? "." : ": \(errText)")")
        }
    }

    private static func ffmpegScaleFilter(for resolution: VideoResolution) -> String? {
        guard let box = resolution.maxBoundingBox else { return nil }
        // Fit inside bounding box without upscaling, keeping dimensions even for H.264/HEVC/VP9.
        return "scale='if(gte(iw,ih),min(\(box.long),iw),min(\(box.short),iw))':'if(gte(iw,ih),min(\(box.short),ih),min(\(box.long),ih))':force_original_aspect_ratio=decrease:force_divisible_by=2"
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "FinderBreck.Video", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

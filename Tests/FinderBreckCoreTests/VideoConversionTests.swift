import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
@testable import FinderBreckCore

final class VideoConversionTests: XCTestCase {
    /// Generates a real 0.5-second QuickTime `.mov` file with both video (160x96) and silent AAC audio tracks.
    private func makeSampleMov(at url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 96
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 160,
                kCVPixelBufferHeightKey as String: 96
            ]
        )
        writer.add(videoInput)

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        audioInput.expectsMediaDataInRealTime = false
        writer.add(audioInput)

        XCTAssertTrue(writer.startWriting(), "Writer failed to start: \(writer.error?.localizedDescription ?? "none")")
        writer.startSession(atSourceTime: .zero)

        // Write 10 video frames at 20 fps (0.5 s).
        for frame in 0..<10 {
            while !videoInput.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(kCFAllocatorDefault, 160, 96, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
            XCTAssertEqual(status, kCVReturnSuccess)
            let buffer = try XCTUnwrap(pixelBuffer)
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
                let ptr = base.assumingMemoryBound(to: UInt8.self)
                for y in 0..<96 {
                    for x in 0..<160 {
                        let offset = y * bytesPerRow + x * 4
                        ptr[offset + 0] = UInt8((frame * 25) % 255) // B
                        ptr[offset + 1] = 60                        // G
                        ptr[offset + 2] = 220                       // R
                        ptr[offset + 3] = 255                       // A
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let pts = CMTime(value: CMTimeValue(frame), timescale: 20)
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: pts))
        }
        videoInput.markAsFinished()

        // Write 0.5 seconds of PCM audio (encoded to AAC by the writer).
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDesc), noErr)
        let desc = try XCTUnwrap(formatDesc)

        let totalSamples = 22_050
        let chunkSize = 1024
        var sampleOffset = 0
        while sampleOffset < totalSamples {
            let count = min(chunkSize, totalSamples - sampleOffset)
            while !audioInput.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            var blockBuffer: CMBlockBuffer?
            let byteCount = count * 2
            XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &blockBuffer), noErr)
            let block = try XCTUnwrap(blockBuffer)
            var samples = [Int16](repeating: 0, count: count)
            for i in 0..<count {
                let t = Double(sampleOffset + i) / 44_100.0
                samples[i] = Int16(sin(2.0 * .pi * 440.0 * t) * 4000.0)
            }
            samples.withUnsafeBytes { raw in
                _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
            }
            var sampleBuffer: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 44_100), presentationTimeStamp: CMTime(value: CMTimeValue(sampleOffset), timescale: 44_100), decodeTimeStamp: .invalid)
            XCTAssertEqual(CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: desc, sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sampleBuffer), noErr)
            let sbuf = try XCTUnwrap(sampleBuffer)
            XCTAssertTrue(audioInput.append(sbuf))
            sampleOffset += count
        }
        audioInput.markAsFinished()

        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        XCTAssertEqual(writer.status, .completed, "Writer failed: \(writer.error?.localizedDescription ?? "none")")
    }

    func testMovToMp4MovM4vM4aAndUndo() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderBreckVideo-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var backups: [URL] = []
        defer {
            try? fm.removeItem(at: root)
            for url in backups { try? fm.removeItem(at: url) }
        }

        let source = root.appendingPathComponent("clip.mov")
        try makeSampleMov(at: source)
        let original = try Data(contentsOf: source)

        let cases: [(VideoConversionOptions, String, Bool, Bool)] = [
            (.init(format: .mp4, resolution: .original, codec: .h264), "clip.mp4", true, true),
            (.init(format: .mp4, resolution: .original, codec: .hevc), "clip.mp4", true, true),
            (.init(format: .mov, resolution: .original, codec: .h264), "clip converted.mov", true, true),
            (.init(format: .m4v, resolution: .original), "clip.m4v", true, true),
            (.init(format: .m4a), "clip.m4a", false, true)
        ]

        for (options, expectedName, expectVideo, expectAudio) in cases {
            let plan = try VideoConversion.preview(sources: [source], destination: root, options: options)
            let restored = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
            let undo = try restored.execute()
            let output = try XCTUnwrap(plan.operations.first?.destination)
            XCTAssertEqual(output.lastPathComponent, expectedName)
            XCTAssertTrue(fm.fileExists(atPath: output.path))

            let asset = AVURLAsset(url: output)
            XCTAssertEqual(!asset.tracks(withMediaType: .video).isEmpty, expectVideo, "Video track mismatch for \(options.format.rawValue)")
            XCTAssertEqual(!asset.tracks(withMediaType: .audio).isEmpty, expectAudio, "Audio track mismatch for \(options.format.rawValue)")

            let redo = try OperationPlan(operations: undo).execute()
            backups += redo.compactMap(\.source)
            XCTAssertFalse(FileSafety.exists(output))
            XCTAssertEqual(try Data(contentsOf: source), original)
        }
    }

    func testMuteAudioStripsAudioTrack() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderBreckVideoMute-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("clip.mov")
        try makeSampleMov(at: source)

        let plan = try VideoConversion.preview(
            sources: [source],
            destination: root,
            options: .init(format: .mp4, resolution: .original, codec: .h264, stripAudio: true)
        )
        try plan.execute()
        let output = try XCTUnwrap(plan.operations.first?.destination)
        let asset = AVURLAsset(url: output)
        XCTAssertFalse(asset.tracks(withMediaType: .video).isEmpty)
        XCTAssertTrue(asset.tracks(withMediaType: .audio).isEmpty, "Muted export should contain no audio tracks")
    }

    /// macOS has no HEVC preset below 1080p, so the sheet must not offer one and quietly hand back H.264.
    func testNewFileHasTheCodecTheOptionsPromise() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderBreckVideoCodec-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("clip.mov")
        try makeSampleMov(at: source)

        for resolution in VideoResolution.allCases {
            let options = VideoConversionOptions(format: .mp4, resolution: resolution, codec: .hevc)
            XCTAssertEqual(options.effectiveCodec, [.original, .p1080].contains(resolution) ? .hevc : .h264)
            let folder = root.appendingPathComponent(resolution.rawValue)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let plan = try VideoConversion.preview(sources: [source], destination: folder, options: options)
            try plan.execute()
            let track = try XCTUnwrap(AVURLAsset(url: plan.operations[0].destination).tracks(withMediaType: .video).first)
            let format = try XCTUnwrap(track.formatDescriptions.first) as! CMFormatDescription
            let isHEVC = CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC
            XCTAssertEqual(isHEVC, options.effectiveCodec == .hevc, resolution.rawValue)
        }
    }

    func testWebMAndGifWhenFFmpegAvailable() throws {
        guard VideoConversion.isFFmpegAvailable else {
            throw XCTSkip("ffmpeg not installed on this machine")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderBreckVideoFF-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("clip.mov")
        try makeSampleMov(at: source)

        let webmPlan = try VideoConversion.preview(sources: [source], destination: root, options: .init(format: .webm, resolution: .compact))
        try webmPlan.execute()
        let webmOut = try XCTUnwrap(webmPlan.operations.first?.destination)
        let webmData = try Data(contentsOf: webmOut)
        XCTAssertGreaterThan(webmData.count, 100)
        // EBML header bytes for WebM/Matroska
        XCTAssertEqual(Array(webmData.prefix(4)), [0x1A, 0x45, 0xDF, 0xA3])

        let gifPlan = try VideoConversion.preview(sources: [source], destination: root, options: .init(format: .gif, resolution: .compact))
        try gifPlan.execute()
        let gifOut = try XCTUnwrap(gifPlan.operations.first?.destination)
        let gifData = try Data(contentsOf: gifOut)
        XCTAssertGreaterThan(gifData.count, 100)
        let gifHeader = String(decoding: gifData.prefix(6), as: UTF8.self)
        XCTAssertTrue(gifHeader == "GIF89a" || gifHeader == "GIF87a")
    }

    func testRefusesCollisionStaleSourceSymlinkAndUnsupported() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderBreckVideoGuard-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let source = root.appendingPathComponent("clip.mov")
        try makeSampleMov(at: source)

        // Existing destination refused without overwrite
        let plan = try VideoConversion.preview(sources: [source], destination: root, options: .init(format: .mp4))
        try Data("keep".utf8).write(to: plan.operations[0].destination)
        XCTAssertThrowsError(try plan.execute())
        XCTAssertEqual(try String(contentsOf: plan.operations[0].destination), "keep")

        // Stale source refused
        let other = root.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let stale = try VideoConversion.preview(sources: [source], destination: other, options: .init(format: .mp4))
        try Data("changed".utf8).write(to: source)
        XCTAssertThrowsError(try stale.execute())
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: other.path).isEmpty)

        // Symlink refused
        let link = root.appendingPathComponent("link.mov")
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertThrowsError(try VideoConversion.preview(sources: [link], destination: other, options: .init(format: .mp4)))

        // Unsupported file extension refused
        let textFile = root.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: textFile)
        XCTAssertThrowsError(try VideoConversion.preview(sources: [textFile], destination: other, options: .init(format: .mp4)))
    }
}

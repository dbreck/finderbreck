import XCTest
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import FinderBreckCore

final class ImageConversionTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: 16, height: 8))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 4, y: 2, width: 8, height: 4))
        return try XCTUnwrap(context.makeImage())
    }
    private func write(_ url: URL, type: String = UTType.png.identifier, orientation: Int = 1, count: Int = 1) throws {
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, count, nil))
        let image = try image()
        for _ in 0..<count { CGImageDestinationAddImage(writer, image, [kCGImagePropertyOrientation: orientation] as CFDictionary) }
        XCTAssertTrue(CGImageDestinationFinalize(writer))
    }
    func testFormatsResizeWhiteJPEGAndUndo() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("FinderBreckImage-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var backups: [URL] = []
        defer { try? fm.removeItem(at: root); for url in backups { try? fm.removeItem(at: url) } }
        let source = root.appendingPathComponent("source.png"); try write(source)
        let original = try Data(contentsOf: source)
        for format in ImageOutputFormat.allCases {
            let plan = try ImageConversion.preview(sources: [source], destination: root, options: .init(format: format, maximumDimension: 8, quality: 1))
            let restored = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
            let undo = try restored.execute()
            let output = try XCTUnwrap(plan.operations.first?.destination)
            let decoder = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(decoder) as String?, format.type)
            let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decoder, 0, nil))
            XCTAssertEqual(pixels.width, 8); XCTAssertEqual(pixels.height, 4)
            if format == .jpeg {
                let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(pixels, in: CGRect(x: 0, y: 0, width: 8, height: 4))
                let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                XCTAssertGreaterThan(bytes[0], 220); XCTAssertGreaterThan(bytes[1], 220); XCTAssertGreaterThan(bytes[2], 220)
            }
            let redo = try OperationPlan(operations: undo).execute(); backups += redo.compactMap(\.source)
            XCTAssertFalse(FileSafety.exists(output))
            XCTAssertEqual(try Data(contentsOf: source), original)
        }
    }
    func testOrientationAndNoUpscaling() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("FinderBreckImage-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true); defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("rotated.tiff"); try write(source, type: UTType.tiff.identifier, orientation: 6)
        let plan = try ImageConversion.preview(sources: [source], destination: root, options: .init(maximumDimension: 100))
        try plan.execute()
        let decoder = try XCTUnwrap(CGImageSourceCreateWithURL(plan.operations[0].destination as CFURL, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decoder, 0, nil))
        XCTAssertEqual(pixels.width, 8); XCTAssertEqual(pixels.height, 16)
    }
    func testRefusesCollisionStaleMultipageAndInvalidOptions() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("FinderBreckImage-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true); defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source.png"); try write(source)
        let plan = try ImageConversion.preview(sources: [source], destination: root, options: .init())
        try Data("keep".utf8).write(to: plan.operations[0].destination)
        XCTAssertThrowsError(try plan.execute())
        XCTAssertEqual(try String(contentsOf: plan.operations[0].destination), "keep")
        XCTAssertThrowsError(try ImageConversion.preview(sources: [source], destination: root, options: .init(maximumDimension: -1)))
        let other = root.appendingPathComponent("other"); try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let stale = try ImageConversion.preview(sources: [source], destination: other, options: .init())
        try Data("changed".utf8).write(to: source)
        XCTAssertThrowsError(try stale.execute()); XCTAssertTrue(try fm.contentsOfDirectory(atPath: other.path).isEmpty)
        let multi = root.appendingPathComponent("multi.tiff"); try write(multi, type: UTType.tiff.identifier, count: 2)
        XCTAssertThrowsError(try ImageConversion.preview(sources: [multi], destination: other, options: .init()))
        let link = root.appendingPathComponent("link"); try fm.createSymbolicLink(at: link, withDestinationURL: multi)
        XCTAssertThrowsError(try ImageConversion.preview(sources: [link], destination: other, options: .init()))
    }
}

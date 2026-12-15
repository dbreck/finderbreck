import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import FinderBreckCore

final class NewFeaturesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckNewFeatures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testPathFormatterAllFormats() throws {
        let project = root.appendingPathComponent("my site")
        let assets = project.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let img = assets.appendingPathComponent("hero's banner.png")
        let css = assets.appendingPathComponent("theme.css")
        let js = assets.appendingPathComponent("app.js")
        try Data().write(to: img); try Data().write(to: css); try Data().write(to: js)

        XCTAssertEqual(PathFormatter.format(img, as: .posix), img.standardizedFileURL.path)
        let term = PathFormatter.format(img, as: .terminal)
        XCTAssertTrue(term.hasSuffix("/my\\ site/assets/hero\\'s\\ banner.png"))
        XCTAssertTrue(PathFormatter.format(img, as: .shellEscaped).contains("'\\''"))
        XCTAssertEqual(PathFormatter.format(img, as: .tilde, homeDirectory: root), "~/my site/assets/hero's banner.png")
        XCTAssertTrue(PathFormatter.format(img, as: .fileURL).hasPrefix("file:///"))
        XCTAssertEqual(PathFormatter.format(img, as: .relative), "assets/hero's banner.png")
        XCTAssertEqual(PathFormatter.format(img, as: .filename), "hero's banner.png")
        XCTAssertEqual(PathFormatter.format(img, as: .stem), "hero's banner")
        XCTAssertEqual(PathFormatter.format(img, as: .markdownLink), "![hero's banner](assets/hero's banner.png)")
        XCTAssertEqual(PathFormatter.format(img, as: .htmlSnippet), "<img src=\"assets/hero's banner.png\" alt=\"hero's banner\" />")
        XCTAssertEqual(PathFormatter.format(css, as: .htmlSnippet), "<link rel=\"stylesheet\" href=\"assets/theme.css\" />")
        XCTAssertEqual(PathFormatter.format(js, as: .htmlSnippet), "<script src=\"assets/app.js\"></script>")
        XCTAssertEqual(PathFormatter.format(img, as: .cssURL), "url('./assets/hero's banner.png')")
    }

    func testDeletePermanentGuardsAndDeletes() throws {
        let victim = root.appendingPathComponent("remove-me.txt")
        try Data("bye".utf8).write(to: victim)
        let identity = try FileIdentity(url: victim)

        // Protected path refusal
        let badPlan = OperationPlan(operations: [.deletePermanent(source: URL(fileURLWithPath: "/"), identity: identity)])
        XCTAssertThrowsError(try badPlan.validate())

        // Valid permanent delete
        let plan = OperationPlan(operations: [.deletePermanent(source: victim, identity: identity)])
        let receipts = try plan.execute()
        XCTAssertTrue(receipts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: victim.path))
    }

    func testWebSlugRenameCase() throws {
        var rule = AdvancedRenameRule()
        rule.target = .stem
        rule.casing = .webSlug
        let result = try rule.name(for: "Hero Banner (Final) 2026!.PNG", index: 0, date: Date())
        XCTAssertEqual(result, "hero-banner-final-2026.PNG")
    }

    func testMultiCriteriaSearchFiltersByExtensionKindTagColorAndSize() throws {
        let a = root.appendingPathComponent("style.css")
        let b = root.appendingPathComponent("big.css")
        let c = root.appendingPathComponent("notes.md")
        try Data("body { color: pink; }".utf8).write(to: a)
        try Data(repeating: 65, count: 5000).write(to: b)
        try Data("# hello".utf8).write(to: c)

        let tagPlan = try FileTags.preview(urls: [b], names: ["Priority"], mode: .add, color: .red)
        _ = try tagPlan.execute()

        var query = FileSearchQuery(root: root)
        var extCrit = SearchCriterion(field: .ext, textValue: "css")
        extCrit.negated = false
        var sizeCrit = SearchCriterion(field: .size)
        sizeCrit.sizeComparator = .greaterThan
        sizeCrit.sizeAmount = "1"
        sizeCrit.sizeUnit = .kb
        var colorCrit = SearchCriterion(field: .labelColor)
        colorCrit.colorValue = .red
        query.criteria = [extCrit, sizeCrit, colorCrit]

        let result = try FileSearch.run(query)
        XCTAssertEqual(result.items.map(\.name), ["big.css"])
        XCTAssertEqual(result.richItems.first?.tagColors, [.red])
    }

    func testImageConversionToAVIFAndWebP() throws {
        // Create a tiny valid 4x4 PNG
        let src = root.appendingPathComponent("sample.png")
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cg = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(src as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            XCTFail("Failed to create test PNG"); return
        }
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        let avifPlan = try ImageConversion.preview(sources: [src], destination: root, options: ImageConversionOptions(format: .avif, maximumDimension: 0, quality: 0.8))
        _ = try avifPlan.execute()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("sample.avif").path))

        if FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/cwebp") {
            let webpPlan = try ImageConversion.preview(sources: [src], destination: root, options: ImageConversionOptions(format: .webp, maximumDimension: 0, quality: 0.8))
            _ = try webpPlan.execute()
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("sample.webp").path))
        }
    }
}

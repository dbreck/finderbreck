import XCTest
@testable import FinderBreckCore

final class ArchiveTests: XCTestCase {
    func testCombinedZIPRootLayoutJournalAndUndo() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderBreckBundle-\(UUID())")
        let folder = root.appendingPathComponent("Folder"), out = root.appendingPathComponent("out")
        for url in [folder, out] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("alpha.txt")
        try Data("alpha".utf8).write(to: file)
        try Data([0, 255, 1]).write(to: folder.appendingPathComponent(".hidden"))
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("link").path, withDestinationPath: ".hidden")
        let plan = try ZipArchive.previewBundle(sources: [file, folder], destination: out, name: "Selection")
        XCTAssertEqual(plan.operations.count, 1)
        let restored = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try restored.execute()
        let extracted = root.appendingPathComponent("unpacked")
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", out.appendingPathComponent("Selection.zip").path, extracted.path]
        try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: extracted.path)), ["alpha.txt", "Folder"])
        XCTAssertEqual(try Data(contentsOf: extracted.appendingPathComponent("alpha.txt")), Data("alpha".utf8))
        XCTAssertEqual(try Data(contentsOf: extracted.appendingPathComponent("Folder/.hidden")), Data([0, 255, 1]))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: extracted.appendingPathComponent("Folder/link").path), ".hidden")
        let redo = try OperationPlan(operations: undo).execute()
        defer { for operation in redo { if let url = operation.source { try? fm.removeItem(at: url) } } }
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: out.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("alpha".utf8))
    }
    func testCombinedZIPRefusesStaleDuplicateAndOccupiedInputs() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FinderBreckBundle-\(UUID())")
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b"), out = root.appendingPathComponent("out")
        for url in [a, b, out] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        let one = a.appendingPathComponent("same"), two = b.appendingPathComponent("SAME")
        try Data("one".utf8).write(to: one); try Data("two".utf8).write(to: two)
        XCTAssertThrowsError(try ZipArchive.previewBundle(sources: [], destination: out, name: "a"))
        XCTAssertThrowsError(try ZipArchive.previewBundle(sources: [one, two], destination: out, name: "a"))
        XCTAssertThrowsError(try ZipArchive.previewBundle(sources: [a], destination: a, name: "a"))
        XCTAssertThrowsError(try ZipArchive.previewBundle(sources: [one], destination: out, name: "../a"))
        let stale = try ZipArchive.previewBundle(sources: [one], destination: out, name: "stale")
        try Data("changed".utf8).write(to: one)
        XCTAssertThrowsError(try stale.execute())
        let occupied = try ZipArchive.previewBundle(sources: [one], destination: out, name: "occupied")
        let sentinel = out.appendingPathComponent("occupied.zip")
        try Data("preserve".utf8).write(to: sentinel)
        XCTAssertThrowsError(try occupied.execute())
        XCTAssertEqual(try String(contentsOf: sentinel), "preserve")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: out.path), ["occupied.zip"])
    }
    func testZIPRoundTripHiddenAndNestedLinksAndUndo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckArchive-\(UUID())")
        let source = root.appendingPathComponent("source"), output = root.appendingPathComponent("out"), extracted = root.appendingPathComponent("extracted")
        for url in [source, output, extracted] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("visible".utf8).write(to: source.appendingPathComponent("data"))
        try Data("hidden".utf8).write(to: source.appendingPathComponent(".hidden"))
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "data")
        let plan = try ZipArchive.preview(sources: [source], destination: output)
        let restored = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try restored.execute()
        let archive = output.appendingPathComponent("source.zip")
        XCTAssertTrue(FileSafety.exists(archive))
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, extracted.path]
        try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0)
        let folder = extracted.appendingPathComponent("source")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("data")), "visible")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(".hidden")), "hidden")
        XCTAssertTrue(try FileEntry(url: folder.appendingPathComponent("link")).isSymlink)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("link").path), "data")
        let redo = try OperationPlan(operations: undo).execute()
        defer { for operation in redo { if let url = operation.source { try? FileManager.default.removeItem(at: url) } } }
        XCTAssertFalse(FileSafety.exists(archive)); XCTAssertTrue(FileSafety.exists(source))
    }
    func testSingleFileZIPDoesNotIncludeContainingFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckArchive-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("single.txt"), extracted = root.appendingPathComponent("extracted")
        try Data("one file".utf8).write(to: file)
        try ZipArchive.preview(sources: [file], destination: root).execute()
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", root.appendingPathComponent("single.txt.zip").path, extracted.path]
        try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: extracted.appendingPathComponent("single.txt")), "one file")
        XCTAssertFalse(FileSafety.exists(extracted.appendingPathComponent(root.lastPathComponent)))
    }
    func testZIPRefusesCollisionSymlinkSourceAndNestedDestination() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckArchive-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("data"), existing = root.appendingPathComponent("data.zip")
        try Data("data".utf8).write(to: file); try Data("preserve".utf8).write(to: existing)
        XCTAssertThrowsError(try ZipArchive.preview(sources: [file], destination: root))
        XCTAssertEqual(try String(contentsOf: existing), "preserve")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try ZipArchive.preview(sources: [link], destination: root))
        XCTAssertThrowsError(try ZipArchive.preview(sources: [root], destination: root))
    }

    func testTarFormatsLimitsAndLinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("text")
        try Data("banana".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "text")
        for (format, source) in [("", "text"), ("z", "text"), ("j", "text"), ("z", "link")] {
            let archive = root.appendingPathComponent(UUID().uuidString)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-c" + format + "f", archive.path, "-C", root.path, "./" + source]
            process.environment = ["COPYFILE_DISABLE":"1"]
            try process.run(); process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            let plan = try ZipArchive.previewExtraction(sources: [archive], destination: root)
            let folder = try XCTUnwrap(plan.operations.first?.destination)
            XCTAssertThrowsError(try ZipArchive.extract(source: archive, destination: folder, expected: FileStamp(url: archive), byteLimit: 2))
            if source == "link" {
                XCTAssertThrowsError(try plan.execute())
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
            } else {
                try plan.execute()
                XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(source)), Data("banana".utf8))
            }
        }
    }
}

import XCTest
@testable import FinderBreckCore

final class FolderGitTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderGit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func git(_ arguments: String...) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"] + arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0, arguments.joined(separator: " "))
    }
    private func write(_ path: String, _ text: String = "x") throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func marks(in folder: URL) throws -> [String: GitMark] {
        let names = try FileManager.default.contentsOfDirectory(atPath: DirectoryListing.resolved(folder)!.path)
        let repository = try XCTUnwrap(FolderGit.root(of: folder))
        return FolderGit.state(of: folder, names: names, snapshot: try GitStatus.read(at: repository)).marks
    }

    func testMarksEntriesForTheRootAndForFoldersInside() throws {
        try git("init", "-q")
        try write(".gitignore", "node_modules\n*.log\n")
        for path in ["kept.txt", "edited.txt", "src/app/page.tsx", "src/kept.ts"] { try write(path) }
        try git("add", "."); try git("commit", "-q", "-m", "start")
        try write("edited.txt", "changed"); try write("src/app/page.tsx", "changed")
        try write("staged.txt"); try git("add", "staged.txt")
        try write("new.txt"); try write("fresh/deep/one.txt"); try write("node_modules/react/index.js"); try write("debug.log")

        let top = try marks(in: root)
        XCTAssertEqual(top["edited.txt"], .modified)
        XCTAssertEqual(top["staged.txt"], .added)
        XCTAssertEqual(top["new.txt"], .untracked)
        XCTAssertEqual(top["src"], .inside)
        XCTAssertEqual(top["fresh"], .untracked)
        XCTAssertEqual(top["node_modules"], .ignored)
        XCTAssertEqual(top["debug.log"], .ignored)
        XCTAssertNil(top["kept.txt"])

        XCTAssertEqual(try marks(in: root.appendingPathComponent("src")), ["app": .inside])
        XCTAssertEqual(try marks(in: root.appendingPathComponent("src/app")), ["page.tsx": .modified])
        XCTAssertEqual(try marks(in: root.appendingPathComponent("fresh")), ["deep": .untracked], "Everything in a new folder is new")
    }

    func testFollowsLinksIntoARepositoryAndStaysQuietOutsideOne() throws {
        XCTAssertNil(FolderGit.root(of: root))
        try git("init", "-q")
        try write("src/new.txt")
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("FolderGitLink-" + UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        defer { try? FileManager.default.removeItem(at: link) }
        XCTAssertEqual(try marks(in: link)["src"], .untracked)
        XCTAssertNil(FolderGit.root(of: root.appendingPathComponent(".git")))
    }

    func testManyNamesDoNotDeadlockTheIgnoreCheck() throws {
        try git("init", "-q"); try write(".gitignore", "*\n")
        let names = (0..<20_000).map { "a-rather-long-file-name-to-fill-the-pipe-\($0).txt" }
        XCTAssertEqual(try GitStatus.ignored(names, in: root).count, names.count)
    }

    func testConflictsWinOverOtherChangesInTheSameFolder() {
        func entry(_ path: String, _ x: String, _ y: String) -> GitStatusEntry { GitStatusEntry(path: path, originalPath: nil, indexStatus: x, worktreeStatus: y) }
        let entries = [entry("src/a.ts", "U", "U"), entry("src/b.ts", " ", "M"), entry("other/c.ts", " ", "M")]
        XCTAssertEqual(FolderGit.marks(in: "", entries: entries, names: []), ["src": .conflict, "other": .inside])
        XCTAssertEqual(FolderGit.marks(in: "src/", entries: entries, names: []), ["a.ts": .conflict, "b.ts": .modified])
    }
}

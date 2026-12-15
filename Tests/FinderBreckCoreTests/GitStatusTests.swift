import XCTest
@testable import FinderBreckCore

final class GitStatusTests: XCTestCase {
    func testNullDelimitedNamesRenamesAndConflicts() throws {
        let data = Data("## main...origin/main [ahead 1]\0R  new\nname.txt\0old name.txt\0 M space name.txt\0?? untracked\tname\0UU conflict.txt\0".utf8)
        let result = try GitStatus.parse(data, root: URL(fileURLWithPath: "/fixture"))
        XCTAssertEqual(result.entries.count, 4)
        XCTAssertEqual(result.entries[0].path, "new\nname.txt")
        XCTAssertEqual(result.entries[0].originalPath, "old name.txt")
        XCTAssertEqual(result.entries[1].worktreeStatus, "M")
        XCTAssertEqual(result.entries[2].summary, "Untracked")
        XCTAssertTrue(result.entries[3].isConflict)
        XCTAssertThrowsError(try GitStatus.parse(Data("R  missing\0".utf8), root: result.root))
        XCTAssertThrowsError(try GitStatus.parse(Data("?? ../escape\0".utf8), root: result.root))
        XCTAssertThrowsError(try GitStatus.parse(Data("?? truncated".utf8), root: result.root))
    }
    func testRealRepositoryStatusDoesNotChangeIndexOrFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ arguments: [String]) throws {
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", root.path] + arguments
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0)
        }
        try git(["-c", "init.defaultBranch=main", "init", "--quiet"])
        let tracked = root.appendingPathComponent("staged.txt")
        try Data("staged".utf8).write(to: tracked); try git(["add", "--", "staged.txt"])
        try Data("working".utf8).write(to: tracked)
        try Data("untracked".utf8).write(to: root.appendingPathComponent("new\nfile.txt"))
        let index = root.appendingPathComponent(".git/index"), before = try Data(contentsOf: index)
        let result = try GitStatus.read(at: root.appendingPathComponent("sub"))
        XCTAssertEqual(result.root.resolvingSymlinksInPath(), root.resolvingSymlinksInPath())
        let staged = try XCTUnwrap(result.entries.first { $0.path == "staged.txt" })
        XCTAssertEqual(staged.indexStatus, "A"); XCTAssertEqual(staged.worktreeStatus, "M")
        XCTAssertTrue(result.entries.contains { $0.path == "new\nfile.txt" && $0.summary == "Untracked" })
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try String(contentsOf: tracked), "working")
        let control = GitReadControl(); control.cancel()
        XCTAssertThrowsError(try GitStatus.read(at: root, control: control))
    }

    func testStageLiteralPathDiffAndUnstageInNewRepository() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["init", "-q", root.path]
        try process.run(); process.waitUntilExit()
        for name in ["a[1]", "a1"] { try Data("original".utf8).write(to: root.appendingPathComponent(name)) }
        let before = try GitStatus.read(at: root)
        let entry = try XCTUnwrap(before.entries.first { $0.path == "a[1]" })
        try GitStatus.apply(.stage, entry: entry, snapshot: before)
        XCTAssertThrowsError(try GitStatus.apply(.stage, entry: entry, snapshot: before))
        let staged = try GitStatus.read(at: root)
        XCTAssertEqual(staged.entries.filter(\.canUnstage).map(\.path), ["a[1]"])
        let selected = try XCTUnwrap(staged.entries.first(where: \.canUnstage))
        XCTAssertTrue(try GitStatus.diff(entry: selected, snapshot: staged, staged: true).contains("+original"))
        try GitStatus.apply(.unstage, entry: selected, snapshot: staged)
        XCTAssertEqual(try GitStatus.read(at: root).entries, before.entries)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(entry.path)), Data("original".utf8))
    }
}

import XCTest
import Darwin
@testable import FinderBreckCore

final class AnalysisTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckAnalysis-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func testSHA256KnownVectorsAndLinkRefusal() throws {
        let file = root.appendingPathComponent("data"), link = root.appendingPathComponent("link")
        try Data("abc".utf8).write(to: file)
        XCTAssertEqual(try FileDigest.sha256(file), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        try Data().write(to: file)
        XCTAssertEqual(try FileDigest.sha256(file), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try FileDigest.sha256(link))
        XCTAssertThrowsError(try FileDigest.sha256(file, isCancelled: { true }))
    }
    func testAllChecksumAlgorithmsAcrossChunkBoundaryAndComparison() throws {
        let file = root.appendingPathComponent("vectors")
        // Independent Python hashlib vectors: abc, empty, and 1 MiB + 37 bytes.
        let vectors: [(Data, [ChecksumAlgorithm: String])] = [
            (Data("abc".utf8), [
                .md5: "900150983cd24fb0d6963f7d28e17f72",
                .sha1: "a9993e364706816aba3e25717850c26c9cd0d89d",
                .sha224: "23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7",
                .sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                .sha384: "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7",
                .sha512: "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
            ]),
            (Data(), [
                .md5: "d41d8cd98f00b204e9800998ecf8427e",
                .sha1: "da39a3ee5e6b4b0d3255bfef95601890afd80709",
                .sha224: "d14a028c2a3a2bc9476102bb288234c415a2b01f828ea62ac5b3e42f",
                .sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
                .sha384: "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b",
                .sha512: "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"
            ]),
            (Data(repeating: 97, count: 1024 * 1024 + 37), [
                .md5: "6593c270f6b97dfb6787d9b739244f6f",
                .sha1: "0281dc4a26829e9488563b014bbdca7257ab8fdd",
                .sha224: "c4127aadf35c0edbb85c8a293821b8a91896edd1bb1732b546634913",
                .sha256: "ca06ecf3f58d6d0d954d693ff5f4b8de02bab250286887ee0adc62417576be69",
                .sha384: "1c1deb07b17388575603830c724b7cb30c30bcb8089aca20a87fd33f61b069110a8260282268375a5e1feb343940be60",
                .sha512: "d60744a61734f180a5f9bc28acdb06007862ef9dee5cad5450a4fb0ada139af8a03b2aaf45f3390f0f7906da97a6963d988f3855f3a61ed21bb76d9c5efdc63c"
            ])
        ]
        for (bytes, expected) in vectors {
            try bytes.write(to: file)
            let results = try FileDigest.calculate(file)
            XCTAssertEqual(results.count, 6)
            for result in results {
                XCTAssertEqual(result.digest, expected[result.algorithm])
                XCTAssertTrue(result.matches(" \n" + result.digest.uppercased() + "\n"))
                XCTAssertTrue(result.matches(String(result.digest.prefix(16)) + "\n" + String(result.digest.dropFirst(16))))
                XCTAssertFalse(result.matches("0" + result.digest))
            }
        }
        XCTAssertEqual(try FileDigest.calculate(file, algorithms: [.sha512, .sha512]).count, 1)
        XCTAssertThrowsError(try FileDigest.calculate(root))
        var checks = 0
        XCTAssertThrowsError(try FileDigest.calculate(file, isCancelled: { checks += 1; return checks == 3 })) { XCTAssertTrue($0 is CancellationError) }
    }
    func testSizeIncludesHiddenAndCountsLinksWithoutFollowing() throws {
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 15).write(to: nested.appendingPathComponent("data"))
        try Data(repeating: 9, count: 5).write(to: root.appendingPathComponent(".hidden"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        let result = try FolderSize.browse(root)
        XCTAssertEqual(result.total.logicalBytes, 20); XCTAssertEqual(result.total.files, 2)
        XCTAssertEqual(result.total.folders, 1); XCTAssertEqual(result.total.links, 1)
        XCTAssertTrue(result.total.warnings.isEmpty)
        XCTAssertEqual(result.children.first?.url.lastPathComponent, "nested")
        XCTAssertTrue(result.children.first?.directory == true)
        XCTAssertFalse(result.children.first(where: { $0.url.lastPathComponent == "loop" })?.directory ?? true)
        XCTAssertThrowsError(try FolderSize.browse(root, isCancelled: { true }))
    }
    func testAllocatedSizeSparseHardLinksAndHiddenFiles() throws {
        let sparse = root.appendingPathComponent("sparse"), hardLink = root.appendingPathComponent("hard-link")
        FileManager.default.createFile(atPath: sparse.path, contents: nil)
        let handle = try FileHandle(forWritingTo: sparse)
        // A large hole avoids APFS eagerly allocating small file gaps.
        try handle.seek(toOffset: 128 * 1024 * 1024 - 1)
        try handle.write(contentsOf: Data([42])); try handle.close()
        try FileManager.default.linkItem(at: sparse, to: hardLink)
        let hidden = root.appendingPathComponent(".hidden")
        try Data(repeating: 7, count: 65536).write(to: hidden)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: sparse)
        func blocks(_ url: URL) throws -> Int64 {
            var value = stat()
            guard url.path.withCString({ lstat($0, &value) }) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            return value.st_blocks * 512
        }
        let result = try FolderSize.browse(root)
        XCTAssertEqual(result.total.logicalBytes, 256 * 1024 * 1024 + 65536)
        XCTAssertEqual(result.total.allocatedBytes, try 2 * blocks(sparse) + blocks(hidden))
        XCTAssertLessThan(result.total.allocatedBytes, result.total.logicalBytes)
        XCTAssertEqual(result.total.files, 3); XCTAssertEqual(result.total.links, 1)
        XCTAssertTrue(result.total.warnings.isEmpty)
        XCTAssertEqual(result.children.first(where: { $0.url.lastPathComponent == "sparse" })?.summary.allocatedBytes, try blocks(sparse))
    }
    func testChecksumRefusesDetectedMutation() throws {
        let file = root.appendingPathComponent("data")
        try Data(repeating: 8, count: 2 * 1024 * 1024).write(to: file)
        var checkpoints = 0
        XCTAssertThrowsError(try FileDigest.sha256(file, isCancelled: {
            checkpoints += 1
            if checkpoints == 3 { try? Data("changed".utf8).write(to: file) }
            return false
        }))
    }
}

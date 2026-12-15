import Foundation
import Darwin
import NativeArchive

public struct ArchiveInput: Sendable, Codable {
    public let url: URL
    public let stamp: FileStamp
}

public enum ZipArchive {
    public static func previewBundle(sources: [URL], destination: URL, name: String) throws -> OperationPlan {
        try FileSafety.validName(name)
        let filename = name.lowercased().hasSuffix(".zip") ? name : name + ".zip"
        let inputs = try sources.map { ArchiveInput(url: $0, stamp: try FileStamp(url: $0)) }
        let plan = OperationPlan(operations: [.bundleArchive(inputs: inputs, destination: destination.appendingPathComponent(filename))])
        try plan.validate(); return plan
    }
    static func validateBundle(_ inputs: [ArchiveInput], destination: URL) throws {
        guard !inputs.isEmpty else { throw FileEngineError.invalidDestination("Select at least one archive source.") }
        var names = Set<String>()
        for input in inputs {
            try validateSource(input.url)
            guard try FileStamp(url: input.url) == input.stamp else { throw FileEngineError.changedSource(input.url.path) }
            let name = input.url.lastPathComponent
            try FileSafety.validName(name)
            guard name.caseInsensitiveCompare("__MACOSX") != .orderedSame,
                  names.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
                throw FileEngineError.invalidDestination("Archive root names must be unique and cannot be __MACOSX: " + name)
            }
            if input.stamp.mode & S_IFMT == S_IFDIR {
                let root = FileSafety.canonical(input.url), target = FileSafety.canonical(destination)
                guard target != root, !target.hasPrefix(root == "/" ? "/" : root + "/") else { throw FileEngineError.recursiveOperation(destination.path) }
            }
        }
    }
    static func createBundle(_ inputs: [ArchiveInput], destination: URL) throws {
        try validateBundle(inputs, destination: destination)
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".FinderBreck-bundle-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        for input in inputs {
            try FileManager.default.copyItem(at: input.url, to: staging.appendingPathComponent(input.url.lastPathComponent))
        }
        try validateBundle(inputs, destination: destination)
        try create(source: staging, destination: destination, keepParent: false)
    }
    public static func preview(sources: [URL], destination: URL) throws -> OperationPlan {
        let plan = OperationPlan(operations: sources.map { .compress(source: $0, destination: destination.appendingPathComponent($0.lastPathComponent + ".zip")) })
        try plan.validate(); return plan
    }
    public static func previewExtraction(sources: [URL], destination: URL) throws -> OperationPlan {
        let plan = OperationPlan(operations: try sources.map {
            .extract(source: $0, destination: destination.appendingPathComponent($0.deletingPathExtension().lastPathComponent + " extracted"), sourceStamp: try FileStamp(url: $0))
        })
        try plan.validate(); return plan
    }
    static func extract(source: URL, destination: URL, expected: FileStamp, byteLimit: Int64 = 20 * 1024 * 1024 * 1024, entryLimit: Int32 = 100_000) throws {
        guard byteLimit >= 0, entryLimit > 0, expected.mode & S_IFMT == S_IFREG, try FileStamp(url: source) == expected else { throw FileEngineError.changedSource(source.path) }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".FinderBreck-extract-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: temporary) }
        var message = [CChar](repeating: 0, count: 1024)
        let status = source.path.withCString { input in temporary.path.withCString { staging in
            fb_extract_zip(input, staging, byteLimit, entryLimit, &message, message.count)
        } }
        guard status == 0 else { throw NSError(domain: "FinderBreck.Archive", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: message)]) }
        guard try FileStamp(url: source) == expected else { throw FileEngineError.changedSource(source.path) }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
    static func validateSource(_ source: URL) throws {
        let stamp = try FileStamp(url: source)
        guard stamp.mode & S_IFMT == S_IFREG || stamp.mode & S_IFMT == S_IFDIR else { throw FileEngineError.unsupportedItem(source.path) }
    }
    static func create(source: URL, destination: URL, keepParent: Bool = true) throws {
        try validateSource(source)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".FinderBreck-archive-" + UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let process = Process(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        let isDirectory = try FileEntry(url: source).isDirectory
        process.arguments = ["-c", "-k", "--sequesterRsrc"] + (keepParent && isDirectory ? ["--keepParent"] : []) + [source.path, temporary.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = errors
        try process.run()
        defer {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            try? errors.fileHandleForReading.close()
        }
        var diagnostic = Data()
        while let chunk = try errors.fileHandleForReading.read(upToCount: 8192), !chunk.isEmpty {
            if diagnostic.count < 16384 { diagnostic.append(chunk.prefix(16384 - diagnostic.count)) }
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw NSError(domain: "FinderBreck.Archive", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "ZIP creation failed: " + (String(data: diagnostic, encoding: .utf8) ?? "ditto failed")])
        }
        // Foundation move refuses a destination created after review. Staged output never overwrites it.
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}

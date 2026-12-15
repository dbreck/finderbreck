import Foundation

public struct ProcessEntry: Identifiable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let parentPID: Int32
    public let uid: UInt32
    public let cpuPercent: Double
    public let residentBytes: Int64
    public let state: String
    public let command: String
    public var name: String { (command as NSString).lastPathComponent }
}
public struct ProcessSnapshot: Sendable {
    public let capturedAt: Date
    public let entries: [ProcessEntry]
    public static func read() throws -> ProcessSnapshot {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axww", "-o", "pid=,ppid=,uid=,%cpu=,rss=,stat=,comm="]
        process.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = pipe
        try process.run()
        defer { if process.isRunning { process.terminate() }; process.waitUntilExit(); try? pipe.fileHandleForReading.close() }
        var data = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            guard data.count + chunk.count <= 8 * 1024 * 1024 else { throw failure("Process output exceeded 8 MiB.") }
            data.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw failure(String(decoding: data.prefix(4096), as: UTF8.self)) }
        return try parse(data)
    }
    public static func parse(_ data: Data) throws -> ProcessSnapshot {
        guard let text = String(data: data, encoding: .utf8) else { throw failure("Unsupported process-name encoding.") }
        var entries: [ProcessEntry] = [], pids = Set<Int32>()
        for line in text.split(separator: "\n") {
            let fields = line.split(maxSplits: 6, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 7, let pid = Int32(fields[0]), pid >= 0,
                  let parent = Int32(fields[1]), parent >= 0, let rawUID = Int64(fields[2]), rawUID >= Int64(Int32.min), rawUID <= Int64(UInt32.max),
                  let cpu = Double(fields[3]), cpu.isFinite, cpu >= 0,
                  let kib = Int64(fields[4]), kib >= 0, kib <= Int64.max / 1024,
                  pids.insert(pid).inserted, entries.count < 100_000 else { throw failure("Unrecognized process snapshot row.") }
            let command = fields[6].trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else { throw failure("Missing process name.") }
            // macOS ps prints special uid_t values such as nobody as signed -2.
            entries.append(ProcessEntry(pid: pid, parentPID: parent, uid: UInt32(truncatingIfNeeded: rawUID), cpuPercent: cpu, residentBytes: kib * 1024, state: String(fields[5]), command: command))
        }
        return ProcessSnapshot(capturedAt: Date(), entries: entries)
    }
    private static func failure(_ message: String) -> NSError { NSError(domain: "FinderBreck.Processes", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}

import Foundation

public struct GitStatusEntry: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let path: String
    public let originalPath: String?
    public let indexStatus: String
    public let worktreeStatus: String
    public var canStage: Bool {
        !isConflict && originalPath == nil && !path.hasSuffix("/") && ["?", "M", "D", "T"].contains(worktreeStatus)
    }
    public var canUnstage: Bool {
        !isConflict && originalPath == nil && ["A", "M", "D", "T"].contains(indexStatus)
    }
    public var isConflict: Bool { ["DD", "AU", "UD", "UA", "DU", "AA", "UU"].contains(indexStatus + worktreeStatus) }
    public var summary: String {
        if isConflict { return "Conflict (" + indexStatus + worktreeStatus + ")" }
        if indexStatus == "?" { return "Untracked" }
        func label(_ value: String) -> String { [" ": "Unchanged", "M": "Modified", "A": "Added", "D": "Deleted", "R": "Renamed", "C": "Copied", "T": "Type changed", "!": "Ignored"][value] ?? value }
        return "Staged: " + label(indexStatus) + " · Working tree: " + label(worktreeStatus)
    }
}
public struct GitStatusSnapshot: Sendable {
    public let root: URL
    public let branch: String
    public let entries: [GitStatusEntry]
}
public final class GitReadControl: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    public init() {}
    public func cancel() { lock.lock(); defer { lock.unlock() }; cancelled = true; if let process, process.isRunning { process.terminate() } }
    func start(_ process: Process) throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw CancellationError() }
        self.process = process
        do { try process.run() } catch { self.process = nil; throw error }
    }
    func finish() { lock.lock(); process = nil; lock.unlock() }
    fileprivate func check() throws { lock.lock(); defer { lock.unlock() }; if cancelled { throw CancellationError() } }
}
public enum GitStatus {
    public static func read(at directory: URL, control: GitReadControl = GitReadControl()) throws -> GitStatusSnapshot {
        var rootData = try run(directory: directory, arguments: ["rev-parse", "--show-toplevel"], control: control)
        if rootData.last == 10 { rootData.removeLast() }
        guard let path = String(data: rootData, encoding: .utf8), path.hasPrefix("/"), !path.contains("\0") else { throw failure("Unsupported repository path") }
        let root = URL(fileURLWithPath: path)
        let data = try run(directory: root, arguments: ["status", "--porcelain=v1", "-z", "--branch", "--untracked-files=normal", "--ignore-submodules=all"], control: control)
        return try parse(data, root: root)
    }
    public enum Action: String { case stage = "Stage", unstage = "Unstage" }

    /// Change only the literal reviewed path. Never reset worktree contents.
    public static func apply(_ action: Action, entry: GitStatusEntry, snapshot: GitStatusSnapshot) throws {
        let current = try read(at: snapshot.root)
        guard current.root == snapshot.root, current.branch == snapshot.branch,
              snapshot.entries.contains(entry), current.entries.contains(entry),
              action == .stage ? entry.canStage : entry.canUnstage else {
            throw failure("Status changed or this action is unavailable. Refresh Git Status.")
        }
        let command = action == .stage ? ["add", "--"] : ["reset", "-q", "--"]
        _ = try run(directory: current.root, arguments: ["--literal-pathspecs"] + command + [entry.path], control: GitReadControl())
    }

    public static func diff(entry: GitStatusEntry, snapshot: GitStatusSnapshot, staged: Bool) throws -> String {
        guard snapshot.entries.contains(entry) else { throw failure("Refresh Git Status.") }
        let args = ["--literal-pathspecs", "diff", "--no-ext-diff", "--no-textconv", "--no-color"]
            + (staged ? ["--cached"] : []) + ["--", entry.path]
        return String(decoding: try run(directory: snapshot.root, arguments: args, control: GitReadControl()), as: UTF8.self)
    }

    public static func parse(_ data: Data, root: URL) throws -> GitStatusSnapshot {
        guard data.isEmpty || data.last == 0 else { throw failure("Truncated Git status") }
        let records = data.split(separator: 0, omittingEmptySubsequences: false)
        var branch = "", entries: [GitStatusEntry] = [], index = 0
        func path(_ bytes: Data.SubSequence) throws -> String {
            guard let value = String(data: bytes, encoding: .utf8), !value.isEmpty, !value.hasPrefix("/"), !value.split(separator: "/").contains("..") else { throw failure("Unsupported Git filename") }
            return value
        }
        while index < records.count {
            let record = records[index]; index += 1
            if record.isEmpty { continue }
            if record.starts(with: [35,35,32]) {
                guard let value = String(data: record.dropFirst(3), encoding: .utf8) else { throw failure("Unsupported branch name") }
                branch = value; continue
            }
            let bytes = Array(record.prefix(3))
            guard bytes.count == 3, bytes[2] == 32 else { throw failure("Unrecognized Git status record") }
            let x = String(UnicodeScalar(bytes[0])), y = String(UnicodeScalar(bytes[1]))
            guard " MADRCUT?!".contains(x), " MADRCUT?!".contains(y) else { throw failure("Unknown Git status") }
            let destination = try path(record.dropFirst(3))
            var original: String?
            if [x,y].contains("R") || [x,y].contains("C") {
                guard index < records.count else { throw failure("Truncated rename record") }
                original = try path(records[index]); index += 1
            }
            guard entries.count < 10_000 else { throw failure("Status exceeds 10,000 entries") }
            entries.append(GitStatusEntry(path: destination, originalPath: original, indexStatus: x, worktreeStatus: y))
        }
        return GitStatusSnapshot(root: root, branch: branch, entries: entries)
    }
    /// The names in `directory` that its ignore rules cover.
    static func ignored(_ names: [String], in directory: URL) throws -> [String] {
        guard !names.isEmpty else { return [] }
        let input = Data(names.map { "./" + $0 }.joined(separator: "\0").utf8)
        // Exit status 1 means that nothing is ignored.
        let output = try run(directory: directory, arguments: ["check-ignore", "-z", "--stdin"], control: GitReadControl(), input: input, accepting: [0, 1])
        return output.split(separator: 0).map { String(decoding: $0.dropFirst(2), as: UTF8.self) }
    }
    private static func run(directory: URL, arguments: [String], control: GitReadControl, input: Data? = nil, accepting: Set<Int32> = [0]) throws -> Data {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", directory.path] + arguments
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment["GIT_TERMINAL_PROMPT"] = "0"; environment["GIT_OPTIONAL_LOCKS"] = "0"
        process.environment = environment
        process.standardOutput = pipe; process.standardError = pipe; process.standardInput = FileHandle.nullDevice
        let feed = input.map { _ in Pipe() }
        if let feed {
            process.standardInput = feed
            // Git may exit before reading everything. That must be an error here, not a signal that ends the app.
            _ = fcntl(feed.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        }
        try control.start(process)
        // Written from another thread: a large list would otherwise fill one pipe while Git waits on the other.
        if let feed, let input { DispatchQueue.global(qos: .utility).async { try? feed.fileHandleForWriting.write(contentsOf: input); try? feed.fileHandleForWriting.close() } }
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit(); control.finish(); try? pipe.fileHandleForReading.close()
        }
        var output = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            try control.check()
            guard output.count + chunk.count <= 8 * 1024 * 1024 else { throw failure("Git output exceeded 8 MiB") }
            output.append(chunk)
        }
        process.waitUntilExit(); try control.check()
        guard process.terminationReason == .exit, accepting.contains(process.terminationStatus) else {
            throw failure(String(decoding: output.prefix(8192), as: UTF8.self))
        }
        return output
    }
    private static func failure(_ message: String) -> NSError { NSError(domain: "FinderBreck.Git", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}

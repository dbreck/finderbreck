import Foundation
import Observation

public enum ConflictPolicy: String, CaseIterable, Sendable { case stop = "Stop on conflict", skip = "Skip existing", keepBoth = "Keep both", replace = "Replace files (old to Trash)" }

public struct TransferPreview: Sendable {
    public let plan: OperationPlan
    public let skipped: [URL]
    public static func make(sources: [URL], destination: URL, move: Bool, policy: ConflictPolicy, overrides: [String: ConflictPolicy] = [:]) throws -> Self {
        var operations: [FileOperation] = [], skipped: [URL] = []
        var resolvedOverrides: [String: ConflictPolicy] = [:]
        for path in overrides.keys.sorted() {
            let key = FileSafety.targetKey(URL(fileURLWithPath: path)), choice = overrides[path]!
            if let existing = resolvedOverrides[key], existing != choice { throw FileEngineError.duplicateSource(path) }
            resolvedOverrides[key] = choice
        }
        var reserved = Set<String>()
        for source in sources {
            guard source.isFileURL, destination.isFileURL else { throw FileEngineError.invalidDestination(destination.path) }
            var target = destination.appendingPathComponent(source.lastPathComponent)
            let collision = FileSafety.exists(target) || reserved.contains(FileSafety.targetKey(target))
            if collision {
                switch resolvedOverrides[FileSafety.targetKey(source)] ?? policy {
                case .stop: throw FileEngineError.destinationExists(target.path)
                case .skip: skipped.append(source); continue
                case .replace:
                    guard !move, !reserved.contains(FileSafety.targetKey(target)) else {
                        throw NSError(domain: "FinderBreck.Transfer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Replacement is available for copies only, and each destination can be replaced once per plan."])
                    }
                    let operation = FileOperation.replace(source: source, destination: target, sourceStamp: try FileStamp(url: source), destinationStamp: try FileStamp(url: target))
                    try OperationPlan(operations: [operation]).validate()
                    reserved.insert(FileSafety.targetKey(target)); operations.append(operation); continue
                case .keepBoth:
                    let ext = source.pathExtension
                    let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
                    var number = 2
                    repeat {
                        target = destination.appendingPathComponent("\(stem) \(number)" + (ext.isEmpty ? "" : ".\(ext)"))
                        number += 1
                    } while FileSafety.exists(target) || reserved.contains(FileSafety.targetKey(target))
                }
            }
            reserved.insert(FileSafety.targetKey(target))
            operations.append(move ? .move(source: source, destination: target) : .copy(source: source, destination: target))
        }
        let plan = OperationPlan(operations: operations)
        try plan.validate()
        return Self(plan: plan, skipped: skipped)
    }
}

public enum QueueItemState: String, Sendable, Codable { case pending, running, completed, failed, cancelled }
@Observable @MainActor public final class TransferJob: Identifiable {
    public let id = UUID()
    public let label: String
    public let plan: OperationPlan
    public var states: [QueueItemState]
    public var errors: [Int: String] = [:]
    public var paused = false
    public var cancelRequested = false
    public var finished = false { didSet { if finished { let ready = waiting; waiting = []; for one in ready { one.resume() } } } }
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Returns when the job has run, failed or been cancelled. True when every item completed.
    @discardableResult public func completion() async -> Bool {
        if !finished { await withCheckedContinuation { waiting.append($0) } }
        return states.allSatisfy { $0 == .completed }
    }
    /// Runs beside a long copy instead of waiting for it.
    @ObservationIgnored var quick = false
    public var undoOperations: [FileOperation] = []
    public var undoSubmitted = false
    public var retrySubmitted = false
    public var recovered = false
    public var estimatedCopyBytes: Int64?
    public var estimating = false
    @ObservationIgnored var estimated = false
    public var bytesCopied: Int64 = 0
    public var copyingPath = ""
    @ObservationIgnored var copyControl: CopyControl?
    public var canRetry: Bool { finished && !retrySubmitted && states.contains { $0 != .completed } }
    public var completedCount: Int { states.filter { $0 == .completed }.count }
    public init(plan: OperationPlan, label: String) {
        self.plan = plan; self.label = label; states = plan.operations.map { _ in .pending }
    }
}

/// Transfers run one at a time, in order. Quick actions (rename, new folder, tags, Trash) have their own line, so they
/// don't wait for a long copy unless they touch the same files.
/// Copy pause/cancel is cooperative at native copy callbacks; moves and other non-copy operations finish their current top-level item.
/// Retains successful, failed and unstarted items separately; does not promise rollback.
@Observable @MainActor public final class TransferQueue {
    public private(set) var jobs: [TransferJob] = []
    public private(set) var working = false
    public var hasPending: Bool { jobs.contains { !$0.finished } }
    @ObservationIgnored private var draining: Set<Bool> = []
    @ObservationIgnored private var running = 0 { didSet { if working != (running > 0) { working = running > 0 } } }
    public private(set) var persistenceError: String?
    @ObservationIgnored private let journalURL: URL?
    @ObservationIgnored private var invalidJournal = false
    public init(journalURL: URL? = nil) {
        self.journalURL = journalURL
        guard let journalURL, FileManager.default.fileExists(atPath: journalURL.path) else { return }
        do {
            let journal = try JSONDecoder().decode(QueueJournal.self, from: Data(contentsOf: journalURL))
            guard journal.version == 1, journal.jobs.allSatisfy({ $0.states.count == $0.plan.operations.count }) else {
                throw NSError(domain: "FinderBreck.Queue", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported or inconsistent queue journal"])
            }
            jobs = journal.jobs.map { saved in
                let job = TransferJob(plan: saved.plan, label: saved.label)
                job.states = saved.states; job.errors = saved.errors
                job.undoOperations = saved.undoOperations; job.undoSubmitted = saved.undoSubmitted
                job.retrySubmitted = saved.retrySubmitted; job.cancelRequested = saved.cancelRequested
                job.finished = true; job.recovered = true
                job.bytesCopied = saved.bytesCopied ?? 0; job.estimatedCopyBytes = saved.estimatedCopyBytes
                if !saved.finished {
                    for index in job.states.indices where job.states[index] != .completed && job.states[index] != .cancelled {
                        job.states[index] = .failed
                        job.errors[index] = "Interrupted before a durable completion record. Inspect source and destination before retrying; the operation may already have changed files."
                    }
                }
                return job
            }
        } catch {
            invalidJournal = true
            persistenceError = "Queue history could not be read. No recovered work will run. Preserve and inspect \(journalURL.path): \(error.localizedDescription)"
        }
    }
    @discardableResult private func persist() -> Bool {
        guard let journalURL else { return true }
        guard !invalidJournal else { return false }
        do {
            let parent = journalURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(QueueJournal(version: 1, jobs: jobs.map(QueueJobRecord.init)))
            try data.write(to: journalURL, options: .atomic)
            persistenceError = nil; lastSaved = .now
            return true
        } catch {
            persistenceError = "Queue journal could not be saved. Further operations stopped: \(error.localizedDescription)"
            return false
        }
    }

    @ObservationIgnored private var lastSaved: ContinuousClock.Instant?
    /// Saving costs time in proportion to the whole history, so a job with thousands of items records progress a few
    /// times a second. Recovery already treats every item without a completion record as uncertain.
    private func persistProgress() -> Bool {
        if let lastSaved, lastSaved.duration(to: .now) < .milliseconds(250) { return true }
        return persist()
    }
    /// Old receipts stop being useful long before they stop slowing down every save.
    private func trimHistory() {
        let finished = jobs.filter(\.finished)
        guard finished.count > 100 else { return }
        let old = Set(finished.prefix(finished.count - 100).map(\.id))
        jobs.removeAll { old.contains($0.id) }
    }

    @discardableResult public func enqueue(_ plan: OperationPlan, label: String, paused: Bool = false) -> TransferJob {
        let job = TransferJob(plan: plan, label: label); job.paused = paused
        let ahead = jobs.filter { !$0.finished && !$0.quick }
        job.quick = !paused && plan.isQuick && !ahead.contains { $0.plan.touches(plan) }
        trimHistory(); jobs.append(job); persist(); drain(job.quick); return job
    }
    public func togglePause(_ job: TransferJob) { guard !job.finished else { return }; job.paused.toggle(); job.copyControl?.setPaused(job.paused); persist(); drain(job.quick) }
    public func cancel(_ job: TransferJob) {
        guard !job.finished else { return }
        job.cancelRequested = true; job.paused = false; job.copyControl?.cancel()
        for index in job.states.indices where job.states[index] == .pending { job.states[index] = .cancelled }
        if !job.states.contains(.running) { job.finished = true }
        persist(); drain(job.quick)
    }
    @discardableResult public func undoMoves(_ job: TransferJob) -> TransferJob? {
        guard job.finished, !job.undoSubmitted, !job.undoOperations.isEmpty else { return nil }
        job.undoSubmitted = true
        return enqueue(OperationPlan(operations: job.undoOperations.reversed()), label: job.label.hasPrefix("Undo: ") ? "Redo: " + job.label.dropFirst(6) : "Undo: " + (job.label.hasPrefix("Redo: ") ? String(job.label.dropFirst(6)) : job.label))
    }
    @discardableResult public func retryRemaining(_ job: TransferJob) -> TransferJob? {
        guard job.canRetry else { return nil }
        let operations = job.plan.operations.enumerated().compactMap { index, operation in
            job.states[index] == .completed ? nil : operation
        }
        guard !operations.isEmpty else { return nil }
        job.retrySubmitted = true
        return enqueue(OperationPlan(operations: operations), label: "Retry: " + job.label)
    }
    public func clearFinished() { jobs.removeAll { $0.finished }; persist() }
    private func drain(_ quick: Bool) {
        guard draining.insert(quick).inserted else { return }
        Task {
            defer { draining.remove(quick); persist() }
            while let job = jobs.first(where: { !$0.finished && $0.quick == quick }) {
                if !job.states.contains(.pending) && !job.states.contains(.running) { job.finished = true; continue }
                guard !job.paused else { return }
                if !job.estimated {
                    job.estimating = true
                    let plan = job.plan, control = CopyControl()
                    job.copyControl = control
                    let total = await Task.detached(priority: .utility) {
                        try? CopyEstimate.bytes(in: plan, isCancelled: { !control.checkpoint() })
                    }.value
                    job.copyControl = nil; job.estimating = false; job.estimated = true
                    job.estimatedCopyBytes = total
                    if job.cancelRequested { job.finished = true; continue }
                    guard !job.paused else { return }
                }
                if job.states.allSatisfy({ $0 == .pending }) {
                    let plan = job.plan
                    let failure = await Task.detached { () -> String? in
                        do { try plan.validate(); return nil } catch { return error.localizedDescription }
                    }.value
                    if job.cancelRequested { job.finished = true; continue }
                    if let failure {
                        for i in job.states.indices { job.states[i] = .failed; job.errors[i] = failure }
                        job.finished = true; continue
                    }
                }
                if job.cancelRequested { job.finished = true; continue }
                guard !job.paused else { return }
                guard let index = job.states.firstIndex(of: .pending) else { job.finished = true; continue }
                job.states[index] = .running
                // The job is always on record before its first change.
                guard index == 0 ? persist() : persistProgress() else {
                    job.states[index] = .failed; job.errors[index] = persistenceError ?? "Queue persistence failed"
                    job.finished = true
                    continue
                }
                running += 1
                let operation = job.plan.operations[index]
                let baseBytes = job.bytesCopied
                let control = CopyControl(minimumReportInterval: 0.05) { [weak job] bytes, path in
                    Task { @MainActor in
                        guard let job, !job.finished else { return }
                        job.bytesCopied = max(job.bytesCopied, baseBytes + bytes); job.copyingPath = path
                    }
                }
                job.copyControl = control
                let result = await Task.detached(priority: .userInitiated) { () -> (String?, FileOperation?) in
                    do {
                        let receipts = try OperationPlan(operations: [operation]).execute(control: control)
                        return (nil, receipts.first)
                    } catch { return (error.localizedDescription, nil) }
                }.value
                running -= 1; job.copyControl = nil
                job.bytesCopied = max(job.bytesCopied, baseBytes + control.bytesCopied)
                if let failure = result.0 {
                    job.states[index] = control.isCancelled ? .cancelled : .failed; job.errors[index] = failure
                    // Stop after an I/O failure. Remaining entries are explicitly unstarted.
                    job.finished = true
                } else {
                    job.states[index] = .completed
                    if let undo = result.1 { job.undoOperations.append(undo) }
                }
                if job.finished || !job.states.contains(.pending) { persist() } else { _ = persistProgress() }
            }
        }
    }
}

struct QueueJournal: Codable {
    let version: Int
    let jobs: [QueueJobRecord]
}
struct QueueJobRecord: Codable {
    let label: String
    let plan: OperationPlan
    let states: [QueueItemState]
    let errors: [Int: String]
    let finished: Bool
    let cancelRequested: Bool
    let undoOperations: [FileOperation]
    let undoSubmitted: Bool
    let retrySubmitted: Bool
    let bytesCopied: Int64?
    let estimatedCopyBytes: Int64?
    @MainActor init(_ job: TransferJob) {
        label = job.label; plan = job.plan; states = job.states; errors = job.errors
        finished = job.finished; cancelRequested = job.cancelRequested
        undoOperations = job.undoOperations; undoSubmitted = job.undoSubmitted; retrySubmitted = job.retrySubmitted
        bytesCopied = job.bytesCopied; estimatedCopyBytes = job.estimatedCopyBytes
    }
}

extension OperationPlan {
    /// Nothing here copies data, however large the files are.
    var isQuick: Bool {
        operations.allSatisfy { operation in
            switch operation {
            case .rename, .createDirectory, .createFile, .setTags, .setPermissions, .trash, .symbolicLink, .alias: return true
            case .move(let source, let destination), .undoMove(let source, let destination, _): return Self.sameVolume(source, destination)
            default: return false
            }
        }
    }
    private static func sameVolume(_ source: URL, _ destination: URL) -> Bool {
        var from = stat(), to = stat()
        return lstat(source.path, &from) == 0 && stat(destination.deletingLastPathComponent().path, &to) == 0 && from.st_dev == to.st_dev
    }
    private var paths: [String] { operations.flatMap { [$0.source?.path, $0.destination.path].compactMap { $0 } } }
    /// True when either plan works on, inside or around a path the other uses.
    func touches(_ other: OperationPlan) -> Bool {
        let theirs = other.paths
        return paths.contains { mine in theirs.contains { $0 == mine || $0.hasPrefix(mine + "/") || mine.hasPrefix($0 + "/") } }
    }
}

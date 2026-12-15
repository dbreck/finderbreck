import Foundation
import NativeCopy

/// Shared only by the main actor and the serial copy worker. The condition protects
/// pause/cancel and counters; observer calls run outside its lock on the worker.
public final class CopyControl: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false
    private var cancelled = false
    private var perPath: [String: Int64] = [:]
    private var total: Int64 = 0
    private var lastReport: TimeInterval = 0
    private let minimumReportInterval: TimeInterval
    private let observer: @Sendable (Int64, String) -> Void
    public init(minimumReportInterval: TimeInterval = 0, observer: @escaping @Sendable (Int64, String) -> Void = { _, _ in }) { self.minimumReportInterval = minimumReportInterval; self.observer = observer }
    public func setPaused(_ value: Bool) { condition.lock(); paused = value; condition.broadcast(); condition.unlock() }
    public func cancel() { condition.lock(); cancelled = true; condition.broadcast(); condition.unlock() }
    public var bytesCopied: Int64 { condition.lock(); defer { condition.unlock() }; return total }
    public var isCancelled: Bool { condition.lock(); defer { condition.unlock() }; return cancelled }
    @discardableResult func checkpoint(path: String = "", bytes: Int64 = -1) -> Bool {
        condition.lock()
        if bytes >= 0 {
            let previous = perPath[path] ?? 0
            if bytes > previous { total += bytes - previous; perPath[path] = bytes }
        }
        let count = total
        let now = ProcessInfo.processInfo.systemUptime
        let report = bytes >= 0 && now - lastReport >= minimumReportInterval
        if report { lastReport = now }
        condition.unlock()
        if report { observer(count, path) }
        condition.lock(); defer { condition.unlock() }
        while paused && !cancelled { condition.wait() }
        return !cancelled
    }
}

public enum ControlledCopy {
    /// Copies data and native metadata, without cloning or following symlinks.
    /// Pause/cancel are cooperative at copyfile callbacks. Partial destinations remain
    /// on cancellation/error; callers must not treat them as completed copies.
    public static func copy(source: URL, destination: URL, control: CopyControl) throws {
        guard control.checkpoint() else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ECANCELED)) }
        let context = Unmanaged.passUnretained(control).toOpaque()
        let error = source.path.withCString { from in destination.path.withCString { to in
            fb_copy(from, to, context) { opaque, path, bytes in
                guard let opaque else { return 1 }
                let control = Unmanaged<CopyControl>.fromOpaque(opaque).takeUnretainedValue()
                return control.checkpoint(path: path.map { String(cString: $0) } ?? "", bytes: bytes) ? 0 : 1
            }
        } }
        guard error == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(error), userInfo: [NSFilePathErrorKey: destination.path]) }
    }
}

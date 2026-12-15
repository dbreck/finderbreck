import Foundation

public enum CopyEstimate {
    /// Data-fork bytes only. Returns nil for incomplete scans or plans with no copies.
    /// This is a preflight estimate, not a filesystem snapshot or storage requirement.
    public static func bytes(in plan: OperationPlan, isCancelled: () -> Bool = { false }) throws -> Int64? {
        var total: Int64 = 0, found = false
        for operation in plan.operations {
            if isCancelled() { throw CancellationError() }
            let source: URL
            switch operation {
            case .copy(let url, _), .replace(let url, _, _, _): source = url
            default: continue
            }
            found = true
            let size = try FolderSize.measure(source, isCancelled: isCancelled)
            guard size.warnings.isEmpty else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(size.logicalBytes)
            guard !overflow else { return nil }
            total = sum
        }
        return found ? total : nil
    }
}

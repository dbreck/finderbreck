import XCTest
import AppKit
import SwiftUI
@testable import FinderBreck

/// Measures main-thread CPU per interaction in a real hosted window.
/// Opt-in: FINDERBRECK_PERF_DIR=/path swift test --filter InteractionCostProbe
@MainActor
final class InteractionCostProbe: XCTestCase {
    private func threadCPU() -> Double {
        var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1_000_000
    }
    private func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    private func find<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        var out: [T] = []; if let m = root as? T { out.append(m) }
        for s in root.subviews { out += find(type, in: s) }
        return out
    }
    private func cost(_ label: String, runs: Int = 8, settle: TimeInterval = 0.18, _ body: (Int) -> Void) {
        var samples: [Double] = []
        for i in 0..<runs {
            let start = threadCPU(); body(i); pump(settle)
            samples.append(threadCPU() - start)
        }
        samples.sort()
        print(String(format: "PERF %@: median %.1f ms, worst %.1f ms", label.padding(toLength: 34, withPad: " ", startingAt: 0), samples[samples.count / 2], samples.last!))
    }

    func testInteractionCost() throws {
        guard let dir = ProcessInfo.processInfo.environment["FINDERBRECK_PERF_DIR"] else { throw XCTSkip("Set FINDERBRECK_PERF_DIR") }
        _ = NSApplication.shared
        let prefs = UserDefaults(suiteName: NSTemporaryDirectory() + "FinderBreckPerf-\(UUID().uuidString)")!
        let folder = URL(fileURLWithPath: dir)

        var t0 = Date()
        let solo = BrowserTab(folder)
        while solo.loading { pump(0.002) }
        print(String(format: "PERF load folder (%d items): %.0f ms", solo.items.count, Date().timeIntervalSince(t0) * 1000))
        t0 = Date(); for _ in 0..<5 { _ = solo.visible.count }
        print(String(format: "PERF one read of `visible`: %.1f ms", Date().timeIntervalSince(t0) * 1000 / 5))

        let workspace = Workspace(preferences: prefs, startPath: folder)
        workspace.dual = false; workspace.inspector = false; workspace.left.tab.viewMode = .list
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 1440, height: 900), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: BrowserWindow(workspace: workspace))
        window.contentView = host; window.makeKeyAndOrderFront(nil)
        pump(1.5)

        for mode in [BrowserViewMode.list, .columns, .icons] {
            // Choosing a folder in Column View moves into it, so start each view from the same place.
            workspace.left.tab.navigate(folder); workspace.left.tab.viewMode = mode; pump(1.2)
            let tab = workspace.left.tab
            let ordered = tab.visible.map(\.url)
            switch mode {
            case .list:
                let table = try XCTUnwrap(find(FileTable.self, in: host).first)
                cost("list: select next row") { table.selectRowIndexes(IndexSet(integer: 3 + $0), byExtendingSelection: false) }
            case .columns:
                let table = try XCTUnwrap(find(ColumnTableView.self, in: host).last)
                cost("columns: select next row") { table.selectRowIndexes(IndexSet(integer: 3 + $0), byExtendingSelection: false) }
            case .icons:
                cost("icons: select next item") { tab.selection = [ordered[3 + $0]] }
            }
            cost("\(mode.rawValue.lowercased()): filter keystroke") { tab.filter = ["2", "20", "202", "2026", "202", "20", "2", ""][$0 % 8] }
            cost("\(mode.rawValue.lowercased()): app switch refresh", runs: 4, settle: 0.7) { _ in workspace.recheck() }
        }
        window.orderOut(nil)
    }
}

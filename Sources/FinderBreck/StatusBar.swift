import SwiftUI
import AppKit
import FinderBreckCore

/// What is running, what kind of project this is, and the last thing that happened.
struct StatusBar: View {
    let workspace: Workspace
    @State private var project: FolderProjectContext?

    var body: some View {
        let tab = workspace.active.tab
        HStack(spacing: zoomed(8)) {
            activity
            if let git = tab.git { gitChip(git) }
            if let site = project?.wordpress { siteChip(site) }
            if let node = project?.node { scriptsChip(node) }
            Spacer(minLength: zoomed(8))
            lastAction
            if ViewOptions.shared.zoom != 1 {
                Button { ViewOptions.shared.zoom = 1 } label: { Text(ViewOptions.shared.zoomLabel).monospacedDigit().statusChip() }
                    .buttonStyle(.press).help("Back to 100% (⌘0)").accessibilityLabel("Zoom \(ViewOptions.shared.zoomLabel). Reset to 100%")
            }
            Button { workspace.showingPalette = true } label: {
                Text("⌘K").font(.ui(10, weight: .semibold, design: .monospaced)).skeuoKeycap()
            }
            .buttonStyle(.press)
            .help("Jump to a folder or run a command (⌘K)")
            .accessibilityLabel("Jump to a folder or run a command")
        }
        .font(.ui(11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, zoomed(12))
        .frame(height: zoomed(30))
        .background(.bar)
        .task(id: "\(tab.url.path)|\(tab.reloadRevision)") {
            let folder = tab.url
            let found = await Task.detached(priority: .utility) { ProjectContextDetector.detect(at: folder) }.value
            if !Task.isCancelled, project != found { project = found }
        }
    }

    @ViewBuilder private var activity: some View {
        if let job = workspace.transfers.jobs.first(where: { !$0.finished }) {
            Button { workspace.present(.queue) } label: {
                HStack(spacing: zoomed(6)) {
                    SkeuoStatusLED(color: .orange)
                    Text(job.paused ? "\(job.label) paused" : job.label).lineLimit(1)
                    if let total = job.estimatedCopyBytes, total > 0 {
                        ProgressView(value: Double(min(job.bytesCopied, total)), total: Double(total)).progressViewStyle(.linear).frame(width: zoomed(90))
                    } else { Text("\(job.completedCount) of \(job.states.count)").monospacedDigit() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .help("Show the transfer queue")
        } else {
            HStack(spacing: zoomed(6)) {
                SkeuoStatusLED(color: .green)
                Text(project?.diskFreeLabel ?? "Ready").lineLimit(1)
            }
            .layoutPriority(-1)
        }
    }

    private func gitChip(_ git: FolderGitState) -> some View {
        Button { workspace.present(.git(git.root)) } label: {
            HStack(spacing: zoomed(4)) {
                Image(systemName: "arrow.triangle.branch").font(.ui(10))
                Text(git.branch).lineLimit(1)
                if git.changedCount > 0 {
                    Text("\(git.changedCount)")
                        .font(.ui(9.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .background(AppTheme.shared.accentColor.opacity(0.25), in: .rect(cornerRadius: 3))
                        .foregroundStyle(AppTheme.shared.accentColor)
                }
            }
            .statusChip()
        }
        .buttonStyle(.press)
        .help("\(git.root.lastPathComponent): \(git.changedCount == 1 ? "1 changed file" : "\(git.changedCount) changed files"). Click for status and diffs.")
    }

    private func siteChip(_ site: WordPressContext) -> some View {
        Menu {
            ForEach(site.quickJumps, id: \.url) { jump in Button(jump.label) { workspace.visit(jump.url) } }
        } label: {
            HStack(spacing: zoomed(4)) {
                Image(systemName: "globe").font(.ui(10)).foregroundStyle(AppTheme.shared.accentColor)
                Text("WP · \(site.siteName)").lineLimit(1)
            }
            .statusChip()
        }
        .statusMenu()
        .help("Jump around this WordPress site")
    }

    private func scriptsChip(_ node: NodeContext) -> some View {
        Menu {
            Section("Run in the terminal") {
                ForEach(node.scripts, id: \.self) { script in Button(script) { workspace.runInTerminal("\(node.manager) run \(PathFormatter.shellEscape(script))", at: node.root) } }
            }
            Button("\(node.manager) install") { workspace.runInTerminal("\(node.manager) install", at: node.root) }
            Divider()
            Button("Show package.json") { workspace.reveal([node.root.appendingPathComponent("package.json")], newTab: false) }
        } label: {
            HStack(spacing: zoomed(4)) {
                Image(systemName: "play.fill").font(.ui(8.5)).foregroundStyle(AppTheme.shared.accentColor)
                Text(node.manager).lineLimit(1)
            }
            .statusChip()
        }
        .statusMenu()
        .help("Run a script from \(PathFormatter.format(node.root, as: .tilde))/package.json")
    }

    @ViewBuilder private var lastAction: some View {
        if let last = workspace.operationLog.first {
            Text(last).lineLimit(1).truncationMode(.middle).help(workspace.operationLog.prefix(12).joined(separator: "\n"))
            if let job = workspace.lastChange, job.canUndo {
                Button { workspace.undo(job) } label: { Text("Undo").foregroundStyle(.primary).statusChip() }
                    .buttonStyle(.press).help("Undo \(job.action) (⌘Z)")
            }
        }
    }
}

private extension View {
    func statusChip() -> some View {
        padding(.horizontal, zoomed(8)).frame(height: zoomed(20)).skeuoRaised(cornerRadius: 5)
    }
    func statusMenu() -> some View {
        menuStyle(.button).buttonStyle(.press).menuIndicator(.hidden).fixedSize()
    }
}

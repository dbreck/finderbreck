import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct OpenWithRequest: Identifiable { let id = UUID(); let urls: [URL] }
struct OpenWithSheet: View {
    let request: OpenWithRequest
    @Environment(\.dismiss) private var dismiss
    @State private var applications: [URL] = []
    @State private var selected: URL?
    @State private var defaultApplication: URL?
    @State private var loading = true
    @State private var opening = false
    @State private var error: String?
    private func name(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.deletingPathExtension().lastPathComponent
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open With").font(.title2.bold())
            Text(request.urls.count == 1 ? request.urls[0].lastPathComponent : "\(request.urls.count) selected items").textSelection(.enabled)
            Text("Applications registered to open every selected item. Choose Other Application to use another app. This opens the files once; their default applications stay the same.").font(.caption).foregroundStyle(.secondary)
            if loading { ProgressView("Finding applications…") }
            List(selection: $selected) {
                ForEach(applications, id: \.self) { application in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: application.path)).resizable().frame(width: 28, height: 28)
                        VStack(alignment: .leading) {
                            Text(name(application) + (application == defaultApplication ? " (Default)" : ""))
                            Text(application.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(application.path)
                        }
                    }.tag(application)
                }
            }.frame(minHeight: 260)
            if !loading && applications.isEmpty { Text("No common registered application found. Choose another application below.").foregroundStyle(.secondary) }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Other Application…") { chooseApplication() }.disabled(loading || opening)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(opening)
                Button(opening ? "Opening…" : "Open") { open() }.buttonStyle(.borderedProminent).disabled(loading || opening || selected == nil)
            }
        }.padding(24).frame(width: 720, height: 540)
        .interactiveDismissDisabled(opening)
        .task {
            let urls = request.urls
            let worker = Task.detached { () -> ([URL], URL?) in
                var common: Set<URL>?
                var defaults: [URL?] = []
                for url in urls {
                    if Task.isCancelled { return ([], nil) }
                    let found = Set(NSWorkspace.shared.urlsForApplications(toOpen: url))
                    common = common.map { $0.intersection(found) } ?? found
                    defaults.append(NSWorkspace.shared.urlForApplication(toOpen: url))
                }
                let firstDefault = defaults.first ?? nil
                let sharedDefault = defaults.allSatisfy { $0 == firstDefault } ? firstDefault : nil
                return ((common ?? []).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }, sharedDefault)
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            applications = result.0; defaultApplication = result.1
            if let preferred = result.1, let index = applications.firstIndex(of: preferred) {
                applications.remove(at: index); applications.insert(preferred, at: 0)
            }
            selected = result.1.flatMap { applications.contains($0) ? $0 : nil } ?? applications.first
            loading = false
        }
    }
    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose an Application"; panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false; panel.canChooseFiles = true; panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            if !applications.contains(url) { applications.append(url) }
            selected = url; error = nil
        }
    }
    private func open() {
        guard let selected else { return }
        opening = true; error = nil
        NSWorkspace.shared.open(request.urls, withApplicationAt: selected, configuration: .init()) { _, failure in
            Task { @MainActor in
                opening = false
                if let failure { error = failure.localizedDescription }
                else { dismiss() }
            }
        }
    }
}

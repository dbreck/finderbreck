import SwiftUI
import FinderBreckCore

struct ConnectServerSheet: View {
    let workspace: Workspace
    let request: ServerRequest
    var list = ServerList.shared
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    /// What went wrong, and the address it was about. Editing the address puts it away.
    @State private var trouble: (address: String, reason: String)?
    @State private var connection: ServerConnection?
    @State private var nearby = NearbyServers()
    @FocusState private var typing: Bool

    private var busy: Bool { connection != nil }
    private var problem: String? { trouble.flatMap { $0.address == address ? $0.reason : nil } }
    private func explain(_ reason: String) { trouble = (address, reason) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Connect to Server", systemImage: "server.rack").font(.title2.bold())
            VStack(alignment: .leading, spacing: 6) {
                TextField("Server address", text: $address, prompt: Text("smb://server or smb://server/folder"))
                    .textFieldStyle(.roundedBorder)
                    .font(.ui(13, design: .monospaced))
                    .focused($typing)
                    .disabled(busy)
                    .onSubmit { connect() }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                else { Text("Works with Linux (Samba), Windows, Macs and NAS drives. A name on its own is fine, like “danlinux”.").foregroundStyle(.secondary) }
            }
            .font(.ui(11.5))
            servers
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small); Text("Connecting…").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { if let connection { connection.cancel() } else { dismiss() } }.keyboardShortcut(.cancelAction)
                Button("Connect") { connect() }.keyboardShortcut(.defaultAction).disabled(busy || address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear {
            address = (try? ServerAddress(request.address))?.display ?? request.address
            typing = true
            nearby.start()
            if request.immediately { connect(request.address) }
        }
        .onDisappear { nearby.stop(); connection?.cancel() }
    }

    private var servers: some View {
        List {
            if !list.kept.isEmpty { Section("Saved") { ForEach(list.kept) { row($0) } } }
            if !nearby.names.isEmpty {
                Section("On This Network") {
                    ForEach(nearby.names, id: \.self) { name in
                        if let found = try? ServerAddress(service: name) { place(name, "", "network") { connect(found.saved) } }
                    }
                }
            }
            if !list.recent.isEmpty { Section("Recent") { ForEach(list.recent) { row($0) } } }
        }
        .listStyle(.inset)
        .frame(height: 240)
        .overlay {
            if list.entries.isEmpty && nearby.names.isEmpty {
                Text("Servers on this network and ones you’ve used\nwill be listed here.").multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
        }
        .clipShape(.rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
        .disabled(busy)
    }
    @ViewBuilder private func row(_ entry: ServerList.Entry) -> some View {
        let known = try? ServerAddress(entry.address), name = known?.display ?? entry.address
        HStack(spacing: 8) {
            place(known.map { $0.share.isEmpty ? $0.serverName : $0.share } ?? name, name, "server.rack") { connect(entry.address) }
            Button { list.toggleKept(entry) } label: { Image(systemName: entry.kept ? "star.fill" : "star").foregroundStyle(entry.kept ? AppTheme.shared.accentColor : .secondary) }
                .help(entry.kept ? "Stop keeping this server" : "Keep this server in the list").accessibilityLabel(entry.kept ? "Remove \(name) from saved servers" : "Save \(name)")
            Button { list.remove(entry) } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }
                .help("Remove from the list").accessibilityLabel("Remove \(name) from the list")
        }
        .buttonStyle(.borderless)
    }
    private func place(_ title: String, _ detail: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(AppTheme.shared.accentColor).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.ui(11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Connect to \(detail.isEmpty ? title : detail)")
    }

    private func connect(_ text: String? = nil) {
        guard connection == nil else { return }
        let server: ServerAddress
        do { server = try ServerAddress(text ?? address) }
        catch ServerAddress.Problem.unsupported(let scheme) {
            explain(["sftp", "ssh", "ftp", "ftps"].contains(scheme) ? "FinderBreck can’t browse \(scheme.uppercased()) servers yet. If the server also shares files with Samba, use smb:// instead." : "“\(scheme)://” isn’t a file server FinderBreck can connect to. Try smb://.")
            return
        } catch { explain("That isn’t a server address. Try something like smb://danlinux."); return }
        if text != nil { address = server.display }
        trouble = nil
        let connection = ServerConnection()
        self.connection = connection
        Task {
            let outcome = await connection.connect(to: server)
            self.connection = nil
            switch outcome {
            case .connected(let folders): list.connected(server); dismiss(); workspace.show(folders, for: request)
            case .failed(let reason): explain(reason); typing = true
            case .cancelled: typing = true
            }
        }
    }
}

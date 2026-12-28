import AppKit
import NetFS
import Network
import Observation
import FinderBreckCore

/// Servers connected to before, newest first, and the ones marked to keep.
@Observable @MainActor final class ServerList {
    static let shared = ServerList()
    struct Entry: Codable, Equatable, Identifiable { var address: String; var kept = false; var id: String { address } }
    private(set) var entries: [Entry] = []
    /// Which server each mounted folder came from, so a favorite on it can bring it back later.
    private var sources: [String: String]
    @ObservationIgnored private let preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        entries = preferences.data(forKey: "servers.v1").flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        sources = preferences.dictionary(forKey: "serverSources.v1") as? [String: String] ?? [:]
    }
    var kept: [Entry] { entries.filter(\.kept) }
    var recent: [Entry] { entries.filter { !$0.kept } }
    func connected(_ address: ServerAddress) {
        let kept = entries.first { $0.address == address.saved }?.kept ?? false
        entries.removeAll { $0.address == address.saved }
        entries.insert(Entry(address: address.saved, kept: kept), at: 0)
        // Only ones nobody asked to keep fall off the end.
        for old in recent.dropFirst(10) { entries.removeAll { $0.address == old.address } }
        save()
    }
    func toggleKept(_ entry: Entry) { if let index = entries.firstIndex(of: entry) { entries[index].kept.toggle(); save() } }
    func remove(_ entry: Entry) { entries.removeAll { $0.address == entry.address }; save() }
    func clearRecent() { entries.removeAll { !$0.kept }; save() }
    private func save() { if let data = try? JSONEncoder().encode(entries) { preferences.set(data, forKey: "servers.v1") } }

    /// Called with everything mounted now, including servers connected in Finder.
    func remember(_ mounted: [SidebarLocation]) {
        var next = sources
        for place in mounted { if let server = place.server, let address = try? ServerAddress(server.absoluteString) { next[place.url.path] = address.saved } }
        if next != sources { sources = next; preferences.set(next, forKey: "serverSources.v1") }
    }
    /// The server a folder was on, when that server isn't connected now.
    func offline(_ folder: URL) -> ServerAddress? {
        let parts = folder.path.split(separator: "/", maxSplits: 2)
        guard parts.count >= 2, parts[0] == "Volumes" else { return nil }
        let volume = "/Volumes/\(parts[1])"
        guard let source = sources[volume], !ServerConnection.isMounted(volume) else { return nil }
        return try? ServerAddress(source)
    }
}

/// One connection. macOS asks for the name and password itself, and keeps them in the Keychain if told to.
@MainActor final class ServerConnection {
    enum Outcome: Equatable { case connected([URL]), cancelled, failed(String) }
    private var request: AsyncRequestID?
    private var cancelled = false
    private var waiting: CheckedContinuation<(Int32, [String]), Never>?
    private func finish(_ status: Int32, _ folders: [String] = []) { waiting?.resume(returning: (status, folders)); waiting = nil; request = nil }

    /// Without `asking`, nothing is shown and a server that needs a password fails.
    func connect(to address: ServerAddress, asking: Bool = true) async -> Outcome {
        let target = await Self.reachable(address)
        guard !cancelled else { return .cancelled }
        let (status, folders): (Int32, [String]) = await withCheckedContinuation { done in
            waiting = done
            let session = NSMutableDictionary(), mount = NSMutableDictionary()
            session[kNAUIOptionKey as String] = asking ? kNAUIOptionAllowUI : kNAUIOptionNoUI
            let refused = NetFSMountURLAsync(target.url as CFURL, nil, nil, nil, session, mount, &request, .main) { status, _, points in
                let folders = points as? [String] ?? []
                MainActor.assumeIsolated { self.finish(status, folders) }
            }
            // The block above isn't called when the request never started.
            if refused != 0 { finish(refused) }
        }
        // EEXIST is a server that was connected already, which is as good as connecting.
        if !folders.isEmpty, status == 0 || status == EEXIST { return .connected(folders.map { URL(fileURLWithPath: $0, isDirectory: true) }) }
        if cancelled || status == ECANCELED || status == -128 { return .cancelled }
        return .failed(Self.explain(status, address))
    }
    /// macOS doesn't report back on a request that was cancelled, so this ends the wait itself.
    func cancel() {
        cancelled = true
        if let request { NetFSMountURLCancel(request) }
        finish(ECANCELED)
    }

    nonisolated static func explain(_ status: Int32, _ address: ServerAddress) -> String {
        let server = address.serverName
        switch status {
        case ENOENT, -6003: return address.share.isEmpty ? "“\(server)” answered, but it isn’t sharing any folders with you." : "“\(server)” isn’t sharing a folder named “\(address.share)”."
        // macOS reports some missing folders as a refused sign-in, so this names both.
        case EAUTH, EACCES, EPERM: return "“\(server)” didn’t let you in. Check the name and password" + (address.share.isEmpty ? "." : ", and that it shares a folder named “\(address.share)”.")
        case -5998: return "“\(server)” accepted you, but it isn’t sharing any folders with you."
        case ECONNREFUSED: return "“\(server)” is on, but file sharing isn’t running on it."
        case EHOSTUNREACH, EHOSTDOWN, ENETUNREACH, ENETDOWN, ETIMEDOUT, ENOTCONN:
            return "“\(server)” can’t be found. Check the name and that it’s on this network, or try its IP address."
        case ELOOP, -1073741275: return "That is this Mac. Open the folder directly instead."
        case -5045: return "The password for “\(server)” has to be changed before you can connect."
        case -5999: return "Your account on “\(server)” isn’t allowed to connect right now."
        case -5996, -5997: return "“\(server)” only offers a kind of sign-in or file sharing this Mac doesn’t support."
        default: return "“\(server)” couldn’t be connected (error \(status))."
        }
    }

    /// The address under a name that answers. Tries `name.local` when a bare name isn't known.
    private static func reachable(_ address: ServerAddress) async -> ServerAddress {
        guard let local = address.localAlternative else { return address }
        return await Task.detached(priority: .userInitiated) { (address.isAnnounced || !known(address.host)) && known(local.host) ? local : address }.value
    }
    nonisolated private static func known(_ host: String) -> Bool {
        var found: UnsafeMutablePointer<addrinfo>?
        defer { if let found { freeaddrinfo(found) } }
        return getaddrinfo(host, nil, nil, &found) == 0
    }
    /// Read from the system's own list, because asking a server that has gone away can hang.
    nonisolated static func isMounted(_ path: String) -> Bool {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return false }
        var volumes = Array(repeating: statfs(), count: Int(count) + 4)
        let read = getfsstat(&volumes, Int32(volumes.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return volumes.prefix(Int(max(0, read))).contains { volume in
            withUnsafeBytes(of: volume.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == path
        }
    }
}

/// Servers announcing themselves on this network. Looks only while the Connect to Server window is open.
@Observable @MainActor final class NearbyServers {
    private(set) var names: [String] = []
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: "local."), using: .tcp)
        let own = Host.current().localizedName
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = Set(results.compactMap { result -> String? in if case .service(let name, _, _, _) = result.endpoint { name } else { nil } })
            MainActor.assumeIsolated { self?.names = found.filter { $0 != own }.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        }
        browser.start(queue: .main)
        self.browser = browser
    }
    func stop() { browser?.cancel(); browser = nil }
}

/// What the Connect to Server window is opened with.
struct ServerRequest {
    var address = ""
    /// Connect at once, for an address that was typed somewhere else.
    var immediately = false
    /// The folder wanted on that server, once it is back.
    var folder: URL?
    var place = Workspace.Place.here
}

extension Workspace {
    func connect(to address: String, in place: Place = .here) { present(.connect(ServerRequest(address: address, immediately: true, place: place))) }
    func show(_ mounted: [URL], for request: ServerRequest) {
        guard let first = mounted.first else { return }
        // A server can come back under another name, so the folder is only used where it exists.
        if let folder = request.folder, FileManager.default.fileExists(atPath: folder.path) { go(to: folder, in: request.place) } else { go(to: first, in: request.place) }
        for other in mounted.dropFirst() { active.add(other) }
        note("Connected to “\(first.displayName)”")
        focusFiles()
    }
}

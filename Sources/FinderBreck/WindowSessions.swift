import Foundation

struct WindowSessionRecord: Codable, Equatable {
    let id: UUID
    var workspace: WorkspaceSnapshot
}
@MainActor final class WindowSessions {
    static let shared = WindowSessions()
    private let preferences: UserDefaults
    private(set) var records: [WindowSessionRecord]
    private var started = false
    var terminating = false
    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        records = preferences.data(forKey: "windowSessions.v1").flatMap { try? JSONDecoder().decode([WindowSessionRecord].self, from: $0) } ?? []
        var seen = Set<UUID>()
        records = records.filter { seen.insert($0.id).inserted && !$0.workspace.left.isEmpty && !$0.workspace.right.isEmpty }
    }
    func claim(_ requested: UUID?) -> UUID { requested ?? (!started ? records.first?.id : nil) ?? UUID() }
    func snapshot(for id: UUID) -> WorkspaceSnapshot? { records.first { $0.id == id }?.workspace }
    func additionalWindows(excluding id: UUID) -> [UUID] {
        guard !started else { return [] }
        started = true
        return records.map(\.id).filter { $0 != id }
    }
    func record(_ id: UUID, workspace: WorkspaceSnapshot) {
        if let index = records.firstIndex(where: { $0.id == id }) { records[index].workspace = workspace }
        else { records.append(WindowSessionRecord(id: id, workspace: workspace)) }
        persist()
    }
    func close(_ id: UUID) {
        guard !terminating else { return }
        records.removeAll { $0.id == id }; persist()
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(records) { preferences.set(data, forKey: "windowSessions.v1") }
    }
}

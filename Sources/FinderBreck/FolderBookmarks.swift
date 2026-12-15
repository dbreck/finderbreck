import Foundation
import Observation

/// Shared across ordinary windows; isolated preferences remain injectable for tests.
@Observable @MainActor final class FolderBookmarks {
    static let shared = FolderBookmarks(preferences: .standard)
    private(set) var items: [Favorite] = []
    @ObservationIgnored private let preferences: UserDefaults
    init(preferences: UserDefaults) {
        self.preferences = preferences
        if let data = preferences.data(forKey: "folderBookmarks"),
           let saved = try? JSONDecoder().decode([Favorite].self, from: data) { items = saved }
    }
    func add(_ url: URL) {
        guard url.isFileURL else { return }
        let path = url.standardizedFileURL.path
        guard !items.contains(where: { $0.path == path }) else { return }
        items.append(Favorite(name: path == "/" ? "Macintosh HD" : url.lastPathComponent, path: path)); save()
    }
    func rename(_ id: UUID, to name: String) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].name = label; save()
    }
    func remove(_ id: UUID) { items.removeAll { $0.id == id }; save() }
    func move(_ id: UUID, by offset: Int) {
        guard offset == -1 || offset == 1, let index = items.firstIndex(where: { $0.id == id }), items.indices.contains(index + offset) else { return }
        items.swapAt(index, index + offset); save()
    }
    private func save() {
        if let data = try? JSONEncoder().encode(items) { preferences.set(data, forKey: "folderBookmarks") }
    }
}

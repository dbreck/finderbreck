import Foundation

struct BrowserListRow {
    let heading: String?
    let item: BrowserItem?
    static func make(_ items: [BrowserItem], grouped: Bool, foldersFirst: Bool) -> [BrowserListRow] {
        guard grouped else { return items.map { BrowserListRow(heading: nil, item: $0) } }
        let groups = Dictionary(grouping: items, by: \.kind)
        let keys = groups.keys.sorted { a, b in
            if foldersFirst {
                let aFolder = groups[a]!.allSatisfy(\.directory), bFolder = groups[b]!.allSatisfy(\.directory)
                if aFolder != bFolder { return aFolder }
            }
            let comparison = a.localizedStandardCompare(b)
            return comparison == .orderedSame ? a < b : comparison == .orderedAscending
        }
        return keys.flatMap { key in
            let members = groups[key]!
            return [BrowserListRow(heading: "\(key) · \(members.count)", item: nil)] + members.map { BrowserListRow(heading: nil, item: $0) }
        }
    }
}

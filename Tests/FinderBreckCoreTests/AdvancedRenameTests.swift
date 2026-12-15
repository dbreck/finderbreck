import XCTest
@testable import FinderBreckCore

final class AdvancedRenameTests: XCTestCase {
    func testRegexTargetNumberAndDatePreviewIsDeterministic() throws {
        var rule = AdvancedRenameRule()
        rule.find = #"IMG_(\d+)"#; rule.replacement = "Photo-$1"; rule.regex = true
        rule.casing = .lower; rule.prefix = "trip-"; rule.numbered = true
        XCTAssertEqual(try rule.name(for: "IMG_42.JPG", index: 1, date: Date()), "trip-photo-42-002.JPG")
        rule.target = .ext; rule.find = ""; rule.prefix = ""; rule.numbered = false
        XCTAssertEqual(try rule.name(for: "IMG_42.JPG", index: 0, date: Date()), "IMG_42.jpg")
        rule.target = .stem
        XCTAssertEqual(try rule.name(for: ".gitignore", index: 0, date: Date()), ".gitignore")
        rule.find = "["
        XCTAssertThrowsError(try rule.name(for: "file.txt", index: 0, date: Date()))
    }
    func testOrderedTransformationsPersistAndLegacyRulesRetainOrder() throws {
        var rule = AdvancedRenameRule(); rule.prefix = "UP-"; rule.casing = .lower
        XCTAssertEqual(try rule.name(for: "FILE.txt", index: 0, date: Date()), "UP-file.txt")
        rule.stepOrder = [.replace, .affixes, .casing, .numbering, .date]
        XCTAssertEqual(try rule.name(for: "FILE.txt", index: 0, date: Date()), "up-file.txt")
        let roundTrip = try JSONDecoder().decode(AdvancedRenameRule.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(roundTrip.steps, rule.steps)
        rule.stepOrder = nil
        let legacy = try JSONDecoder().decode(AdvancedRenameRule.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(legacy.steps, RenameStep.allCases)
        rule.stepOrder = [.replace, .replace, .casing, .numbering, .date]
        XCTAssertThrowsError(try rule.name(for: "FILE.txt", index: 0, date: Date()))
    }
    func testPerFileDatesAndLegacyPresetCompatibility() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("one.txt"), second = root.appendingPathComponent("two.txt")
        try Data("one".utf8).write(to: first); try Data("two".utf8).write(to: second)
        let firstDate = ISO8601DateFormatter().date(from: "2001-01-02T12:00:00Z")!
        let secondDate = ISO8601DateFormatter().date(from: "2002-03-04T12:00:00Z")!
        try FileManager.default.setAttributes([.modificationDate: firstDate], ofItemAtPath: first.path)
        try FileManager.default.setAttributes([.modificationDate: secondDate], ofItemAtPath: second.path)
        let dates = try RenameFileDates.read([first, second])
        var rule = AdvancedRenameRule(); rule.datePrefix = true; rule.dateSource = .modified
        XCTAssertEqual(try rule.resolvedDate(for: first, fallback: Date(), fileDates: dates), firstDate)
        XCTAssertEqual(try rule.resolvedDate(for: second, fallback: Date(), fileDates: dates), secondDate)
        let plan = try rule.preview(urls: [first, second], date: Date(), fileDates: dates)
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        try plan.execute()
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(formatter.string(from: firstDate) + "-one.txt")), "one")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(formatter.string(from: secondDate) + "-two.txt")), "two")
        rule.dateSource = .created
        XCTAssertEqual(try rule.resolvedDate(for: first, fallback: Date(), fileDates: dates), dates[first.path]?.created)
        XCTAssertThrowsError(try rule.resolvedDate(for: first, fallback: Date(), fileDates: [:]))
        let saved = try JSONDecoder().decode(AdvancedRenameRule.self, from: JSONEncoder().encode(rule))
        XCTAssertEqual(saved.dateSource, .created)
        rule.dateSource = nil
        let legacy = try JSONDecoder().decode(AdvancedRenameRule.self, from: JSONEncoder().encode(rule))
        let fallback = Date()
        XCTAssertEqual(try legacy.resolvedDate(for: first, fallback: fallback, fileDates: [:]), fallback)
    }
    func testInvalidResultsAndNumberOverflowRefused() throws {
        var rule = AdvancedRenameRule(); rule.prefix = "/"
        XCTAssertThrowsError(try rule.name(for: "file.txt", index: 0, date: Date()))
        rule.prefix = ""; rule.numbered = true; rule.start = Int.max
        XCTAssertThrowsError(try rule.name(for: "file.txt", index: 1, date: Date()))
    }
    func testCaseOnlyRenamePreservesContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("Photo.TXT")
        try Data("unchanged".utf8).write(to: original)
        var rule = AdvancedRenameRule(); rule.target = .full; rule.casing = .lower
        let plan = try rule.preview(urls: [original], date: Date())
        try plan.execute()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["photo.txt"])
        let renamed = root.appendingPathComponent("photo.txt")
        XCTAssertEqual(try String(contentsOf: renamed), "unchanged")
        try OperationPlan(operations: [.undoMove(source: renamed, destination: original, identity: FileIdentity(url: renamed))]).execute()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Photo.TXT"])
    }
}

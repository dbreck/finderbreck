import Foundation
import Darwin

public struct TextFileSnapshot: Sendable {
    public let url: URL
    public let text: String
    public let hasBOM: Bool
    public let stamp: FileStamp
}
public enum TextFileEditor {
    public static let byteLimit = 1_048_576
    private static let bom = Data([0xef, 0xbb, 0xbf])
    public static func load(_ url: URL) throws -> TextFileSnapshot {
        let (data, stamp) = try EditableFileContent.load(url, limit: byteLimit)
        try validateData(data)
        let hasBOM = data.starts(with: bom)
        return TextFileSnapshot(url: url, text: String(data: hasBOM ? data.dropFirst(3) : data, encoding: .utf8)!, hasBOM: hasBOM, stamp: stamp)
    }
    public static func preview(snapshot: TextFileSnapshot, text: String) throws -> OperationPlan {
        var data = snapshot.hasBOM ? bom : Data()
        data.append(contentsOf: text.utf8)
        let plan = OperationPlan(operations: [.editText(source: snapshot.url, expected: snapshot.stamp, data: data)])
        try plan.validate(); return plan
    }
    static func validateData(_ data: Data) throws {
        guard data.count <= byteLimit, !data.contains(0), String(data: data, encoding: .utf8) != nil else {
            throw NSError(domain: "FinderBreck.Text", code: 1, userInfo: [NSLocalizedDescriptionKey: "The text editor supports UTF-8 files up to 1 MiB, without null bytes."])
        }
    }
    static func validateFile(_ url: URL, expected: FileStamp) throws {
        try EditableFileContent.validate(url, expected: expected, limit: byteLimit)
    }
    static func save(_ data: Data, to url: URL, expected: FileStamp) throws -> [FileOperation] {
        try validateData(data)
        return try EditableFileContent.save(data, to: url, expected: expected, limit: byteLimit)
    }
}

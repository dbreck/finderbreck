import Foundation

public struct HexFileSnapshot: Sendable {
    public let url: URL
    public let data: Data
    public let stamp: FileStamp
}
public enum HexFileEditor {
    public static let byteLimit = 65_536
    public static func load(_ url: URL) throws -> HexFileSnapshot {
        let (data, stamp) = try EditableFileContent.load(url, limit: byteLimit)
        return HexFileSnapshot(url: url, data: data, stamp: stamp)
    }
    public static func format(_ data: Data) -> String {
        data.enumerated().map { index, byte in String(format: "%02X", byte) + ((index + 1) % 16 == 0 ? "\n" : " ") }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public static func parse(_ text: String) throws -> Data {
        guard text.utf8.count <= byteLimit * 4 else { throw invalid("Hex text exceeds the size limit.") }
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        guard tokens.count <= byteLimit else { throw invalid("The hex editor supports up to 64 KiB.") }
        return try Data(tokens.enumerated().map { index, token in
            guard token.utf8.count == 2, token.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }), let byte = UInt8(token, radix: 16) else {
                throw invalid("Byte \(index + 1) must be exactly two hexadecimal digits (00–FF).")
            }
            return byte
        })
    }
    public static func preview(snapshot: HexFileSnapshot, text: String) throws -> OperationPlan {
        let plan = OperationPlan(operations: [.editHex(source: snapshot.url, expected: snapshot.stamp, data: try parse(text))])
        try plan.validate(); return plan
    }
    static func validate(_ data: Data, url: URL, expected: FileStamp) throws {
        guard data.count <= byteLimit else { throw invalid("The hex editor supports up to 64 KiB.") }
        try EditableFileContent.validate(url, expected: expected, limit: byteLimit)
    }
    static func save(_ data: Data, to url: URL, expected: FileStamp) throws -> [FileOperation] {
        try validate(data, url: url, expected: expected)
        return try EditableFileContent.save(data, to: url, expected: expected, limit: byteLimit)
    }
    private static func invalid(_ message: String) -> NSError { NSError(domain: "FinderBreck.Hex", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}

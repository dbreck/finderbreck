import Foundation

/// A file server as people type or paste it: `smb://server/share`, `\\server\share`, or only the server's name.
/// A password typed into the address is used once and never kept.
public struct ServerAddress: Hashable, Sendable {
    public enum Problem: Error, Equatable { case empty, unreadable, unsupported(String) }
    public static let schemes: Set<String> = ["smb", "afp", "nfs"]
    static let serviceSuffix = "._smb._tcp.local"

    /// What macOS is asked to connect to.
    public let url: URL

    /// True for text that can only be a server, so a path field knows to connect instead of looking for a folder.
    public static func isServer(_ text: String) -> Bool {
        let text = trimmed(text).lowercased()
        return text.hasPrefix("\\\\") || (schemes.union(["cifs"])).contains { text.hasPrefix($0 + "://") }
    }
    public init(_ text: String) throws {
        var text = Self.trimmed(text)
        guard !text.isEmpty else { throw Problem.empty }
        if text.hasPrefix("\\\\") { text = "smb://" + text.dropFirst(2).replacingOccurrences(of: "\\", with: "/") }
        var scheme = "smb"
        if let end = text.range(of: "://") {
            scheme = text[..<end.lowerBound].lowercased()
            if scheme == "cifs" { scheme = "smb" }
            text = String(text[end.upperBound...])
        }
        guard Self.schemes.contains(scheme) else { throw Problem.unsupported(scheme) }
        while text.hasSuffix("/") { text.removeLast() }
        let cut = text.firstIndex(of: "/") ?? text.endIndex
        let server = String(text[..<cut]), path = String(text[cut...])
        // Names with spaces are ordinary for shared folders. Ones already escaped stay as they are.
        func escaped(_ part: String, _ allowed: CharacterSet) -> String? {
            part.addingPercentEncoding(withAllowedCharacters: part.removingPercentEncoding == nil ? allowed : allowed.union(CharacterSet(charactersIn: "%")))
        }
        guard let host = escaped(server, .urlHostAllowed.union(CharacterSet(charactersIn: "@:"))), let folder = escaped(path, .urlPathAllowed),
              let url = URL(string: "\(scheme)://\(host)\(folder)"), let name = url.host(percentEncoded: false), !name.isEmpty else { throw Problem.unreadable }
        self.url = Self.settingPassword(of: url, to: url.password) ?? url
    }
    /// Guests have an empty password. Saying so keeps macOS from asking for one every time.
    private static func settingPassword(of url: URL, to password: String?) -> URL? {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.password = password ?? (url.user?.lowercased() == "guest" ? "" : nil)
        return parts?.url
    }
    /// A server that announces itself on the local network.
    public init(service name: String) throws {
        guard let host = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) else { throw Problem.unreadable }
        try self.init("smb://\(host)\(Self.serviceSuffix)")
    }

    public var host: String { url.host(percentEncoded: false) ?? "" }
    /// The server without the network's own suffix.
    public var serverName: String { host.hasSuffix(Self.serviceSuffix) ? String(host.dropLast(Self.serviceSuffix.count)) : host }
    /// Found by its announcement on the network rather than typed.
    public var isAnnounced: Bool { host.hasSuffix(Self.serviceSuffix) }
    /// The shared folder, or nothing when only the server was named.
    public var share: String { url.path(percentEncoded: false).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
    /// The address without its password, for keeping and showing.
    public var saved: String { (Self.settingPassword(of: url, to: nil) ?? url).absoluteString }
    /// How the address reads in a list and in the field: no escapes, no password.
    public var display: String {
        let user = url.user(percentEncoded: false).map { $0.isEmpty ? "" : "\($0)@" } ?? ""
        return "\(url.scheme ?? "smb")://\(user)\(serverName)\(url.port.map { ":\($0)" } ?? "")\(share.isEmpty ? "" : "/" + share)"
    }
    public func replacingHost(_ host: String) -> ServerAddress? {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.host = host
        return parts?.string.flatMap { try? ServerAddress($0) }
    }
    /// A bare name such as `danlinux` often answers only as `danlinux.local`.
    /// One found on the network goes by its ordinary name too, so a server that is already connected isn't connected twice.
    public var localAlternative: ServerAddress? {
        if host.hasSuffix(Self.serviceSuffix) {
            let plain = serverName.replacingOccurrences(of: " ", with: "-").filter { $0 == "-" || $0 == "." || ($0.isASCII && ($0.isLetter || $0.isNumber)) }
            return plain.isEmpty ? nil : replacingHost(plain + ".local")
        }
        return host.contains(".") || host.contains(":") || host == "localhost" ? nil : replacingHost(host + ".local")
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'<>"))) }
}

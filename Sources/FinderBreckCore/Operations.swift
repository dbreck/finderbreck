import Foundation
import Darwin

public enum FileOperation: Sendable, Codable {
    case setPermissions(source: URL, expected: PermissionState, mode: UInt16)
    case convertImage(source: URL, destination: URL, expected: FileStamp, options: ImageConversionOptions)
    case convertVideo(source: URL, destination: URL, expected: FileStamp, options: VideoConversionOptions)
    case editText(source: URL, expected: FileStamp, data: Data)
    case editHex(source: URL, expected: FileStamp, data: Data)
    case bundleArchive(inputs: [ArchiveInput], destination: URL)
    case alias(source: URL, destination: URL, identity: FileIdentity)
    case extract(source: URL, destination: URL, sourceStamp: FileStamp)
    case compress(source: URL, destination: URL)
    case setTags(source: URL, identity: FileIdentity, expected: [String], tags: [String])
    case replace(source: URL, destination: URL, sourceStamp: FileStamp, destinationStamp: FileStamp)
    case copy(source: URL, destination: URL)
    case move(source: URL, destination: URL)
    case rename(source: URL, newName: String)
    case createDirectory(URL)
    case createFile(URL)
    case symbolicLink(source: URL, destination: URL)
    case trash(source: URL, identity: FileIdentity?, requireEmpty: Bool)
    case deletePermanent(source: URL, identity: FileIdentity)
    case undoMove(source: URL, destination: URL, identity: FileIdentity)

    public var source: URL? {
        switch self {
        case .setPermissions(let source, _, _): return source
        case .convertImage(let source, _, _, _): return source
        case .convertVideo(let source, _, _, _): return source
        case .editText(let source, _, _), .editHex(let source, _, _): return source
        case .alias(let source, _, _), .extract(let source, _, _), .compress(let source, _), .setTags(let source, _, _, _), .replace(let source, _, _, _), .copy(let source, _), .move(let source, _), .rename(let source, _), .undoMove(let source, _, _), .symbolicLink(let source, _), .trash(let source, _, _), .deletePermanent(let source, _): return source
        case .bundleArchive, .createDirectory, .createFile: return nil
        }
    }

    public var destination: URL {
        switch self {
        case .setPermissions(let source, _, _): return source
        case .convertImage(_, let destination, _, _): return destination
        case .convertVideo(_, let destination, _, _): return destination
        case .editText(let source, _, _), .editHex(let source, _, _): return source
        case .alias(_, let destination, _), .extract(_, let destination, _), .compress(_, let destination), .replace(_, let destination, _, _), .copy(_, let destination), .move(_, let destination), .undoMove(_, let destination, _), .symbolicLink(_, let destination): return destination
        case .rename(let source, let name): return source.deletingLastPathComponent().appendingPathComponent(name)
        case .bundleArchive(_, let destination), .createDirectory(let destination), .createFile(let destination): return destination
        case .setTags(let source, _, _, _), .trash(let source, _, _), .deletePermanent(let source, _): return source
        }
    }
}

/// Validates the entire plan before making changes. Execution is sequential, not a filesystem transaction;
/// an external filesystem change or I/O error can still leave earlier operations completed.
public struct OperationPlan: Sendable, Codable {
    public let operations: [FileOperation]
    public init(operations: [FileOperation]) { self.operations = operations }

    public func validate() throws {
        var destinations = Set<String>()
        var sources = Set<String>()
        var createdDirectories = Set<String>()
        var removedEntries = Set<String>()
        for operation in operations {
            if case .convertImage(let source, _, let expected, let options) = operation {
                try ImageConversion.validateOptions(options); try ImageConversion.validateSource(source, expected: expected)
            }
            if case .convertVideo(let source, _, let expected, let options) = operation {
                try VideoConversion.validateOptions(options); try VideoConversion.validateSource(source, expected: expected, options: options)
            }
            if case .editHex(let source, let expected, let data) = operation {
                try HexFileEditor.validate(data, url: source, expected: expected)
                guard sources.insert(FileSafety.targetKey(source)).inserted,
                      destinations.insert(FileSafety.targetKey(source)).inserted else { throw FileEngineError.duplicateSource(source.path) }
                continue
            }
            if case .editText(let source, let expected, let data) = operation {
                try TextFileEditor.validateData(data); try TextFileEditor.validateFile(source, expected: expected)
                guard sources.insert(FileSafety.targetKey(source)).inserted,
                      destinations.insert(FileSafety.targetKey(source)).inserted else { throw FileEngineError.duplicateSource(source.path) }
                continue
            }
            if case .bundleArchive(let inputs, let destination) = operation {
                try ZipArchive.validateBundle(inputs, destination: destination)
                for input in inputs {
                    guard sources.insert(FileSafety.targetKey(input.url)).inserted else { throw FileEngineError.duplicateSource(input.url.path) }
                }
            }
            if case .setPermissions(let source, let expected, let mode) = operation {
                try FilePermissions.validate(mode, for: expected)
                guard try FilePermissions.read(source) == expected else { throw FileEngineError.changedSource(source.path) }
                guard sources.insert(FileSafety.targetKey(source)).inserted else { throw FileEngineError.duplicateSource(source.path) }
                continue
            }
            if case .setTags(let source, let identity, let expected, let tags) = operation {
                guard try FileIdentity(url: source) == identity, try FileTags.records(source) == expected else { throw FileEngineError.changedSource(source.path) }
                try FileTags.validate(tags)
                guard sources.insert(FileSafety.targetKey(source)).inserted else { throw FileEngineError.duplicateSource(source.path) }
                continue
            }
            if case .deletePermanent(let source, let identity) = operation {
                let standardized = source.standardizedFileURL.path
                let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
                guard standardized != "/", standardized != home, standardized != "/Users", standardized != "/Applications", standardized != "/System" else {
                    throw FileEngineError.unsupportedItem(source.path)
                }
                guard FileSafety.exists(source) else { throw FileEngineError.missingSource(source.path) }
                guard try FileIdentity(url: source) == identity else { throw FileEngineError.changedSource(source.path) }
                guard sources.insert(FileSafety.targetKey(source)).inserted else { throw FileEngineError.duplicateSource(source.path) }
                removedEntries.insert(FileSafety.targetKey(source))
                continue
            }
            if case .trash(let source, let identity, let requireEmpty) = operation {
                guard FileSafety.exists(source) else { throw FileEngineError.missingSource(source.path) }
                if let identity, try FileIdentity(url: source) != identity { throw FileEngineError.changedSource(source.path) }
                if requireEmpty, try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).contains(where: { !removedEntries.contains(FileSafety.targetKey($0)) }) {
                    throw NSError(domain: "FinderBreck.Undo", code: 1, userInfo: [NSLocalizedDescriptionKey: "Undo refused: the new folder now contains files."])
                }
                guard sources.insert(FileSafety.targetKey(source)).inserted else { throw FileEngineError.duplicateSource(source.path) }
                removedEntries.insert(FileSafety.targetKey(source))
                continue
            }
            if case .alias(let source, _, let identity) = operation {
                let stamp = try FileStamp(url: source)
                guard stamp.identity == identity else { throw FileEngineError.changedSource(source.path) }
                guard stamp.mode & S_IFMT == S_IFREG || stamp.mode & S_IFMT == S_IFDIR else { throw FileEngineError.unsupportedItem(source.path) }
            }
            if case .extract(let source, _, let stamp) = operation {
                guard stamp.mode & S_IFMT == S_IFREG, try FileStamp(url: source) == stamp else { throw FileEngineError.changedSource(source.path) }
            }
            if case .compress(let source, _) = operation { try ZipArchive.validateSource(source) }
            if case .undoMove(let source, _, let identity) = operation,
               try FileIdentity(url: source) != identity { throw FileEngineError.changedSource(source.path) }
            if case .rename(_, let name) = operation { try FileSafety.validName(name) }
            let destination = operation.destination.standardizedFileURL
            try FileSafety.validName(destination.lastPathComponent)
            let parent = destination.deletingLastPathComponent()
            var isDirectory: ObjCBool = false
            guard (FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory) && isDirectory.boolValue) || createdDirectories.contains(FileSafety.targetKey(parent)) else {
                throw FileEngineError.invalidDestination(parent.path)
            }
            var isReplacement = false
            if case .replace(let source, let target, let sourceStamp, let destinationStamp) = operation {
                guard try sourceStamp.matches(source), try destinationStamp.matches(target) else {
                    throw NSError(domain: "FinderBreck.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "A reviewed sync item changed. Compare again before replacing it."])
                }
                guard sourceStamp.identity != destinationStamp.identity else { throw FileEngineError.destinationExists(target.path) }
                let a = try FileEntry(url: source), b = try FileEntry(url: target)
                guard !a.isDirectory, !b.isDirectory else { throw FileEngineError.unsupportedItem(target.path) }
                isReplacement = true
            }
            var isCaseOnlyRename = false
            let renameSource: URL?
            switch operation {
            case .rename(let source, _), .undoMove(let source, _, _): renameSource = source
            default: renameSource = nil
            }
            if let source = renameSource, source.path != destination.path,
               FileSafety.targetKey(source) == FileSafety.targetKey(destination),
               let identity = try? FileIdentity(url: source), identity == (try? FileIdentity(url: destination)) {
                isCaseOnlyRename = true
            }
            guard (!FileSafety.exists(destination) || isCaseOnlyRename || isReplacement), destinations.insert(FileSafety.targetKey(destination)).inserted else {
                throw FileEngineError.destinationExists(destination.path)
            }
            if case .createDirectory = operation { createdDirectories.insert(FileSafety.targetKey(destination)) }
            if let source = operation.source {
                guard FileSafety.exists(source) else { throw FileEngineError.missingSource(source.path) }
                guard sources.insert(FileSafety.targetKey(source)).inserted else { throw FileEngineError.duplicateSource(source.path) }
                switch operation { case .move, .rename, .undoMove: removedEntries.insert(FileSafety.targetKey(source)); default: break }
                let entry = try FileEntry(url: source)
                if entry.isDirectory {
                    let sourcePath = FileSafety.canonical(source)
                    let destinationPath = FileSafety.canonical(destination)
                    guard destinationPath != sourcePath, !destinationPath.hasPrefix(sourcePath == "/" ? "/" : sourcePath + "/") else {
                        throw FileEngineError.recursiveOperation(destination.path)
                    }
                }
            }
        }
    }

    @discardableResult public func execute(control: CopyControl? = nil) throws -> [FileOperation] {
        try validate()
        func copy(_ source: URL, _ destination: URL) throws {
            if let control { try ControlledCopy.copy(source: source, destination: destination, control: control) }
            else { try FileManager.default.copyItem(at: source, to: destination) }
        }
        var receipts: [FileOperation] = []
        for operation in operations {
            // Recheck immediately before each operation. Foundation copy/move refuse existing destinations.
            try OperationPlan(operations: [operation]).validate()
            switch operation {
            case .setPermissions(let source, let expected, let mode): receipts.append(try FilePermissions.apply(mode, to: source, expected: expected))
            case .convertImage(let source, let destination, let expected, let options): try ImageConversion.convert(source: source, destination: destination, expected: expected, options: options)
            case .convertVideo(let source, let destination, let expected, let options): try VideoConversion.convert(source: source, destination: destination, expected: expected, options: options, control: control)
            case .editText(let source, let expected, let data): receipts.append(contentsOf: try TextFileEditor.save(data, to: source, expected: expected))
            case .editHex(let source, let expected, let data): receipts.append(contentsOf: try HexFileEditor.save(data, to: source, expected: expected))
            case .bundleArchive(let inputs, let destination): try ZipArchive.createBundle(inputs, destination: destination)
            case .alias(let source, let destination, let identity): try FinderAlias.create(source: source, destination: destination, identity: identity)
            case .extract(let source, let destination, let stamp): try ZipArchive.extract(source: source, destination: destination, expected: stamp)
            case .compress(let source, let destination): try ZipArchive.create(source: source, destination: destination)
            case .setTags(let source, let identity, let expected, let tags):
                try FileTags.write(tags, to: source, identity: identity, expected: expected)
                receipts.append(.setTags(source: source, identity: identity, expected: tags, tags: expected))
            case .replace(let source, let destination, let sourceStamp, let destinationStamp):
                let restoreFingerprint = try BackupFingerprint(url: destination)
                let staging = destination.deletingLastPathComponent().appendingPathComponent(".FinderBreck-" + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: staging) }
                try copy(source, staging)
                let installedFingerprint = try BackupFingerprint(url: staging)
                if let control, !control.checkpoint() { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ECANCELED)) }
                guard try sourceStamp.matches(source), try destinationStamp.matches(destination) else {
                    throw NSError(domain: "FinderBreck.Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "A sync item changed while staging. Existing destination retained."])
                }
                var backupURL: NSURL?
                try FileManager.default.trashItem(at: destination, resultingItemURL: &backupURL)
                guard let backup = backupURL as URL? else {
                    throw NSError(domain: "FinderBreck.Sync", code: 2, userInfo: [NSLocalizedDescriptionKey: "Original moved to Trash, but its restore path was unavailable. Inspect Trash before retrying."])
                }
                do { try FileManager.default.moveItem(at: staging, to: destination) }
                catch {
                    if !FileSafety.exists(destination) { try? FileManager.default.moveItem(at: backup, to: destination) }
                    throw NSError(domain: "FinderBreck.Sync", code: 3, userInfo: [NSLocalizedDescriptionKey: "Replacement failed: \(error.localizedDescription). Original backup: \(backup.path). Inspect both locations before retrying."])
                }
                if let oldStamp = try? FileStamp.backup(url: backup, fingerprint: restoreFingerprint), let newStamp = try? FileStamp.backup(url: destination, fingerprint: installedFingerprint) {
                    receipts.append(.replace(source: backup, destination: destination, sourceStamp: oldStamp, destinationStamp: newStamp))
                }
            case .copy(let source, let destination): try copy(source, destination)
            case .move(let source, let destination):
                if try ServerFiles.needsCopy(moving: source, to: destination) { try ServerFiles.move(source, to: destination, control: control ?? CopyControl()) }
                else { try FileManager.default.moveItem(at: source, to: destination) }
            case .undoMove(let source, _, _), .rename(let source, _):
                if FileSafety.targetKey(source) == FileSafety.targetKey(operation.destination) {
                    guard source.path.withCString({ from in operation.destination.path.withCString { to in Darwin.rename(from, to) } }) == 0 else {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                } else if try ServerFiles.needsCopy(moving: source, to: operation.destination) { try ServerFiles.move(source, to: operation.destination, control: control ?? CopyControl()) }
                else { try FileManager.default.moveItem(at: source, to: operation.destination) }
            case .createFile(let destination): try Data().write(to: destination, options: .withoutOverwriting)
            case .symbolicLink(let source, let destination): try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: source)
            case .deletePermanent(let source, _):
                try FileManager.default.removeItem(at: source)
            case .trash(let source, _, _):
                var trashed: NSURL?
                try FileManager.default.trashItem(at: source, resultingItemURL: &trashed)
                if let trashed = trashed as URL?, let identity = try? FileIdentity(url: trashed) {
                    receipts.append(.undoMove(source: trashed, destination: source, identity: identity))
                }
            case .createDirectory(let destination):
                guard destination.path.withCString({ mkdir($0, mode_t(0o755)) }) == 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: destination.path])
                }
            }
            switch operation {
            case .move(let source, _), .rename(let source, _), .undoMove(let source, _, _):
                if let identity = try? FileIdentity(url: operation.destination) { receipts.append(.undoMove(source: operation.destination, destination: source, identity: identity)) }
            case .convertImage, .convertVideo, .bundleArchive, .alias, .extract, .compress, .copy, .createFile, .symbolicLink:
                if let identity = try? FileIdentity(url: operation.destination) { receipts.append(.trash(source: operation.destination, identity: identity, requireEmpty: false)) }
            case .createDirectory:
                if let identity = try? FileIdentity(url: operation.destination) { receipts.append(.trash(source: operation.destination, identity: identity, requireEmpty: true)) }
            case .setPermissions, .editHex, .editText, .trash, .deletePermanent, .replace, .setTags: break
            }
        }
        return receipts
    }
}

public struct BatchRenameRule: Sendable {
    public var prefix: String
    public var suffix: String
    public var replacing: String
    public var replacement: String
    /// Suffix applies to the complete filename, including its extension.
    public init(prefix: String = "", suffix: String = "", replacing: String = "", replacement: String = "") {
        self.prefix = prefix; self.suffix = suffix; self.replacing = replacing; self.replacement = replacement
    }
    public func name(for original: String) -> String {
        prefix + (replacing.isEmpty ? original : original.replacingOccurrences(of: replacing, with: replacement)) + suffix
    }
}

public enum BatchRename {
    /// Returns a preview without writing. Call validate() to check collisions, execute() to apply.
    public static func preview(urls: [URL], rule: BatchRenameRule) -> OperationPlan {
        OperationPlan(operations: urls.compactMap { url in
            let newName = rule.name(for: url.lastPathComponent)
            return newName == url.lastPathComponent ? nil : .rename(source: url, newName: newName)
        })
    }
}

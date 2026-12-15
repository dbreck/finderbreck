import SwiftUI
import AppKit
import Observation

/// Lightweight semantic version parser for GitHub Release tags (e.g. `v0.1.2`, `0.1.10`).
struct AppVersion: Comparable, Equatable, Hashable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    init?(_ raw: String) {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
            .split(separator: "-", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        let parts = cleaned.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        self.major = parts[0]
        self.minor = parts.count > 1 ? parts[1] : 0
        self.patch = parts.count > 2 ? parts[2] : 0
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

struct GitHubReleasePayload: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name: String
        let browserDownloadURL: URL
        let size: Int64

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool?
    let prerelease: Bool?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }

    var preferredZipAsset: Asset? {
        assets.first(where: { $0.name == "FinderBreck.zip" })
            ?? assets.first(where: { $0.name.lowercased().hasSuffix(".zip") })
    }

    var preferredDMGAsset: Asset? {
        assets.first(where: { $0.name == "FinderBreck.dmg" })
            ?? assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
    }
}

struct ReleaseUpdate: Equatable, Sendable {
    let version: AppVersion
    let tagName: String
    let title: String
    let notes: String
    let releasePageURL: URL
    let zipURL: URL?
    let dmgURL: URL?
    let zipSize: Int64
}

@Observable
@MainActor
final class UpdateChecker {
    static let shared = UpdateChecker()

    nonisolated static let expectedTeamID = "7DMXWUCLVN"
    nonisolated static let expectedBundleID = "com.clearph.finderbreck"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/dbreck/finderbreck/releases/latest")!
    static let fallbackDownloadURL = URL(string: "https://finderbreck.app/download")!

    enum Status: Equatable {
        case idle
        case checking
        case upToDate(String)
        case available(ReleaseUpdate)
        case downloading(progress: Double, update: ReleaseUpdate)
        case verifying(ReleaseUpdate)
        case failed(String)
    }

    private enum Keys {
        static let autoCheck = "finderbreck.updates.autoCheckOnLaunch"
        static let skippedVersion = "finderbreck.updates.skippedVersion"
        static let lastChecked = "finderbreck.updates.lastChecked"
    }

    var status: Status = .idle
    var lastChecked: Date? {
        didSet {
            if let lastChecked {
                UserDefaults.standard.set(lastChecked, forKey: Keys.lastChecked)
            }
        }
    }

    var automaticallyCheckOnLaunch: Bool {
        didSet { UserDefaults.standard.set(automaticallyCheckOnLaunch, forKey: Keys.autoCheck) }
    }

    var skippedVersion: String {
        didSet { UserDefaults.standard.set(skippedVersion, forKey: Keys.skippedVersion) }
    }

    var currentVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1.2"
    }

    var currentVersion: AppVersion {
        AppVersion(currentVersionString) ?? AppVersion(major: 0, minor: 1, patch: 2)
    }

    private var activeTask: Task<Void, Never>?
    private var didScheduleLaunchCheck = false

    private init() {
        if UserDefaults.standard.object(forKey: Keys.autoCheck) == nil {
            UserDefaults.standard.set(true, forKey: Keys.autoCheck)
        }
        self.automaticallyCheckOnLaunch = UserDefaults.standard.bool(forKey: Keys.autoCheck)
        self.skippedVersion = UserDefaults.standard.string(forKey: Keys.skippedVersion) ?? ""
        self.lastChecked = UserDefaults.standard.object(forKey: Keys.lastChecked) as? Date
    }

    func checkOnLaunch() {
        guard automaticallyCheckOnLaunch, !didScheduleLaunchCheck else { return }
        didScheduleLaunchCheck = true
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.performCheck(userInitiated: false)
        }
    }

    func checkManually() {
        UpdateWindowController.shared.show()
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.performCheck(userInitiated: true)
        }
    }

    func skip(_ update: ReleaseUpdate) {
        skippedVersion = update.version.description
        UpdateWindowController.shared.close()
    }

    func performCheck(userInitiated: Bool) async {
        status = .checking
        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FinderBreck/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(domain: "FinderBreckUpdater", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "GitHub returned HTTP \(http.statusCode)."
                ])
            }
            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
            lastChecked = Date()

            guard payload.draft != true, payload.prerelease != true,
                  let remoteVersion = AppVersion(payload.tagName) else {
                status = .upToDate(currentVersionString)
                return
            }

            if remoteVersion > currentVersion {
                let update = ReleaseUpdate(
                    version: remoteVersion,
                    tagName: payload.tagName,
                    title: payload.name ?? "FinderBreck \(payload.tagName)",
                    notes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    releasePageURL: payload.htmlURL,
                    zipURL: payload.preferredZipAsset?.browserDownloadURL,
                    dmgURL: payload.preferredDMGAsset?.browserDownloadURL,
                    zipSize: payload.preferredZipAsset?.size ?? 0
                )
                status = .available(update)
                if userInitiated || skippedVersion != remoteVersion.description {
                    UpdateWindowController.shared.show()
                }
            } else {
                status = .upToDate(currentVersionString)
            }
        } catch is CancellationError {
            return
        } catch {
            if userInitiated {
                status = .failed(error.localizedDescription)
            } else {
                status = .idle
            }
        }
    }

    var canSelfReplaceCurrentApp: Bool {
        let appURL = Bundle.main.bundleURL
        guard appURL.pathExtension == "app" else { return false }
        let parentPath = appURL.deletingLastPathComponent().path
        if parentPath.hasPrefix("/Volumes/") { return false }
        return FileManager.default.isWritableFile(atPath: parentPath)
    }

    func downloadAndInstall(_ update: ReleaseUpdate) {
        guard let zipURL = update.zipURL, canSelfReplaceCurrentApp else {
            NSWorkspace.shared.open(update.dmgURL ?? update.releasePageURL)
            UpdateWindowController.shared.close()
            return
        }

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.runDownloadAndInstall(update: update, zipURL: zipURL)
        }
    }

    private func runDownloadAndInstall(update: ReleaseUpdate, zipURL: URL) async {
        status = .downloading(progress: 0.02, update: update)
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("FinderBreckUpdate-\(UUID().uuidString)", isDirectory: true)
        let zipDest = stagingDir.appendingPathComponent("FinderBreck.zip")
        let unpackDir = stagingDir.appendingPathComponent("unpacked", isDirectory: true)

        do {
            try fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)

            var request = URLRequest(url: zipURL)
            request.timeoutInterval = 120
            request.setValue("FinderBreck/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(domain: "FinderBreckUpdater", code: http.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "Download failed with HTTP \(http.statusCode)."
                ])
            }

            let expectedLength = response.expectedContentLength > 0 ? response.expectedContentLength : max(update.zipSize, 1)
            fm.createFile(atPath: zipDest.path, contents: nil)
            let handle = try FileHandle(forWritingTo: zipDest)
            defer { try? handle.close() }

            var buffer = Data()
            buffer.reserveCapacity(65_536)
            var downloaded: Int64 = 0

            for try await byte in bytes {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 65_536 {
                    try handle.write(contentsOf: buffer)
                    downloaded += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    let fraction = min(0.99, Double(downloaded) / Double(expectedLength))
                    status = .downloading(progress: fraction, update: update)
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                downloaded += Int64(buffer.count)
            }
            try handle.close()

            status = .verifying(update)

            // Extract and verify Developer ID signature + Team ID off the main actor.
            let verifiedAppURL = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                let ditto = Process()
                ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                ditto.arguments = ["-x", "-k", zipDest.path, unpackDir.path]
                try ditto.run()
                ditto.waitUntilExit()
                guard ditto.terminationStatus == 0 else {
                    throw NSError(domain: "FinderBreckUpdater", code: 10, userInfo: [
                        NSLocalizedDescriptionKey: "Could not unpack the downloaded update archive."
                    ])
                }

                let candidate = unpackDir.appendingPathComponent("FinderBreck.app")
                guard FileManager.default.fileExists(atPath: candidate.path) else {
                    throw NSError(domain: "FinderBreckUpdater", code: 11, userInfo: [
                        NSLocalizedDescriptionKey: "FinderBreck.app was not found inside the update archive."
                    ])
                }

                let verify = Process()
                verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                verify.arguments = ["--verify", "--deep", "--strict", candidate.path]
                try verify.run()
                verify.waitUntilExit()
                guard verify.terminationStatus == 0 else {
                    throw NSError(domain: "FinderBreckUpdater", code: 12, userInfo: [
                        NSLocalizedDescriptionKey: "Downloaded app failed code signature verification."
                    ])
                }

                let inspect = Process()
                inspect.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                inspect.arguments = ["-dvv", candidate.path]
                let errPipe = Pipe()
                inspect.standardError = errPipe
                try inspect.run()
                inspect.waitUntilExit()
                let details = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                guard details.contains("TeamIdentifier=\(UpdateChecker.expectedTeamID)"),
                      details.contains("Identifier=\(UpdateChecker.expectedBundleID)") else {
                    throw NSError(domain: "FinderBreckUpdater", code: 13, userInfo: [
                        NSLocalizedDescriptionKey: "Downloaded app signing identity did not match FinderBreck's Apple Developer Team."
                    ])
                }

                return candidate
            }.value

            // Launch a tiny detached swap helper that waits for our PID to exit, swaps the app, and relaunches.
            let targetAppPath = Bundle.main.bundleURL.path
            let backupAppPath = stagingDir.appendingPathComponent("FinderBreck-prev.app").path
            let pid = ProcessInfo.processInfo.processIdentifier
            let script = """
            while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
            mv "$1" "$2" && mv "$3" "$1"
            if [ $? -eq 0 ]; then
              rm -rf "$4"
              open -n "$1"
            else
              mv "$2" "$1" 2>/dev/null || true
            fi
            """
            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = ["-c", script, "finderbreck-updater", targetAppPath, backupAppPath, verifiedAppURL.path, stagingDir.path]
            try helper.run()

            NSApp.terminate(nil)
        } catch is CancellationError {
            try? fm.removeItem(at: stagingDir)
        } catch {
            try? fm.removeItem(at: stagingDir)
            status = .failed(error.localizedDescription)
        }
    }
}

@MainActor
final class UpdateWindowController: NSObject, NSWindowDelegate {
    static let shared = UpdateWindowController()
    private var window: NSWindow?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "Software Update"
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.contentViewController = NSHostingController(
            rootView: SoftwareUpdateView(checker: .shared, onClose: { [weak self] in self?.close() })
                .tint(AppTheme.shared.accentColor)
                .preferredColorScheme(AppTheme.shared.appearance.colorScheme)
        )
        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = newWindow
    }

    func close() {
        window?.orderOut(nil)
    }
}

private struct SoftwareUpdateView: View {
    @Bindable var checker: UpdateChecker
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle)
                        .font(.headline)
                    Text("Installed version: v\(checker.currentVersionString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            contentBody
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            HStack {
                Toggle("Check on launch", isOn: $checker.automaticallyCheckOnLaunch)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                footerButtons
            }
        }
        .padding(18)
        .frame(width: 470, height: 340)
    }

    private var headerTitle: String {
        switch checker.status {
        case .checking: return "Checking for Updates…"
        case .available(let update): return "FinderBreck \(update.tagName) is Available"
        case .downloading(_, let update): return "Downloading FinderBreck \(update.tagName)…"
        case .verifying(let update): return "Verifying FinderBreck \(update.tagName)…"
        case .upToDate: return "You’re Up to Date"
        case .failed: return "Update Check Failed"
        case .idle: return "FinderBreck Updates"
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch checker.status {
        case .idle, .checking:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Checking GitHub Releases for a newer signed build…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)

        case .upToDate(let version):
            VStack(alignment: .leading, spacing: 8) {
                Label("FinderBreck v\(version) is currently the newest version available.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if let checked = checker.lastChecked {
                    Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 16)

        case .available(let update):
            VStack(alignment: .leading, spacing: 8) {
                Text("Release Notes")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(update.notes.isEmpty ? "Signed and Apple-notarized release for macOS 14+." : update.notes)
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 8))
            }

        case .downloading(let progress, _):
            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: progress)
                Text("Downloading signed release archive (\(Int(progress * 100))%)…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)

        case .verifying:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Verifying Apple Developer ID signature before relaunch…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 24)

        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label("Could not complete update check.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder
    private var footerButtons: some View {
        switch checker.status {
        case .available(let update):
            Button("Skip") { checker.skip(update) }
            Button("Download DMG") {
                NSWorkspace.shared.open(update.dmgURL ?? update.releasePageURL)
                onClose()
            }
            Button(checker.canSelfReplaceCurrentApp && update.zipURL != nil ? "Install & Relaunch" : "Open Release") {
                checker.downloadAndInstall(update)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)

        case .downloading, .verifying:
            Button("Cancel") { onClose() }

        case .failed:
            Button("Try Again") { checker.checkManually() }
            Button("Open Releases") { NSWorkspace.shared.open(UpdateChecker.fallbackDownloadURL) }
            Button("Close", action: onClose).keyboardShortcut(.cancelAction)

        default:
            Button("Close", action: onClose).keyboardShortcut(.defaultAction)
        }
    }
}

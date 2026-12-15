import SwiftUI
import AppKit
import CoreServices
import Observation

/// Manages setting FinderBreck as the system default file viewer (`NSFileViewer` + `public.folder` handler)
/// and explicitly opening Apple Finder when the user picks "Reveal in Finder" inside FinderBreck.
@Observable
@MainActor
final class DefaultFileBrowserManager {
    static let shared = DefaultFileBrowserManager()
    static let finderBreckBundleID = "com.clearph.finderbreck"
    static let appleFinderBundleID = "com.apple.finder"

    var currentFileViewerBundleID: String = ""
    var statusMessage: String?

    var isDefaultFileBrowser: Bool {
        currentFileViewerBundleID == Self.finderBreckBundleID
    }

    private init() {
        refreshStatus()
    }

    func refreshStatus() {
        let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
        currentFileViewerBundleID = (global?["NSFileViewer"] as? String) ?? Self.appleFinderBundleID
    }

    func setFinderBreckAsDefault() {
        registerBundleWithLaunchServices()
        runDefaults(["write", "-g", "NSFileViewer", "-string", Self.finderBreckBundleID])
        let status = LSSetDefaultRoleHandlerForContentType(
            "public.folder" as CFString,
            LSRolesMask.all,
            Self.finderBreckBundleID as CFString
        )
        refreshStatus()
        if status == noErr {
            statusMessage = "FinderBreck is now your default file browser. Apps that use “Show in Finder” will open FinderBreck (some open apps may need a relaunch to pick up the change)."
        } else {
            statusMessage = "Set NSFileViewer to FinderBreck (LaunchServices returned code \(status))."
        }
    }

    func restoreAppleFinderAsDefault() {
        runDefaults(["delete", "-g", "NSFileViewer"])
        LSSetDefaultRoleHandlerForContentType(
            "public.folder" as CFString,
            LSRolesMask.all,
            Self.appleFinderBundleID as CFString
        )
        refreshStatus()
        statusMessage = "Restored Apple Finder as the default file browser."
    }

    /// Always reveals URLs in Apple's built-in Finder even when FinderBreck is set as `NSFileViewer`.
    static func revealInAppleFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if shared.isDefaultFileBrowser {
            let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
            let targets = Array(Set(urls.map { url -> URL in
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    return url
                }
                return url.deletingLastPathComponent()
            }))
            NSWorkspace.shared.open(targets, withApplicationAt: finderURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    private func registerBundleWithLaunchServices() {
        let bundlePath = Bundle.main.bundleURL.path
        guard bundlePath.hasSuffix(".app") else { return }
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        guard FileManager.default.isExecutableFile(atPath: lsregister) else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: lsregister)
        task.arguments = ["-f", bundlePath]
        try? task.run()
        task.waitUntilExit()
    }

    private func runDefaults(_ args: [String]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = args
        try? task.run()
        task.waitUntilExit()
    }
}

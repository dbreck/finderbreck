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
    private static let fileViewerKey = "NSFileViewer" as CFString

    private(set) var currentFileViewerBundleID = ""
    private(set) var statusMessage: String?

    var isDefaultFileBrowser: Bool {
        currentFileViewerBundleID == Self.finderBreckBundleID
    }

    private init() {
        refreshStatus()
    }

    func refreshStatus() {
        let chosen = CFPreferencesCopyValue(Self.fileViewerKey, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
        let id = chosen ?? Self.appleFinderBundleID
        if id != currentFileViewerBundleID { currentFileViewerBundleID = id }
    }

    /// Both halves at once: where other apps send "Show in Finder", and which app opens folders.
    func makeDefault(_ on: Bool) {
        if on { registerBundleWithLaunchServices() }
        CFPreferencesSetValue(Self.fileViewerKey, on ? Self.finderBreckBundleID as CFString : nil, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let status = LSSetDefaultRoleHandlerForContentType("public.folder" as CFString, LSRolesMask.all, (on ? Self.finderBreckBundleID : Self.appleFinderBundleID) as CFString)
        refreshStatus()
        let name = on ? "FinderBreck" : "Apple Finder"
        if isDefaultFileBrowser != on { statusMessage = "macOS didn’t save the change, so nothing is different." }
        else if status != noErr { statusMessage = "“Show in Finder” now opens \(name), but macOS didn’t change which app opens folders (error \(status))." }
        else { statusMessage = "\(name) is the default now. Apps that are already open may need a restart to notice." }
    }

    /// Always reveals URLs in Apple's built-in Finder even when FinderBreck is set as `NSFileViewer`.
    static func revealInAppleFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        // Any other browser, not only this one, would receive the request below.
        if shared.currentFileViewerBundleID != appleFinderBundleID {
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
}

import AppKit

/// Shows a file in its folder: in MacExplorer when it is installed, otherwise in Finder.
enum FileRevealer {
    static let macExplorerBundleID = "com.freeware2.macexplorer"

    static var macExplorerURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: macExplorerBundleID)
    }

    static var isMacExplorerInstalled: Bool { macExplorerURL != nil }

    /// MacExplorer opens the folder of a file it is asked to open and selects the file.
    static func revealInMacExplorer(_ url: URL) {
        guard let app = macExplorerURL else {
            revealInFinder(url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { _, error in
            if error != nil {
                DispatchQueue.main.async { revealInFinder(url) }
            }
        }
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

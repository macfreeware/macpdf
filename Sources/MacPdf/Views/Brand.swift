import AppKit
import SwiftUI

/// Application and developer details.
enum AppInfo {
    static let name = "MacPdf"
    static let developer = "Rafet SAPANCI"
    static let year = "2026"
    static let repositoryURL = URL(string: "https://gitlab.com/freeware2/macpdf")!
    static let license = "GPL-3.0-or-later"
    static let licenseURL = URL(string: "https://gitlab.com/freeware2/macpdf/-/blob/main/LICENSE")!
    static let issuesURL = URL(string: "https://gitlab.com/freeware2/macpdf/-/issues")!

    static var version: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }
    static var build: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String }
    static var commit: String? { Bundle.main.object(forInfoDictionaryKey: "MacPdfCommit") as? String }

    /// "Sürüm 1.0.0 (derleme 3 · 1a2b3c4)", or "Geliştirme derlemesi" when run outside the app bundle.
    static var versionDisplay: String {
        guard let version, !version.isEmpty else { return String(localized: "Geliştirme derlemesi") }
        var detail: [String] = []
        if let build, !build.isEmpty { detail.append(String(localized: "derleme \(build)")) }
        if let commit, !commit.isEmpty { detail.append(commit) }
        return String(localized: "Sürüm \(version)") + (detail.isEmpty ? "" : " (\(detail.joined(separator: " · ")))")
    }
}

/// Colours of the app icon: the coral-to-red tile and the gold page corner.
enum Brand {
    static let coral = Color(red: 0.98, green: 0.47, blue: 0.38)
    static let red = Color(red: 0.84, green: 0.20, blue: 0.20)
    static let deepRed = Color(red: 0.55, green: 0.09, blue: 0.12)
    static let gold = Color(red: 0.91, green: 0.77, blue: 0.45)
    static let paper = Color(red: 0.98, green: 0.97, blue: 0.95)

    static let header = LinearGradient(colors: [Color(red: 0.93, green: 0.40, blue: 0.33), deepRed],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// A thin stripe in the icon's colours, under coloured headers.
struct BrandStripe: View {
    var height: CGFloat = 3

    var body: some View {
        HStack(spacing: 0) {
            Brand.coral
            Brand.gold
            Brand.paper
        }
        .frame(height: height)
    }
}

enum AppIconLoader {
    static func loadIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSApp.applicationIconImage
    }
}

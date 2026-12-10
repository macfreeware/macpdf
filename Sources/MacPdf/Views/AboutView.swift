import AppKit
import PDFKit
import SwiftUI

/// "MacPdf Hakkında": identity, developer, short usage guide and system details.
struct AboutView: View {
    @ObservedObject var appState: AppState
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow

    private enum Tab: String, CaseIterable, Identifiable {
        case general, usage, system
        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .general: return "Genel"
            case .usage: return "Kullanım"
            case .system: return "Sistem"
            }
        }
    }

    @State private var tab: Tab = .general
    @State private var checkingUpdates = false
    @State private var updateStatus: String?

    init(appState: AppState) {
        self.appState = appState
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["MACPDF_ABOUT"], let t = Tab(rawValue: name) {
            _tab = State(initialValue: t)
        }
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            Divider()
            // General and System show all of their text; only the long Usage tab scrolls.
            Group {
                switch tab {
                case .general:
                    general.padding(20)
                case .usage:
                    ScrollView { usage.padding(20) }
                        .frame(height: 430)
                case .system:
                    system.padding(20)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            footer
        }
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
            Text(AppInfo.name)
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
            Text(AppInfo.versionDisplay)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
                .textSelection(.enabled)
            updateCheck
            Text("macOS için ücretsiz ve açık kaynak PDF okuyucu ve işaretleme aracı")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.9))

            HStack(spacing: 6) {
                Image(systemName: "person.crop.circle.fill").foregroundStyle(Brand.gold)
                Text("Geliştirici:").foregroundStyle(.white.opacity(0.75))
                Text(verbatim: AppInfo.developer).fontWeight(.semibold).foregroundStyle(.white)
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(.white.opacity(0.14)))
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .background(Brand.header)
        .overlay(alignment: .bottom) { BrandStripe() }
    }

    private var updateCheck: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Button("Güncellemeleri Denetle…") { checkForUpdates() }
                    .controlSize(.small)
                    .disabled(checkingUpdates)
                if checkingUpdates { ProgressView().controlSize(.small).tint(.white) }
            }
            if let updateStatus {
                Text(updateStatus)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .padding(.vertical, 4)
    }

    /// The answer stays in this window; a new version opens its sheet on the main window.
    private func checkForUpdates() {
        checkingUpdates = true
        updateStatus = nil
        Task {
            let outcome = await UpdateChecker.check()
            checkingUpdates = false
            UserDefaults.standard.set(Date(), forKey: AppSettings.Keys.lastUpdateCheck)
            switch outcome {
            case .newer(let release):
                appState.availableUpdate = release
                openWindow(id: "main")
                dismissWindow(id: "about")
            case .upToDate(let version):
                updateStatus = String(localized: "Kullandığınız \(version) sürümü en yeni sürüm.")
            case .failed(let reason):
                updateStatus = reason
            }
        }
    }

    // MARK: General

    private var general: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PDF belgelerini hızlıca açın, okuyun, arayın ve işaretleyin. Tamamen Swift ile yazılmış, yerel bir macOS uygulamasıdır; Electron ya da ek kütüphane gerektirmez ve hiçbir veri toplamaz.")
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                feature("square.on.square", "Sekmeler ve MacExplorer gibi ikili görünüm: iki PDF'i ya da aynı PDF'in iki yerini yan yana inceleyin")
                feature("sidebar.left", "Sayfa küçük resimleri ve yer imleri; kenar çubuğunun genişliği ayarlanabilir")
                feature("magnifyingglass", "Arka planda hızlı arama, tüm eşleşmeleri vurgulama")
                feature("highlighter", "Fosforlu kalem, altını ve üstünü çizme, yapışkan not ve sayfa üzerinde metin kutusu")
                feature("camera.viewfinder", "Bir bölgeyi (şema, tablo) yüksek çözünürlüklü resim olarak panoya kopyalama")
                feature("rotate.right", "Sayfa döndürme, seçili sayfaları ayrı PDF olarak kaydetme, başka bir PDF'i sona ekleme")
                feature("moon", "Gece ve sepya okuma modları; dosyanın kendisi değişmez")
                feature("clock.arrow.circlepath", "Kalınan yeri ve açık sekmeleri hatırlama, ⌘[ ile önceki konuma dönme")
            }

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "© \(AppInfo.year) \(AppInfo.developer)").font(.callout)
                Text("MacPdf özgür yazılımdır: GNU Genel Kamu Lisansı sürüm 3 ya da (isteğinize bağlı olarak) daha sonraki bir sürümünün (GPL-3.0-or-later) koşullarına göre kullanabilir, değiştirebilir ve yeniden dağıtabilirsiniz. Program hiçbir garanti olmaksızın sunulur.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Button { NSWorkspace.shared.open(AppInfo.repositoryURL) } label: {
                        Label("gitlab.com/freeware2/macpdf", systemImage: "link")
                    }
                    Button { NSWorkspace.shared.open(AppInfo.licenseURL) } label: {
                        Label("Lisans metni (\(AppInfo.license))", systemImage: "doc.text")
                    }
                }
                .buttonStyle(.link)
                .font(.callout)
                Button { NSWorkspace.shared.open(AppInfo.issuesURL) } label: {
                    Label("Hata bildir ya da öneride bulun", systemImage: "exclamationmark.bubble")
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
    }

    private func feature(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(Brand.red)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Usage

    private var usage: some View {
        VStack(alignment: .leading, spacing: 16) {
            tip("hand.raised", "Kaydırma ve yakınlaştırma",
                "Kaydır aracında sayfayı sol tıkla sürükleyin; diğer araçlarda Boşluk tuşunu basılı tutarak, fare tekerleğine basarak ya da sağ tuşla sürükleyin. ⌘ + fare tekerleği imlecin olduğu yere yakınlaştırır. Boşluk tuşuna kısaca basmak bir ekran aşağı iner (⇧ ile yukarı).")
            tip("highlighter", "İşaretleme",
                "İşaretle aracında metni seçtiğiniz anda seçili renk ve biçimle işaretlenir. Biçimi (fosforlu, altı çizili, üstü çizili) renklerin yanındaki menüden seçin. Bir işarete sağ tıklayarak rengini değiştirin ya da kaldırın.")
            tip("character.textbox", "Not ve metin kutusu",
                "Not aracı sayfaya katlanmış bir not simgesi bırakır. Metin aracı yazıyı doğrudan sayfanın üzerine yazar; boyutunu ve rengini seçebilir, kutuyu sürükleyerek taşıyabilirsiniz. Değişiklikler ⌘S ile PDF'e kaydedilir.")
            tip("camera.viewfinder", "Bölge kopyalama",
                "Bölge aracıyla bir şemayı ya da tabloyu çerçeveleyin; 300 dpi resim olarak panoya kopyalanır ve sunum, not ya da mesajlara yapıştırılabilir.")
            tip("rectangle.split.2x1", "İkili görünüm",
                "⌥⌘S pencereyi ikiye böler. Her panelin üstünde kendi sekmeleri vardır; tıkladığınız panel etkin olur ve araç çubuğu onun için çalışır. Aynı PDF'i iki panelde açarak bir yanda şemayı, öbür yanda açıklamayı görebilirsiniz.")
            tip("arrow.uturn.backward", "Önceki konuma dönme",
                "İçindekilerden, bir bağlantıdan ya da sayfa numarasıyla başka bir yere atladığınızda ⌘[ sizi geri götürür, ⌘] yeniden ileri. Farenin yan tuşları da çalışır.")

            VStack(alignment: .leading, spacing: 6) {
                Label("Klavye kısayolları", systemImage: "keyboard").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    shortcut("⌘O / ⌘T", "PDF aç")
                    shortcut("⌘W", "Sekmeyi kapat")
                    shortcut("Orta tık", "Sekmeyi kapatır")
                    shortcut("Tekerleğe bas + sürükle", "Her araçta sayfayı kaydırır")
                    shortcut("Sağ tık + sürükle", "Her araçta sayfayı kaydırır; sürüklemeden tıklamak menüyü açar")
                    shortcut("⇧⌘] / ⇧⌘[", "Sonraki / önceki sekme")
                    shortcut("⌘F / ⌘G", "Ara / sonrakini bul")
                    shortcut("⌘[ / ⌘]", "Önceki / sonraki konum")
                    shortcut("⌥⌘B", "Kenar çubuğu")
                    shortcut("⌥⌘S", "İkili görünüm")
                    shortcut("⌥⌘← / ⌥⌘→", "Etkin paneli değiştir")
                    shortcut("⌘L / ⌘R", "Sayfayı sola / sağa döndür")
                    shortcut("⌥⌘N", "Okuma modunu değiştir")
                    shortcut("⌥⌘0 … ⌥⌘6", "Araçlar")
                    shortcut("⇧⌘H", "Seçili metni işaretle")
                    shortcut("⌘+ / ⌘- / ⌘0", "Yakınlaştır / uzaklaştır / %100")
                    shortcut("⌘8 / ⌘9", "Sayfayı / genişliği sığdır")
                    shortcut("⌘Z / ⇧⌘Z", "Geri al / yinele")
                }
            }
        }
    }

    private func tip(_ icon: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).frame(width: 28).foregroundStyle(Brand.red)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func shortcut(_ keys: String, _ what: LocalizedStringKey) -> some View {
        GridRow {
            Text(verbatim: keys)
                .font(.system(.callout, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))
                .gridColumnAlignment(.trailing)
            Text(what).font(.callout)
        }
    }

    // MARK: System

    private var system: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Açık belgeler", systemImage: "doc.on.doc").font(.headline)
                if appState.tabs.isEmpty {
                    Text("Açık PDF yok").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(appState.tabs) { tab in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: tab.url.lastPathComponent).fontWeight(.medium)
                        Text(documentSummary(tab)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("Uygulamalar", systemImage: "app.connected.to.app.below.fill").font(.headline)
                status(FileRevealer.isMacExplorerInstalled, "MacExplorer",
                       FileRevealer.macExplorerURL?.path ?? String(localized: "Kurulu değil; dosyalar Finder'da gösterilir."))
                status(DefaultPDFViewer.isMacPdf, String(localized: "Varsayılan PDF uygulaması"),
                       NSWorkspace.shared.urlForApplication(toOpen: .pdf)?.lastPathComponent ?? "—")
            }

            VStack(alignment: .leading, spacing: 4) {
                Label("Ortam", systemImage: "desktopcomputer").font(.headline)
                Text(verbatim: "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)").font(.callout).foregroundStyle(.secondary)
                Text(verbatim: Bundle.main.bundleURL.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func documentSummary(_ tab: PDFTab) -> String {
        let attributes = tab.document.documentAttributes ?? [:]
        var parts = [String(localized: "\(tab.pageCount) sayfa"),
                     "PDF \(tab.document.majorVersion).\(tab.document.minorVersion)"]
        if let producer = attributes[PDFDocumentAttribute.producerAttribute] as? String, !producer.isEmpty {
            parts.append(producer)
        }
        if tab.document.isEncrypted { parts.append(String(localized: "şifreli")) }
        return parts.joined(separator: " · ")
    }

    private func status(_ ok: Bool, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(ok ? .green : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).fontWeight(.medium)
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        Text("PDF dosyalarınız yalnızca siz kaydedince değişir. MacPdf internete yalnızca güncellemeleri denetlemek için bağlanır.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
    }
}

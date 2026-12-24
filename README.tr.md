<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="MacPdf simgesi">
</p>

<h1 align="center">MacPdf</h1>

<p align="center">
  macOS için ücretsiz, açık kaynak ve yerel bir <b>PDF okuyucu ve işaretleme aracı</b>.<br>
  Tamamen Swift ile, SwiftUI ve PDFKit kullanılarak yazıldı; Electron ya da üçüncü taraf kütüphane yok.
</p>

<p align="center">
  <a href="README.md">🇬🇧 English</a> · <b>🇹🇷 Türkçe</b>
</p>

<p align="center">
  <a href="https://gitlab.com/freeware2/macpdf/-/releases/permalink/latest/downloads/MacPdf.zip"><img src="docs/download-button-tr.png" width="364" alt="MacPdf'i macOS için indir"></a>
</p>

<p align="center">
  <a href="https://gitlab.com/freeware2/macpdf/-/releases">Tüm sürümler</a> · <a href="#i̇ndirme-ve-kurulum">Kurulum adımları</a> · Arayüz Türkçe ve İngilizce
</p>

> [!warning] MacPdf'i ilk açtığınızda macOS engeller. Bu beklenen bir durumdur.
> MacPdf ücretsizdir ve Apple tarafından onaylanmamıştır (notarize edilmemiştir); bu yüzden ilk açılışta macOS uygulamayı *doğrulayamadığını* söyler ve açmaz. Yalnızca bir kez izin vermeniz yeterli:
>
> 1. Uyarıda **Bitti**'ye tıklayın. *Çöp Sepetine Taşı*'ya **tıklamayın**.
> 2. **Sistem Ayarları ▸ Gizlilik ve Güvenlik**'i açın ve **Güvenlik** bölümüne inin.
> 3. MacPdf'in engellendiğini söyleyen satırda **Yine de Aç**'a tıklayın ve parolanız ya da Touch ID ile onaylayın.
>
> Terminal'i mi tercih edersiniz? `xattr -dr com.apple.quarantine /Applications/MacPdf.app` komutunu çalıştırıp MacPdf'i açın.

## Ekran görüntüleri

### Okuma ve işaretleme

Kenar çubuğunda sayfa küçük resimleri, farklı renklerde vurgulamalar, altı çizili bir satır, yapışkan not ve doğrudan sayfaya yazılan bir metin kutusu. Her PDF kendi sekmesinde açılır.

<p align="center"><img src="docs/screenshots/main-window.png" alt="Sayfa küçük resimleri, vurgulamalar, yapışkan not ve metin kutusuyla MacPdf"></p>

### İkili görünüm

İki PDF ya da aynı PDF'in iki yeri yan yana (⌥⌘S). Her bölmenin kendi sekmeleri vardır; araç çubuğu tıkladığınız bölme için çalışır.

<p align="center"><img src="docs/screenshots/dual-view.png" alt="İkili görünüm: her bölmenin kendi sekmeleriyle yan yana iki PDF"></p>

### Gece okuma modu

Karanlıkta gözü daha az yoran gece okuma modu (⌥⌘N), koyu görünümle birlikte. Dosyanın kendisi değişmez.

<p align="center"><img src="docs/screenshots/night-dark.png" alt="Gece okuma moduyla koyu görünüm"></p>

<p align="center"><sub>Görüntüler İngilizce arayüzden ve örnek dosyalarla alınmıştır. Türkçeye Ayarlar'dan geçebilirsiniz; değişiklik MacPdf yeniden başlayınca etkili olur.</sub></p>

## Özellikler

**Okuma**
- **Sekmeler** (orta tık sekmeyi kapatır) ve MacExplorer'daki gibi **ikili görünüm** (⌥⌘S): her panelin kendi sekmeleri vardır; iki PDF'i ya da aynı PDF'in iki yerini yan yana inceleyebilirsiniz. Tıkladığınız panel etkin olur, araç çubuğu onun için çalışır
- Genişliği ayarlanabilen kenar çubuğunda **sayfa küçük resimleri ve yer imleri** (⌥⌘B)
- **Kalınan yeri hatırlar:** her PDF'in sayfası ve yakınlaştırması, çıkarken açık olan sekmeler
- İçindekilerden, bir bağlantıdan ya da sayfa numarasıyla atladıktan sonra **geri ve ileri** (⌘[ / ⌘]); farenin yan tuşları da çalışır
- **Gece ve sepya okuma modları** (⌥⌘N); dosyanın kendisi değişmez
- Arka planda hızlı arama, tüm eşleşmeleri vurgulama (⌘F, ⌘G)
- Tek sayfa, iki sayfa (kitap görünümü), sürekli akış; sayfayı ya da genişliği sığdırma, ⌘ + tekerlekle imlecin olduğu yere yakınlaştırma
- Her araçta Boşluk tuşunu basılı tutup, fare tekerleğine basıp ya da sağ tuşla sürükleyerek kaydırma (sürüklemeden sağ tıklamak menüyü açar)
- **Alana yakınlaştırma** aracı (⌥⌘6): büyütmek istediğiniz yeri çerçeveleyin; tıklamak 2 kat yakınlaştırır, ⌥ ile uzaklaştırır
- MacNote++'taki gibi **özelleştirilebilir araç çubuğu**: grupları taşıyın, gizleyin; sayfayı sola ve sağa döndürme düğmeleri

**İşaretleme**
- Altı renkte fosforlu kalem, altını çizme ve üstünü çizme; biçim ve renk tek bir açılır düğmeden seçilir
- Yapışkan notlar ve doğrudan sayfanın üzerinde yazılan **metin kutuları**; boyut ve renk küçük bir çubuktan seçilir. Notlar ve kutular sürüklenerek taşınır, metin her yakınlaştırmada keskin kalır
- **Bölge kopyalama:** bir şemayı ya da tabloyu çerçeveleyin, 300 dpi resim olarak panoya kopyalanır
- **İçerik silme:** Sil aracıyla yazı, resim, şekil ya da işaretleri seçin (tıklayın veya alanı çerçeveleyin) ve ⌫ tuşuna basın; ya da metni seçip ⌫ ile silin. Silinen, sayfanın içeriğinden çıkar, yalnızca üstü örtülmez; ⌘Z ile geri alın, ⌘S ile kaydedin
- **Tekrarlanan üst/alt bilgi:** Araçlar > Tekrarlanan Üst/Alt Bilgiyi Sil, sayfa numaraları dahil bunları bulur ve seçtiğiniz sayfalardan tek adımda siler. İsterseniz Sil aracıyla herhangi bir şeyi seçip sağ tıkla tüm sayfalardan silin
- **Belge bilgileri:** Dosya > Belge Bilgileri başlık, yazar, konu, anahtar kelimeler, tarihler, kullanılan uygulamalar ve XMP meta verisini gösterir; alanları düzenleyin ya da hepsini silin
- Her değişiklik geri alınabilir (⌘Z) ve PDF'e yalnızca kaydettiğinizde (⌘S) yazılır
- Belgedeki tüm not ve işaretlerin listesi

**Sayfalar**
- Sayfayı sola ya da sağa döndürme (⌘L / ⌘R)
- **Seçili sayfaları ayrı PDF olarak kaydetme**: `5`, `1-5`, `1-5, 8 10`, `12-` (sona kadar), `-3` (baştan), `9-6` (ters sıra)
- Belgenin sonuna **başka bir PDF ekleme**
- Yazdırma

**Diğer**
- Dosyayı kuruluysa **MacExplorer**'da, değilse Finder'da gösterme
- Açık, koyu ya da sistem görünümü; Türkçe ve İngilizce arayüz
- Ayarlardan PDF dosyaları için varsayılan uygulama yapılabilir

## Ayarlar

MacPdf › Ayarlar… (⌘,) ya da araç çubuğundaki dişli düğmesi ayarları ana pencerenin üzerinde açar. Her değişiklik anında kaydedilir.

- **Genel:** dil (MacPdf yeniden açılınca geçerli olur), görünüm, son oturumu yeniden açma, kalınan yeri hatırlama, konum geçmişini tutma ya da tutmama, son açılan dosyalar menüsü, varsayılan PDF uygulaması
- **Görüntü:** açılış yakınlaştırması, sayfa düzeni, sayfaların arkasındaki renk, okuma modu, sayfalar arası boşluk, kenar çubuğu
- **Araç Çubuğu:** grupları gösterme, gizleme ve sıralama; canlı düzenleme modu; büyük ekranlar için düğme boyutu (%100–%200)
- **Araçlar ve Kısayollar:** başlangıç aracı, işaretleme biçimi ve rengi, arama eşleşmelerini vurgulama, kısayol listesi
- **Güncellemeler:** günde bir kez GitLab'dan yeni sürüm denetler. **Şimdi Güncelle** ile MacPdf yeni sürümü indirir, SHA-256 özetini ve imzasını doğrular, kendini değiştirir ve yeniden açılır. Onayınız olmadan hiçbir şey kurmaz

## İndirme ve kurulum

Paket Apple Silicon ve Intel Mac'lerde çalışır; macOS 14 ya da üstü gerekir.

1. En son sürümü yukarıdaki [indirme düğmesiyle](https://gitlab.com/freeware2/macpdf/-/releases/permalink/latest/downloads/MacPdf.zip) indirin ya da [Sürümler](https://gitlab.com/freeware2/macpdf/-/releases) sayfasından bir sürüm seçin.
2. Zip dosyasını açın. Safari genellikle kendisi açar ve İndirilenler'de bir `MacPdf` klasörü belirir; açmazsa zip'e çift tıklayın.
3. O klasördeki `MacPdf.app`'i **Uygulamalar**'a sürükleyin. Yanındaki `LICENSE.txt` lisans metnidir; kurulması gerekmez.
4. MacPdf'i açın. **İlk açılışta macOS engeller:** yukarıda anlatıldığı gibi bir kez izin verin. *Yine de Aç* görünmüyorsa MacPdf'i bir kez daha açmayı deneyin: düğme ancak bir açma denemesinden sonra çıkar.

### İndirilen dosyayı doğrulama

Zip'i sürüm notlarındaki SHA-256 değeriyle karşılaştırın:

```bash
shasum -a 256 ~/Downloads/MacPdf.zip
```

## Kaynaktan derleme

Xcode 15.3 ya da üstü ve macOS 14 ya da üstü gerekir.

```bash
git clone https://gitlab.com/freeware2/macpdf.git
cd macpdf
scripts/build_app.sh              # build/MacPdf.app
scripts/build_app.sh --universal  # Apple Silicon + Intel
scripts/build_app.sh --install    # /Applications'a kopyalar
scripts/build_app.sh --zip        # build/release/MacPdf.zip ve SHA-256 dosyası
scripts/build_app.sh --universal --install  # seçenekler birleştirilebilir
swift test                        # birim testleri
```

## Kısayollar

| Kısayol | İşlem |
|---|---|
| ⌘O / ⌘T | PDF aç |
| ⌘W / orta tık | Sekmeyi kapat |
| Tekerleğe bas + sürükle | Her araçta sayfayı kaydır |
| Sağ tık + sürükle | Her araçta sayfayı kaydır; sürüklemeden tıklamak menüyü açar |
| ⇧⌘] / ⇧⌘[ | Sonraki / önceki sekme |
| ⌥⌘S | İkili görünüm |
| ⌥⌘← / ⌥⌘→ | Sol / sağ panel |
| ⌘[ / ⌘] | Önceki / sonraki konum |
| ⌥⌘B | Kenar çubuğu |
| ⌘F / ⌘G | Ara / sonrakini bul |
| ⌥⌘0 … ⌥⌘7 | Kaydır, Seç, İşaretle, Not, Metin, Bölge, Yakınlaştır, Sil |
| ⌫ | Seçili metni ya da Sil aracıyla seçilenleri siler |
| ⇧⌘H / ⇧⌘U / ⇧⌘X | Seçimi fosforlu işaretle / altını çiz / üstünü çiz |
| ⌘L / ⌘R | Sayfayı sola / sağa döndür |
| ⌥⌘N | Sonraki okuma modu |
| ⌘+ / ⌘- / ⌘0 | Yakınlaştır / uzaklaştır / %100 |
| ⌘8 / ⌘9 | Sayfayı / genişliği sığdır |
| ⇧⌘E | Sayfaları ayrı PDF olarak kaydet |
| ⌘I | Belge bilgileri |
| ⌘Z / ⇧⌘Z | Geri al / yinele |

## Proje yapısı

```
Sources/MacPdf/
  Models/    Sekmeler, ayarlar, oturum, sayfa aralıkları, güncelleyici
  Views/     SwiftUI pencereleri ve PDF görünümü (InteractivePDFView)
Tests/       Birim testleri
scripts/     Uygulama derleme, simge, çeviri denetimi
Resources/   Info.plist, simge, çeviriler (tr.lproj, en.lproj)
```

### Çeviriler

Arayüz metinleri kaynak kodda Türkçe yazılır ve aynı zamanda çeviri anahtarıdır. İngilizce metinler `Resources/en.lproj/Localizable.strings` içinde, tekil/çoğul biçimler `Localizable.stringsdict` içindedir. Yeni bir metin eklediğinizde iki dilde de bulunduğunu denetleyin:

```bash
scripts/check_strings.sh
```

## Lisans

Telif hakkı © 2026 Rafet SAPANCI

MacPdf özgür yazılımdır: [GNU Genel Kamu Lisansı](LICENSE) sürüm 3 ya da (isteğinize bağlı olarak) daha sonraki bir sürümünün (GPL-3.0-or-later) koşullarına göre kullanabilir, değiştirebilir ve yeniden dağıtabilirsiniz. Değiştirilmiş sürümleri dağıtırsanız kaynak kodlarını aynı lisansla sunmanız gerekir. Program **hiçbir garanti olmaksızın** sunulur; ayrıntılar için [LICENSE](LICENSE) dosyasına bakın.

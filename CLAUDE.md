# CLAUDE.md — Tente

Tente, Burak'ın Canopy 2'yi (getcanopy.pro, ücretli Dynamic Island uygulaması) **görsel olarak birebir** taklit eden, ama daha az performans yiyen kendi macOS çentik uygulaması.
Burak ile **Türkçe** konuş. Kısa ve direkt ol, övgü yok.

## Burak'ın kuralları
- Hedef: Canopy ile görsel olarak aynı, daha hafif. Referanslar `docs/reference/` içinde (Canopy ekran görüntüleri).
- Mac'inde asla sık aralıklı döngü (polling) çalıştırma. M2 Air'de "yüksek enerji" uyarısı çıktı.
- Canopy'nin dosyalarını (AirPods .mov, sesler, ikon, görseller) kopyalama. Görünümü kendin üret.
- Boring Notch kodu GPL. Kopyalama, sadece davranışı taklit et.
- Dışarıda kalan özellikler: Portal (iPhone'dan dosya), Face ID, uygulama başına EQ, lisans ekranı.

## Derleme
- `bash Scripts/build.sh` komutu `build/Tente.app` ve `dist/Tente.dmg` üretir. Command Line Tools (macOS 26 SDK) ve cmake gerekir. Script MediaRemoteAdapter'ı kendisi indirip derler.
- `main`'e her push'ta GitHub Actions (macos-15, Xcode 26) derler ve DMG'yi `latest` release olarak yayınlar.
- **Yerelde macOS 27 SDK ile derlenmiyor:** SDK 27'de `@State` bir makro ve eklentisi (`SwiftUIMacros`) sadece tam Xcode'da var. Command Line Tools'taki 26.5 SDK ile derle (CI de SDK 26 kullanıyor):
  ```bash
  SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk bash Scripts/build.sh
  pkill -x Tente
  open build/Tente.app
  ```
- Her yeni ad-hoc imzalı derleme macOS için yeni uygulama sayılır. Bluetooth gibi izinleri yeniden sorar.
- **Ekran görüntüsü (Claude için):** Claude Code'un kabuğu Ekran Kaydı izni alamıyor, çünkü süreci Claude uygulamasından "disclaimed". Bunun yerine `bash Scripts/make-tenteshot.sh` ile `build/TenteShot.app` bir kez derlenir, Burak ona Ekran Kaydı izni verir (verildi, 2 Ara 2026). Sonra: `open -W -n build/TenteShot.app --args -x -R 355,0,760,300 /mutlak/yol/notch.png`. Çıktı yolu **mutlak** olmalı. TenteShot'ı yeniden derleme, izin sıfırlanır.

## Performans kuralı: sürekli %1 CPU altı
Burak'ın Mac'i ısınıyordu. 2 Ara 2026'da ölçüldü ve düzeltildi:

| Durum | Önce | Sonra |
|---|---|---|
| Boşta, fare hareket ederken | %1,3 CPU, ~77 uyanma/sn | %0, 0 uyanma/sn |
| Müzik çalarken (compact) | Tente %5,3, WindowServer %35 | Tente ~%0,1, WindowServer'a ek yük yok |

- **Global fare monitörü kullanma.** Her fare hareketinde uygulamayı uyandırıyor. Bunun yerine çentiğin üstünde `SensorPanel` var: %1 siyah, görünmez bir pencere, tracking area ile giriş/sürükleme algılıyor. Fare monitörleri sadece imleç adadayken açılıyor ve ada sakinleşince kendilerini kaldırıyor (`NotchController.installMonitors/removeMonitors`).
- **Sürekli animasyonu SwiftUI ile yapma** (`TimelineView`, `repeatForever`). Core Animation kullan: render server yürütür, uygulama uyanmaz. Örnek: `Visualizer` (`Glyphs.swift`), CAKeyframeAnimation ve `preferredFrameRateRange` 20 fps.
- Görünmeyen animasyonu durdur (visualizer kapalıysa `playing: false`).
- Ölçüm: `ps -p <pid> -o time=` farkı (30 sn) ve `top -l N -s 5 -pid <pid> -stats pid,cpu,idlew`. WindowServer'ı Tente açık/kapalı sırayla karşılaştır, kendi başına %5–30 arasında oynuyor.
- Açık kalan iş: ada açıkken `MarqueeText` (`repeatForever`) ve 0,4–0,5 sn'lik `TimelineView`'lar CPU harcıyor. Sadece hover sırasında, yine de CA'ya taşınabilir.

## Mimari (Sources/Tente)
| Klasör / dosya | İçerik |
|---|---|
| `App/` | `main`, `AppDelegate` (servisleri başlatır, menü çubuğu, Ayarlar penceresi), `Prefs` (UserDefaults'a bağlı hesaplanan özellikler) |
| `Media/NowPlaying` | MediaRemoteAdapter'ı `/usr/bin/perl` üzerinden çalıştırır, JSON akışı okur. Son çalınan şarkıyı saklar. Oynat'a basılınca Music/Spotify'ı açar. |
| `Media/` (diğer) | `Lyrics` (LRCLIB), `Palette` (albüm renkleri), `AudioOutput` (CoreAudio) |
| `System/` | `Sensory` (ses/parlaklık), `Battery`, `Accessories` + `GalaxyBuds` (Buds2 pili, RFCOMM üzerinden), `Focus` (DND veritabanı, Tam Disk Erişimi ister), `Weather` (Open-Meteo), `Overlays` |
| `Notch/NotchController` | Ekran başına panel. Hover: 0,3 sn gecikme, haptic, açılış yayı 0.42/0.8, kapanış 0.45/1.0. Fare olaylarını global monitor ile izler, polling yok. |
| `Notch/IslandModel`, `IslandViews` | Durumlar (idle/compact/overlay/expanded), Canopy ölçülerinde oynatıcı (360×184 pt gövde) |
| `Notch/BackdropGlass` | Liquid Glass: Apple'ın yapısıyla backdrop + `glassBackground` + SDF şekli. Aşağıya bak. |
| `Notch/NotchController` → `SensorPanel` | Çentik üstündeki görünmez sensör penceresi (performans kuralı). |
| `LockScreen/` | SkyLight ile kilit ekranı kartı, widget satırı, Full Art |
| `Settings/` | Canopy düzeninde ayarlar penceresi |

## Liquid Glass (Canopy'deki gibi): ÇALIŞIYOR (2 Ara 2026)
Hedef görüntü: `docs/reference/canopy-glass-player.png`. Arkası net, kenarlarda güçlü mercek kırılması ve gökkuşağı saçağı, üstte siyahtan şeffafa geçiş.

**Yapı** (`NSGlassEffectView`'in katman ağacı ekranda görünen bir pencerede dökülerek bulundu):
```
CABackdropLayer  windowServerAware=1, filters=[glassBackground]
  └ CASDFLayer  name="@0"        ← filtrenin inputSourceSublayerName'i
      └ CALayer
          └ CASDFElementLayer   şekil (cornerRadius, cornerCurve continuous)
```
- `glassBackground` bu SDF katmanı olmadan **hiçbir şey çizmez**. Eski denemenin tamamen şeffaf olmasının sebebi buydu.
- Alt görünümü olmayan NSView'de `layout()` çağrılmıyor. SDF boyutu `setFrameSize` içinde güncellenmeli, yoksa köşeler gönye gibi kırılıyor.
- Apple'ın clear cam değerleri: inner refraction -60/20, blur 10, face white 0.8, highlight 0.4. Aberration anahtarları (`inputAberrationAmount/Height/Offset/Angle`) Apple'da boş, Canopy dolduruyor.
- Canopy'ye ayarlanmış 1× değerler `BackdropGlass.apply` içinde: refraction -55 / yükseklik 24, aberration 0.6, blur 0.6. Kaydırıcılar (Ayarlar ▸ Media) bunları çarpıyor. Prefs anahtarları `glass2*`, eski `glass*` anahtarları hiç çalışmadığı için bırakıldı.
- `scale` 0.5 ile 1.0 arasında görünür fark yok, 1.0 kullanılıyor.
- Ayar yaparken ayrı test penceresi kullan: aynı `BackdropGlass.swift` + referans duvar kağıdı arka planı + TenteShot. Değerler komut satırından verilir, çok hızlı.

**Denenip bırakılanlar:** `.glassEffect(.clear)` (buzlu), duvar kağıdını Metal ile bükmek (pencereleri göstermiyor), açıldıktan sonra KVC ile cam katmanını kurcalamak (geç ve bozuk), ekran dışı pencereden değer okumak (`SystemGlass`, silindi; pencere hiç kapanmıyordu).

**Kalan:** Gerçek çentikte açık renkli arka plan önünde Burak'ın göz kontrolü. Açılış animasyonunda efektin ilk karede olduğunu gözle doğrula.

## Kilit ekranı Full Art: ÇALIŞIYOR (2 Ara 2026)
- **Ölçüm** (her space seviyesinde renkli şerit açan deneme uygulamasıyla): Kilit ekranı opak, duvar kağıdını, saati ve parola alanını tek katmanda çiziyor. Seviye ≤300 ve normal pencereler kilitliyken hiç görünmüyor. 350 ve 400 görünüyor ama **saatin ve parola alanının üstünde** kalıyor. Yani kapağı sistem saatinin altına koymanın yolu yok.
- **Çözüm (Canopy gibi):** Tam ekran kapak penceresi (bulanıklık 3) sistem saatini örtüyor. `LockClock` aynı yere kendi tarih ve saatini çiziyor: tarih %10,7'de 26 pt, saat %18,6'da 130 pt, kapak rengine boyalı, dakikada bir güncelleniyor. Avatar ve parola alanı altta kalıyor, Touch ID ve parola yazmak çalışıyor.
- Ayar: Ayarlar ▸ Lock Screen ▸ Full Art (`fullArt`, varsayılan kapalı). Burak'ın Mac'inde açıldı.
- **Sadece hareketli kapakta:** Canopy gibi, Full Art sadece Apple Music'in hareketli kapağı (motion artwork) olan albümlerde açılıyor. Düz kapak tam ekranda bozuk görünüyordu. Kapak `Media/MotionArtwork.swift`'ten geliyor:
  - iTunes Search API → albüm id → `music.apple.com/<mağaza>/album/<id>` sayfasındaki `motionDetailSquare` → `video` (HLS `.m3u8`). Hesap ya da token gerekmiyor.
  - Albüm başına bir kez aranıyor ve önbelleğe alınıyor. Önce yerel mağaza, sonra `us`.
  - AVPlayer sadece kilitliyken ve Full Art açıkken çalışıyor: sessiz, döngüde, en fazla 2048 px. Aynı oynatıcı büyük kapakta ve tam ekran arka planda.
  - Örnekler: Yeat – AftërLyfe ve Silk Sonic'te var, Robin S. – Show Me Love'da yok.
- **Tıklama:** Büyük kapağa ya da arka plana tıklayınca normal kilit ekranı gelir. Karttaki küçük kapağa tıklayınca Full Art geri gelir. Sadece gerçek bir tıklama sayılır (basıp aynı yerde bırakma).
- **Kart kilitliyken yeniden oluşturulmaz,** sadece yeri animasyonla değişir. İki cam kartın üst üste solması beyaz-mor bozulma yapıyordu.
- **SwiftUI `clipShape` ve `.shadow` AppKit görünümünde (AVPlayerLayer) güvenilmez:** Köşeyi katmanın kendisi yuvarlamalı. Gölge pencereden taşınca kare bir çerçeve olarak kesiliyor.
- Kilitliyken ekran görüntüsü TenteShot ile alınabiliyor: kilitlenmeyi `com.apple.screenIsLocked` bildirimiyle bekleyen küçük bir izleyici, 4 sn sonra TenteShot'ı çalıştırıyor.

## Diğer bekleyenler
- Kilit ekranı widget satırının konumu (`LockScreen.swift`, saat altı, ekranın %26'sı) gerçek kilit ekranında henüz kontrol edilmedi.
- Galaxy Buds2 pil okuma gerçek cihazda test edilmedi.

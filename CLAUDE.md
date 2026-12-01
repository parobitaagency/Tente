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
- Yerelde hızlı test:
  ```bash
  bash Scripts/build.sh
  pkill -x Tente
  open build/Tente.app
  ```
  Çentik bölgesinin ekran görüntüsü için: `screencapture -x -R <x>,0,<w>,<h> /tmp/notch.png`. Terminal'e Ekran Kaydı izni gerekir.

## Mimari (Sources/Tente)
| Klasör / dosya | İçerik |
|---|---|
| `App/` | `main`, `AppDelegate` (servisleri başlatır, menü çubuğu, Ayarlar penceresi), `Prefs` (UserDefaults'a bağlı hesaplanan özellikler) |
| `Media/NowPlaying` | MediaRemoteAdapter'ı `/usr/bin/perl` üzerinden çalıştırır, JSON akışı okur. Son çalınan şarkıyı saklar. Oynat'a basılınca Music/Spotify'ı açar. |
| `Media/` (diğer) | `Lyrics` (LRCLIB), `Palette` (albüm renkleri), `AudioOutput` (CoreAudio) |
| `System/` | `Sensory` (ses/parlaklık), `Battery`, `Accessories` + `GalaxyBuds` (Buds2 pili, RFCOMM üzerinden), `Focus` (DND veritabanı, Tam Disk Erişimi ister), `Weather` (Open-Meteo), `Overlays` |
| `Notch/NotchController` | Ekran başına panel. Hover: 0,3 sn gecikme, haptic, açılış yayı 0.42/0.8, kapanış 0.45/1.0. Fare olaylarını global monitor ile izler, polling yok. |
| `Notch/IslandModel`, `IslandViews` | Durumlar (idle/compact/overlay/expanded), Canopy ölçülerinde oynatıcı (360×184 pt gövde) |
| `Notch/BackdropGlass`, `SystemGlass` | Liquid Glass denemesi. **Şu an çalışmıyor**, aşağıya bak. |
| `LockScreen/` | SkyLight ile kilit ekranı kartı, widget satırı, Full Art |
| `Settings/` | Canopy düzeninde ayarlar penceresi |

## AÇIK GÖREV: Liquid Glass (Canopy'deki gibi)
Hedef görüntü: `docs/reference/canopy-glass-player.png`.
- Arkadaki gerçek ekran (pencereler dahil) net görünür, buzlu değil.
- Kenarlarda güçlü mercek kırılması ve ince gökkuşağı saçağı (chromatic aberration) var.
- Üstte çentik çevresinde siyahtan şeffafa giden bir geçiş var.
- Açılış animasyonu bozulmamalı. Efekt gecikmeyle sonradan "pat" diye gelmemeli.

### Denenenler ve sonuçları
1. **SwiftUI `.glassEffect(.clear)`:** Buzlu görünüyor. Yüzen panelde Apple camı arkayı sadece bulanıklaştırıyor.
2. **Duvar kağıdını Metal shader ile bükmek:** Yanlış yaklaşım. Pencereleri göstermiyor, dinamik duvar kağıtlarında bozuluyor. Kaldırıldı.
3. **Açıldıktan sonra SwiftUI cam katmanlarını KVC ile kurcalamak (GlassTuner):** Efekt birkaç saniye sonra ve bozuk görünüyordu. Kaldırıldı.
4. **Şu anki deneme: kendi `CABackdropLayer` katmanı (`windowServerAware = true`) + `CAFilter filterWithType:"glassBackground"`.**
   - Sonuç: tamamen şeffaf, hiçbir efekt yok, kaydırıcılar bir şey değiştirmiyor (`docs/reference/tente-glass-broken.png`).
   - Filtrenin 78 inputKey'inin hepsi `nil` geliyor. Liste `~/Downloads/Tente-glass.txt` içinde.
   - Ekran dışı pencerede SwiftUI camından değer okuma (`SystemGlass.capture`) **hiçbir şey bulamadı**. Pencere -6000,-6000 konumunda, muhtemelen hiç render edilmiyor.

### Canopy'nin binary'sinden çıkanlar (`strings`)
- Kullandığı sınıflar:
  - `CABackdropLayer` (`setWindowServerAware:`, `samplesWindowServer`, `scale`, `marginWidth`, `tracksLuma`)
  - `CAFilter filterWithType:` ile `"glassBackground"`
  - `NSGlassEffectView` ve private `variant` / `_subvariant`
  - `CASDFLayer`, `CASDFElementLayer`, `CASDFGlassHighlightEffect`, `CASDFOutputEffect`, `SwiftUI.SDFLayer`, `SDFPortalLayer`
  - SwiftUI `layerEffect` ve `colorEffect` shader'ları, `default.metallib`
- `GlassEffectView` coordinator alanları: `appliedVariant`, `appliedSubvariant`, `cornerRadius`, `blackCap`, `squareTop`, `aberration`, `aberrationHeight`, `saturation`, `refraction`, `refractionReach`, `shadowOpacity`, `rimAmount`, `rimThickness`, `rimAngle`, `frost`, `faceTint`, `backdropRef`, `quality`, `clear`, `alpha`, `regularStyle`, `refractionTuned`, `subvariantName`.
- Anahtar yolu: `filters.glass.inputBlurRadius`.

Bu bulgulardan çıkan tahmin: Canopy bir `NSGlassEffectView` (muhtemelen private `_variant` ile) oluşturuyor. Sonra içindeki `CABackdropLayer`'ı bulup `windowServerAware` yapıyor ve filtre değerlerini (refraction, aberration, blur) değiştiriyor. `glassBackground` filtresi muhtemelen bir SDF katmanı (`inputSourceSublayerName`) olmadan bir şey çizmiyor.

### Önerilen sonraki adımlar (yerelde, ekran görüntüsüyle doğrulayarak)
1. **Ekranda görünen** bir pencerede `NSGlassEffectView` (style `.clear`) oluştur. Katman ağacını dök: sınıf adları, filtre adları, her inputKey'in değeri. Böylece Apple'ın gerçek değerleri ve yapısı görülür.
2. `NSGlassEffectView`'in private `_variant` değerlerini dene ve hangisinin Canopy'ye en yakın olduğunu ekran görüntüleriyle karşılaştır.
3. O ağaçtaki backdrop'u `windowServerAware` yap. Filtre değerlerini **oluşturma anında** ayarla, açılış animasyonu sırasında değil.
4. Ayarlar ▸ Media'daki Refraction / Rainbow / Frost / Rim Light kaydırıcılarını gerçekten çalışan parametrelere bağla.
5. Her denemede çentiğin ekran görüntüsünü al ve `docs/reference/canopy-glass-player.png` ile karşılaştır.

## Diğer bekleyenler
- Kilit ekranı widget satırının konumu (`LockScreen.swift`, saat altı, ekranın %26'sı) sadece tahmin, gerçek Mac'te kontrol et.
- Galaxy Buds2 pil okuma gerçek cihazda test edilmedi.

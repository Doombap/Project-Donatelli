# Project Donatelli — CarPlay Infotainment Plan (`carplay_bridge`)

> **Durum:** Planlama Tamamlandı (Henüz kod yazılmadı)  
> **Mimari:** Hibrit **Rust GDExtension (`carplay_bridge.dll`)** + **Godot 4.8 UI (`SubViewport`)**  
> **Hedef:** Araba içinde hem **Spotify / müzik kontrolü** hem de **video (YouTube / tarayıcı penceresi)** açabilmek; oyunu ağırlaştırmadan (gömülü Chromium / `godot_cef` **kullanmadan**) en yüksek FPS’i korumak.  
> **Platform:** Windows 10/11 x86_64 (Linux/macOS için ileride soyut arayüz bırakılacak).

---

## 1. Genel Mimari

```text
[Spotify / YouTube Music / Chrome / Edge]
          │
          ├──► (Müzik) Windows SMTC API ──────────────┐
          │                                            ▼
          └──► (Video) Windows.Graphics.Capture ─► [Rust: carplay_bridge.dll]
                                                   (arka thread, ~1-3 MB)
                                                         │
                                                         ▼ (GDScript API)
                                                [Godot 4.8: CarPlay UI]
                                             (SubViewport → 3D Göğüs Ekranı)
                                                         │
                                                         ▼ (Online: Sadece metin!)
                                                [Steam / ENet Metadata Sync]
```

### Temel Performans Kuralları
- **Asla `godot_cef` (gömülü tarayıcı) kullanma** (+150–300 MB disk, ikinci Chromium GPU/RAM süreci).
- **Video yakalama boyut sınırı:** Kaynak pencere 1080p/4K olsa bile Rust tarafında **`640×360` veya `854×480`** boyutuna küçült, **`24–30 FPS`** ile sınırla.
- **Sıfır main-thread blokajı:** Hem SMTC hem `Windows.Graphics.Capture` ayrı bir arka worker thread’de çalışmalı; Godot her karede sadece hazır veriyi/frame’i okur.
- **Otomatik uyku (Auto-Pause):** Dış kameraya (`CHASE`) geçildiğinde veya araçtan inildiğinde video yakalama durdurulur (`set_capture_paused(true)`) → **0% GPU/CPU yükü**.
- **Online telif & bant genişliği kuralı:** Video/ses akışı **asla** ağdan gönderilmez. Online’da yalnızca isteğe bağlı **metin metadata** (*şarkı adı, sanatçı, isteğe bağlı YouTube linki*) paylaşılır.

---

## 2. İş Bölümü — Bölüm A: Rust Tarafı (`carplay_bridge.dll`)

*(Bu bölümü Rust yazan/yazdıran taraf doğrudan referans olarak kullanabilir.)*

### Önerilen Crate’ler
- `godot` (`gdext`) — Godot 4.8 uyumlu GDExtension bağlantısı (`FiringOrder` ile aynı yaklaşım)
- `windows` — Şu özellikler:
  - `Media_Control` (SMTC: GlobalSystemMediaTransportControlsSessionManager)
  - `Graphics_Capture` (`Windows.Graphics.Capture`)
  - `Graphics_DirectX_Direct3D11` (staging texture / frame okuma)
  - `Win32_UI_WindowsAndMessaging` (açık pencereleri listeleme: `EnumWindows`, başlık/HWND)
  - `Storage_Streams` (albüm kapağı bytes okuma)
- `image` (isteğe bağlı) — Hızlı downsample / BGRA → RGBA dönüşümü
- `crossbeam-channel` veya `parking_lot` — Worker thread ↔ Godot ana thread arası kilitlenme riski olmayan ring buffer / son kare paylaşımı

### Proje Yapısı (Öneri)
```text
carplay_bridge/
├── Cargo.toml
└── src/
    ├── lib.rs            # GDExtension giriş noktası & CarPlayBridgeNode kaydı
    ├── smtc.rs           # Windows SMTC: now playing, albüm kapağı, play/pause/next/prev
    ├── window_list.rs    # Açık pencereleri listeleme (HWND + başlık + ikon)
    ├── capture.rs        # Windows.Graphics.Capture worker thread + downscale (640x360)
    └── node.rs           # Godot'ya açılan CarPlayBridgeNode API
```

### Godot’ya Açılacak Sınıf & API Kontratı (`CarPlayBridgeNode extends Node`)

#### A) Medya Kontrolü (SMTC — Spotify, YouTube Music, Chrome vb.)
| Metot | Dönüş | Açıklama |
| :--- | :--- | :--- |
| `get_now_playing() -> Dictionary` | `{active: bool, title: String, artist: String, album: String, app: String, is_playing: bool, position_s: float, duration_s: float}` | Son okunan medya bilgisi (arka thread cache’inden, bloklamaz). |
| `get_thumbnail_bytes() -> PackedByteArray` | PNG/JPEG bytes | Şarkı değiştiğinde albüm kapağı bytes (boşsa yeni kapak yok). |
| `get_thumbnail_version() -> int` | `int` | Kapak güncellenince artan sayaç (gereksiz decode önler). |
| `media_play_pause() -> void` | — | Oynat / Duraklat komutu gönderir. |
| `media_next() -> void` | — | Sonraki parçaya geçer. |
| `media_prev() -> void` | — | Önceki parçaya döner. |
| `media_seek(position_s: float) -> void` | — | Destekleyen oynatıcılarda zamana sarar. |

#### B) Pencere Yakalama (Video — YouTube / Tarayıcı / Uygulama)
| Metot | Dönüş | Açıklama |
| :--- | :--- | :--- |
| `list_windows() -> Array` | `Array[Dictionary]` (`{hwnd: int, title: String}`) | Yakalanabilir görünür pencerelerin listesini döndürür. |
| `start_capture(hwnd: int, target_w: int, target_h: int, max_fps: int) -> bool` | `bool` | Seçili pencereyi arka thread’de yakalamaya başlar (varsayılan: `640, 360, 24`). |
| `stop_capture() -> void` | — | Yakalamayı durdurur ve D3D11 kaynaklarını serbest bırakır. |
| `set_capture_paused(paused: bool) -> void` | — | Dış kameradayken veya ekran kapalıyken frame yakalamayı uyutur. |
| `is_capturing() -> bool` | `bool` | Aktif yakalama durumu. |
| `has_new_frame() -> bool` | `bool` | Godot’nun çekeceği yeni RGBA karesi var mı? |
| `get_frame_width() -> int` / `get_frame_height() -> int` | `int` | Çıktı boyutları. |
| `copy_frame_rgba() -> PackedByteArray` | RGBA8 bytes | Son kareyi Godot `Image.create_from_data(...)` için kopyalar. |

### Bilinen Teknik & Yasal Sınırlar
- **DRM / Siyah Ekran:** Netflix veya korumalı Spotify Web video içerikleri `Windows.Graphics.Capture` altında siyah çıkabilir. Normal YouTube videoları genelde çalışır; siyah ekran olursa tarayıcıda *donanım hızlandırmayı kapatmak* çözüm olabilir.
- **Pencere Küçültme (Minimize):** Windows, tamamen küçültülmüş (minimized) pencerelerden kare vermez — pencere arka planda kalabilir ama simge durumuna küçültülmemelidir.
- **Sadece Windows 10/11:** `carplay_bridge.gdextension` sadece `windows.x86_64` olarak işaretlenmeli; diğer platformlarda Godot kodu `ClassDB.class_exists(&"CarPlayBridgeNode")` ile kontrol edip sessizce kapalı moda geçmeli.

---

## 3. İş Bölümü — Bölüm B: Godot Tarafı (Arkadaşın Yapabileceği Kısım)

### Görevler
1. **CarPlay 2D Arayüzü (`scenes/ui/carplay_screen.tscn` + `scripts/ui/carplay_ui.gd`):**
   - `SubViewport` (önerilen boyut: `854×480` veya `1024×576`).
   - **Alt Dock / Sekmeler:**
     1. **Ana Sayfa (Dashboard):** Saat, hız (km/h), vites, küçük Spotify kartı, hızlı durum (Far, ABS, TCS, ESC, Boost).
     2. **Müzik (Spotify / SMTC):** Albüm kapağı, şarkı/sanatçı adı, ilerleme çubuğu, `⏮ / ⏯ / ⏭` butonları.
     3. **Video (Pencere Yakalama):** `Pencere Seç` dropdown (`list_windows()`), `Başlat / Durdur` butonu, tam ekran `TextureRect` (`ImageTexture`).
     4. **Araç / Telemetri:** Lastik yüzeyleri, G-Force, çekiş tipi (FWD/RWD/AWD), canlı boost/RPM barı.
2. **3D Araç İçi Ekran Bağlantısı:**
   - Araç göğsündeki ekran mesh’ine (Civic EK9 / GR Supra / Impreza 22B) `ViewportTexture` (`StandardMaterial3D` → `emission_enabled = true`, `emission_texture = viewport_tex`, `emission_energy_multiplier = 0.85`).
   - Sürüş sırasında kontrol: Hem **fare tıklaması** (ekran büyütülünce) hem de **kısayol tuşları** (ör. `F7` ekranı büyüt/küçült, `Media Play/Pause / Next / Prev`).
3. **Performans Bağlantısı (Otomatik Uyku):**
   - Oyuncu `COCKPIT` dışındaki bir kameraya geçtiğinde veya araçtan indiğinde `carplay_bridge.set_capture_paused(true)`.
   - `COCKPIT` veya büyük CarPlay paneline geçince `set_capture_paused(false)`.
   - Yeni kare geldiğinde (`has_new_frame()`):
     ```gdscript
     var bytes := bridge.copy_frame_rgba()
     _img.set_data(w, h, false, Image.FORMAT_RGBA8, bytes)
     _tex.update(_img)
     ```
4. **Opsiyonel Online Metadata Paylaşımı:**
   - İstenirse `NetworkManager` üzerinden 5–10 saniyede bir veya şarkı değişince sadece `{title, artist}` bilgisini diğer oyunculara gönder (video/ses akışı yok).

### Godot Eklenti Yolu (Öneri)
```text
addons/carplay_bridge/
├── bin/carplay_bridge.dll
├── carplay_bridge.gdextension
├── plugin.cfg
└── scripts/
    └── carplay_controller.gd
```

---

## 4. Aşamalı Uygulama Sırası

- **Aşama 1 (UI Temeli — Rust olmadan bile başlanabilir):** `SubViewport` CarPlay arayüzü + Saat / Hız / Araç Bilgisi + 3D göğüs ekranı yerleşimi.
- **Aşama 2 (Rust — Müzik/SMTC):** `get_now_playing()`, albüm kapağı, oynat/duraklat/ileri/geri.
- **Aşama 3 (Rust — Video/WGC):** `list_windows()`, `start_capture(hwnd, 640, 360, 24)`, `set_capture_paused(bool)`.
- **Aşama 4 (Cila & Online Metadata):** Kısayollar, araç içi parlaklık/gece modu (farlar açılınca ekranı %30 kısma), isteğe bağlı *"Arkadaşın şu an X dinliyor"* göstergesi.

---

## 5. Başarı Kriterleri (Done Checklist)
- [ ] Rust DLL `ClassDB.class_exists(&"CarPlayBridgeNode")` ile sorunsuz yükleniyor.
- [ ] Spotify / YouTube Music çalarken şarkı adı, sanatçı, albüm kapağı ve `⏯/⏭/⏮` gecikmesiz çalışıyor.
- [ ] Chrome/Edge YouTube penceresi `640×360 @ 24 fps` olarak göğüs ekranında akıcı görünüyor.
- [ ] Dış kameraya geçince yakalama otomatik duruyor (`0%` ek yük).
- [ ] CarPlay DLL yoksa bile oyun çökmüyor, sadece CarPlay medya/video sekmeleri pasif oluyor.

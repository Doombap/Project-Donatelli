# Project Donatelli — Kapsamlı Fizik & Sürüş Hissi Overhaul Planı (`overhaulmain.md`)

> **Amaç:** Mevcut **1:1 gerçekçi 480 Hz Pacejka / güç aktarma** çekirdeğini ve gerçek dünya metriklerini (`0–100 km/h`, `100–0 m`, `max lat G`, tur süreleri) **bozmadan**, tork tepkisi, viraj içi dönüş/yaw mekanikleri, lastik limit okunabilirliği, kamera, ses ve haptics katmanlarını **Forza / Gran Turismo 7 / AMS2 / Assetto Corsa / BeamNG** düzeyinde canlı, tok ve bağımlılık yapan bir sürüş hissine taşımak.

---

## 1. Temel Felsefe: "1:1 Gerçek Çekirdek + Algısal His Katmanı"

Saf matematiksel doğruluk, bir monitör ve gamepad/klavye/fare arkasında **otomatik olarak iyi hissettirmez**. Gerçek bir arabada sürücü:
- Koltuktan **G-kuvvetini ve şasi çökmesini**,
- Direksiyon milinden **lastik hizalama torkunu (`Mz`)**,
- Pedallardan **motor titreşimi, ABS vuruntusu ve debriyaj kavrama noktasını**,
- Kulaklarından **lastiğin limite yaklaşırken çıkardığı ilk fısıltıyı**

hisseder. Ekranda bunların hiçbiri fiziksel olarak yoktur; bu yüzden en iyi yarış oyunları gerçek fiziği **okunabilir ve hissedilebilir** kılan kontrollü mühendislik ve algısal teknikler kullanır.

**Altın Kuralımız:**
- Araç JSON verileri (`curb_weight_kg`, `torque_curve_nm`, `gear_ratios`, `base_grip`, `max_brake_torque_nm`) **%100 gerçek kalır**.
- Sisteme seçilebilir **`FeelMode`** eklenir:
  - **`SIM`:** Saf 480 Hz Pacejka + filtresiz direksiyon (Sanal Test Tezgâhı `run_virtual_tests.gd` ve direksiyon seti kullanıcıları için referans mod).
  - **`PRO_FEEL` (Varsayılan Oyun Modu):** Aynı gerçek zirve değerler (`0–100`, `100–0`, `max G`), ama okunabilir lastik platosu, slip-angle odaklı akıllı direksiyon, canlı tork/aktarma tepkisi ve tam kamera/ses/haptics senkronu.
  - **`DRIFT_FUN`:** Daha geniş kayma platosu, güçlü `Mz` destekli countersteer ve kontrollü yaw sönümleme.

---

## 2. Rakip Oyunların Fizik & His Analizi (Sentez)

| Oyun / Seri | Tork & Gaz Hissi | Dönüş & Direksiyon Mekanikleri | Lastik Limiti & Kayma | Algısal "Yalancı" Teknikler |
|---|---|---|---|---|
| **Forza Motorsport / Horizon** | Anlık gaz tepkisi, sert kalkışta belirgin şasi çökmesi (squat), vites vuruntusu | **Optimal ön slip-angle hedefleme:** Stick %100'de tekerleği hıza göre körlemesine kısmak yerine ön lastiği tam zirve tutuş açısında (`~7–9°`) tutar | **Genişletilmiş tutuş platosu** (zirve sonrası ani uçurum yok) + hızlı ters-kontra (tank-slapper) için yapay **yaw atalet sönümleme** | Bağımsız tetik titreşimleri (gazda patinaj, frende ABS), elastik dış kamera |
| **Gran Turismo 7** | Pürüzsüz ama tok alt devir çekişi; gazı bırakınca belirgin ağırlık transferi (burun dalışı) | Akıllı **direksiyon hız limiti** (ani stick hareketinde ön lastiği boğmaz), yumuşak ama net ilk dönüş (turn-in) | İlerleyici ağırlık transferi; kontrolcüde hafif countersteer geçiş yardımı | DualSense fren/gaz direnci, çok erken başlayan **akustik lastik fısıltısı** |
| **Assetto Corsa / AMS2** | Saf **aktarma boşluğu (driveline lash)**, güçlü motor freni, sert vites şoku | Gerçek **Pacejka `Mz` (Self-Aligning Torque)** ve yüksek ön yanal sertlik (`C_alpha`) ile keskin burun ısırığı | Dar ama çok net okunabilir limit; ön/arka denge gaz pedalıyla yönetilir | Kokpitte **horizon lock + look-to-apex**, yüksek frekans asfalt/kerb kamera dokusu |
| **BeamNG / DiRT Rally 2.0** | Mekanik debriyaj kavrama şoku, belirgin süspansiyon esnemesi ve motor tork reaksiyonu | Lift-off oversteer (gaz kesince burnun viraj içine düşmesi) ve diferansiyel kilidiyle gazla yön verme | Yüzey dokusuna göre çok belirgin tutuş/ses/titreşim ayrımı | Süspansiyon darbesiyle eşzamanlı şasi sesi ve kamera sarsıntısı |

**Project Donatelli Hibrit Formülü:**
> **AMS2/AC mekanik ruhu** (tork boşluğu, motor freni, keskin ön tutuş, `Mz`) + **Forza/GT7 kontrolcü mühendisliği** (optimal slip-angle direksiyon, genişletilmiş limit platosu, erken akustik/haptic uyarı) + **BeamNG şasi canlılığı** (squat/dive, vites vuruntusu).

---

## 3. Mevcut Kod Tabanı Teşhisi (`91b9be3` Gerçek Bulgular)

Mevcut kodda tork ve dönüşün neden "yumuşak, gecikmeli ve duygusuz" hissettirdiğinin **doğrudan koda dayalı** kök nedenleri:

### A. Tork & Gaz Tepkisi Sorunları
1. **Otomatik Kalkış Debriyajı Hareket Halinde Bile Torku Emiyor** ([drivetrain.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/drivetrain.gd#L242-L264)):
   - `launch_spd_limit` (`9.5–14.5 m/s` = **`34–52 km/h`**) altında debriyaj bilerek kaydırılıyor (`min_trans_frac = 0.24..0.52`). Yani 1. viteste `20–35 km/h` ile yuvarlanırken gaza bastığında araba sertçe fırlamak yerine debriyaj kaydırıp torku sünger gibi emiyor.
2. **Üst Üste Binen Gaz ve Aktarma Filtreleri (Torkun "Lastik Gibi" Gelmesi)** ([vehicle_controller.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/vehicle_controller.gd#L937), [drivetrain.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/drivetrain.gd#L387-L390)):
   - `input_throttle` `dt * 12.0` (~83 ms gecikme) ile yumuşatılıyor; ardından turbo boost lineer rampalanıyor; ardından aks burulması `zeta = 0.98` (aşırı sönümlü) ile tüm mekanik vuruntuyu törpülüyor. Sonuç: **sıfır "kick" hissi**.
3. **Çok Zayıf Motor Freni (Gaz Kesince Araba Viraja Dönmüyor)** ([drivetrain.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/drivetrain.gd#L313)):
   - `brake_t = -(6.5 + 0.0048 * rpm)` → 6000 RPM'de yalnızca `~35 Nm`! Gerçek spor motorlarda bu değer **`65–105 Nm`** civarındadır. Zayıf motor freni yüzünden viraj girişinde gaz kesince öne ağırlık transferi (lift-off rotation) oluşmuyor.
4. **Şasi Çökmesi / Vites Vuruntusu Yetersiz:**
   - Vites geçişinde ve sert kalkışta tekerlek kuvveti şasiye oturuyor ama sürücünün algıladığı boylamsal squat/dive ve vites "tokadı" yeterince belirgin değil.

### B. Dönüş, Direksiyon & Yaw Sorunları
1. **Orta Hızda Direksiyonu Boğan İçbükey Hız Zarfı** ([vehicle_controller.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/vehicle_controller.gd#L868-L882)):
   - `curve_t = 1.0 - pow(1.0 - spd_t, 1.85)` eğrisi `22 km/h` üstünde açıyı çok erken kısıyor. `60–100 km/h` virajlarda (Bolu Dağı D-100 / Tsukuba orta virajlar) maksimum açı aşırı düştüğü için araç "dönmüyor / kayık gibi" hissettiriyor.
2. **Çift Direksiyon Filtreleme Gecikmesi (~180–250 ms):**
   - Önce `vehicle_input_manager.gd` (`gamma` + `steer_smoothing` + `speed_steer_curve`), sonra `vehicle_controller.gd` (`speed_steer_enabled` + `_caster_steer_rad`) üst üste çalışıyor. İlk direksiyon hareketinde burun tepkisi gecikiyor.
3. **Yüksek Kutu Yaw Ataleti & Yavaş İlk Isırık:**
   - Godot'nun varsayılan dikdörtgen prizma atalet momenti (`I_yy`), gerçek kompakt spor araçlara göre (kütle merkeze yakındır) yaw ekseninde daha hantal kalabiliyor; üstüne lastik gevşeme uzunluğu eklenince ilk viraj girişi (turn-in bite) yumuşuyor.
4. **Dar Lastik Tutuş Zirvesi** ([brush_tire_model.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/brush_tire_model.gd#L109-L113)):
   - `e_y = -1.65` gamepad thumbstick'i için dar bir zirve oluşturuyor; limit aşılınca tutuş keskin düşüyor.

### C. Algısal Eksikler (Kamera, Ses, Haptics)
- **Kamera** ([vehicle_camera_rig.gd](file:///c:/Users/memo/Desktop/car/scripts/camera/vehicle_camera_rig.gd#L181-L299)): Dış kamerada `accel_kick = 0.0`, sıfır elastik kalkış/fren gecikmesi, görünmez `4 mm` titreşim, kokpitte `look-to-apex` yok.
- **Ses** ([vehicle_audio_controller.gd](file:///c:/Users/memo/Desktop/car/scripts/audio/vehicle_audio_controller.gd#L63)): Yol (`0.34`) ve rüzgar (`0.28`) çok kısık; lastik sürtünme sesi geç başlıyor.

---

## 4. 5 Fazlı Overhaul Uygulama Planı

### Faz 1: Tork, Gaz & Aktarma Canlılığı *(Mekanik Çekirdek)*
**Hedef Dosyalar:** [drivetrain.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/drivetrain.gd), [vehicle_controller.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/vehicle_controller.gd)

1. **Keskin Gaz Tepkisi (Crisp Tip-In):**
   - `input_throttle` artış hızı `dt * 12.0 → dt * 26.0` (gaz bırakma `dt * 18.0`); ilk `%0–25` pedal bölgesinde hafif progresif eğri (hassas viraj çıkışı), `%25` üstünde anlık tork.
2. **Akıllı Kalkış Debriyajı (Rolling Punch Koruma):**
   - Auto-launch debriyaj kaydırması yalnızca **gerçek kalkışta** (`forward_speed < 5.5 m/s` ≈ `20 km/h` ve `wheel_rpm < launch_target_rpm * 0.85`) devreye girsin. `20 km/h` üstünde 1. viteste debriyaj `%100` kilitli kalsın → gaza dokunduğun anda saf mekanik itiş!
3. **Gerçekçi Motor Freni & Lift-Off Rotation:**
   - Overrun fren torku: `brake_t = -(12.0 + 0.0115 * rpm) * (1.0 - _eff_throttle)` (`6000 RPM`'de `~81 Nm`). Viraj girişinde ayağını gazdan çektiğinde ağırlık öne aktarılır ve burun doğal olarak apekse döner.
4. **Kontrollü Aktarma Esnekliği (Driveline Lash & Shift Punch):**
   - Aks sönümleme oranı `zeta: 0.98 → 0.74`, `wn: 145 → 165 rad/s`: gaza ani yüklenmede ve vites geçişinde çok kısa, gerçekçi bir mekanik "oturma / vuruntu" verir (salınım yapmadan).
   - Vites geçişinde ve sert kalkışta şasiye gerçekçi pitch/squat dürtüsü + ses/kamera/haptics aynı karede tetiklenir.

---

### Faz 2: Dönüş, Direksiyon & Yaw Mekanikleri *(En Kritik Sürüş Değişimi)*
**Hedef Dosyalar:** [vehicle_controller.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/vehicle_controller.gd), [vehicle_input_manager.gd](file:///c:/Users/memo/Desktop/car/addons/firing_order_engine/scripts/vehicle_input_manager.gd), [vehicle_config.gd](file:///c:/Users/memo/Desktop/car/scripts/data/vehicle_config.gd)

1. **Forza/GT7 Tipi "Optimal Slip-Angle" Direksiyon Zarfı (`PRO_FEEL`):**
   - Kör hız kısıtlaması yerine ön tekerlek maksimum açısı, aracın o anki hızındaki **ideal ön tutuş açısına (`alpha_opt`) + gövde kayma açısına (`body_slip`)** göre dinamik hesaplanır:
     ```gdscript
     # Düşük hızda tam kilit (park/hairpin), orta-yüksek hızda ön lastiği tam zirve tutuşta tutan açı:
     var alpha_opt_deg := lerpf(13.5, 6.8, clampf((speed_kmh - 30.0) / 180.0, 0.0, 1.0))
     var kinematic_deg := rad_to_deg(atan2(config.wheelbase_m * 0.11, maxf(speed_mps, 4.0))) # ~0.95g dönüş geometrisi
     var optimal_max_deg := clampf(alpha_opt_deg + kinematic_deg + absf(rad_to_deg(body_slip_rad)) * 0.95, 7.5, full_lock_deg)
     ```
   - **Sonuç:** `70 km/h` Bolu Dağı virajında da, `160 km/h` otoyol şerit değişiminde de tam direksiyon verdiğinde ön lastikler **ne erken tıkanır ne de 30° kayıp ölü understeer'e düşer** — her hızda tam zirve tutuşta jilet gibi döner!
2. **Tek Katmanlı, Düşük Gecikmeli Direksiyon Boru Hattı:**
   - Çift yumuşatma kaldırılır; girişten tekerleğe tepki süresi `< 90 ms` hedeflenir.
   - `PRO_FEEL` modunda hızlı sağ-sol stick hareketlerinde (chikane/kontra) **dinamik yaw-rate sönümleme** (`yaw_reversal_damp`) eklenerek yapay sarkaç (tank-slapper) engellenir.
3. **Gerçekçi Polar Yaw Ataleti & Turn-In Isırığı:**
   - Spor araçlar (`Impreza`, `Supra`, `Civic`) için `inertia.y` gerçek polar atalet çarpanına (`~0.82–0.88x` kutu ataleti) çekilir; SUV (`Tucson`) daha ağırbaşlı (`~0.98x`) kalır. İlk direksiyon hareketindeki burun tepkisi anında canlanır.
4. **`Mz` (Pneumatic Trail) Kaynaklı Doğal Countersteer & Diferansiyel Rotasyonu:**
   - Arka kaydığında `wheels[0/1].last_tire_output.aligning_torque` (`Mz`) ile desteklenen doğal toplama hissi.
   - LSD / DCCD kilit oranlarının gazla arka rotasyonu (throttle-on-corner) net hissettirecek şekilde kalibrasyonu.

---

### Faz 3: Okunabilir Lastik Platosu & `FeelMode` Sistemi
**Hedef Dosyalar:** [brush_tire_model.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/brush_tire_model.gd), [carplay_screen_ui.gd](file:///c:/Users/memo/Desktop/car/scripts/ui/carplay_screen_ui.gd)

1. **Genişletilmiş Limit Platosu (`PRO_FEEL`):**
   - Zirve tutuş (`D_x`, `D_y`) **1 piksel bile şişirilmez** (gerçek dünya G ve fren mesafesi korunur).
   - `PRO_FEEL` modunda yalnızca yanal eğrilik (`e_y`) ve kayma oranı (`r_slide_y`) zirve etrafında `+1.5°..2.0°` daha geniş ve yumuşak bir plato oluşturur. Sürücü lastiğin "bırakmak üzere olduğunu" hisseder ve gaz/direksiyonla rahatça yakalar.
2. **CarPlay / HUD `FeelMode` Seçici:**
   - `SIM` | `PRO_FEEL` | `DRIFT_FUN` tek tıkla değiştirilebilir; `VirtualTestRunner` benchmark çalıştırırken otomatik `SIM` kullanır.

---

### Faz 4: Algısal Katman — Kamera, Ses & Haptics Senkronu
**Hedef Dosyalar:** [vehicle_camera_rig.gd](file:///c:/Users/memo/Desktop/car/scripts/camera/vehicle_camera_rig.gd), [vehicle_audio_controller.gd](file:///c:/Users/memo/Desktop/car/scripts/audio/vehicle_audio_controller.gd), [vehicle_controller.gd](file:///c:/Users/memo/Desktop/car/scripts/physics/vehicle_controller.gd)

1. **Elastik Chase Kamera & Kokpit Canlılığı:**
   - Dış kamerada hızlanma/fren elastik esneme (`-0.25 m` kalkışta geri, `+0.18 m` frende ileri) + `60 ms` vites vuruntusu + dinamik FOV punch (`+3–5°`) + hafif viraj ufuk yatması (`±2.2°`).
   - Kokpitte direksiyon/kayma yönüne akıcı **`look-to-apex` (`±7°`)** ve hız/asfalt/kerb/devir kesiciyle beslenen görünür mikro-titreşim (`6–14 mm`).
2. **Akustik Tutuş Göstergesi (Sesle Limit Okuma):**
   - `set_mix_levels`: yol dokusu (`0.34 → 0.52`), rüzgar uğultusu (`0.28 → 0.55`, `110 km/h` üstünde üstel artış).
   - Lastik sürtünme fısıltısı **`grip_utilization >= 0.62`** seviyesinde (tam kaymadan önce!) yumuşakça başlasın.
   - Vites geçişi = ses clunk/egzoz pop + kamera kick + `45 ms` gamepad darbesi **aynı fizik karesinde**.
3. **Ayırt Edilebilir Gamepad Titreşim Dilleri:**
   - **Understeer:** Sol/ağır motorda pürüzsüz tok uyarı.
   - **Oversteer:** Sağ/hafif motorda hızlı ritmik tıkırtı.
   - **ABS:** `18 Hz` keskin fren nabzı.
   - **Asfalt / Kerb / Vites:** Hız ve süspansiyon hızına bağlı doku.

---

### Faz 5: Görsel "Juice" & Regresyon Doğrulama Protokolü
1. **Görsel Efektler (Sıfır Fizik Etkisi, Maksimum His):**
   - Kayma/sıcaklıkla yoğunlaşan lastik dumanı, asfaltta kalıcı fren/drift izleri (skidmarks), sert frende kızaran fren diskleri (`brake_temp_c > 420°C`), yüksek devir vites/kesicide egzoz alevi (backfire), `160+ km/h` çok hafif kenar hız vignette'i.
2. **Doğrulama & Kalite Kapısı (Her Faz Sonrası):**
   - `run_virtual_tests.gd` (`SIM` modunda): 4 araç için **4/4 CLEAN**, gerçek dünya `0–100 km/h`, `100–0 m`, `max_lat_g` değerlerinde **sıfır sapma**.
   - **Tsukuba TC2000** ve **Bolu Dağı D-100** üzerinde `PRO_FEEL` vs `SIM` A/B telemetri log karşılaştırması (`turn_in_delay_ms < 95 ms`, `0` tank-slapper, net viraj içi rotasyon).

---

## 5. Önerilen Uygulama Sırası

| Sıra | Faz | Beklenen His Artışı | Risk |
|---|---|---|---|
| **1** | **Faz 1 (Tork, Motor Freni, Debriyaj & Aktarma)** | Çok Yüksek (araba sonunda "çekiyor" ve ağırlığını hissettiriyor) | Düşük |
| **2** | **Faz 2 (Optimal Slip-Angle Direksiyon, Yaw & Mz)** | Kritik (dönüş hantallığı ve kayık hissi tamamen biter) | Orta |
| **3** | **Faz 4 (Elastik Kamera, Erken Ses & Haptics)** | Çok Yüksek (hız, vites ve limit algısı 2x artar) | Düşük |
| **4** | **Faz 3 (`FeelMode` + Lastik Platosu)** | Yüksek (limit üstü sürüş ve drift yakalama keyfi) | Düşük |
| **5** | **Faz 5 (Skidmark, Duman, Fren Diski, Backfire)** | Orta-Yüksek (görsel tatmin ve hız hissi) | Düşük |

> **Başlangıç Notu:** Faz 1 + Faz 2 birlikte uygulandığında mekanik tork ve dönüş hissi kökten değişir; hemen ardından Faz 4 (kamera/ses/haptics) ile bu mekanik değişimler oyuncunun tüm duyularına aktarılır.

## 1. Risiko Rendering Visual & UI

**Risiko:**

* **Bottleneck Software Rendering (CPU) di Resolusi Tinggi:** `BGRABitmap` murni berjalan di CPU. Merender kanvas stasiun penuh secara real-time di 30–60 FPS—lengkap dengan animasi aliran pipa, rotasi panel surya, partikel pendorong, 4 mode overlay semi-transparan, serta efek pendaran (*glow*) seperti cincin peringatan suhu pada modul `ATCS` dan sorotan modul `SCILAB`—berisiko membebani satu inti CPU dan memicu *frame drop* pada layar 1440p/4K.
* **Keterbatasan GDI & Flicker pada LCL Standar Windows:** Desain antarmuka mengusung tema gelap futuristik dengan *toggle switch* kustom, *slider* gradien cyan, tombol status bertepi tipis, dan bilah kemajuan kustom. Kontrol LCL standar Windows (`TButton`, `TTrackBar`, `TComboBox`, `TProgressBar`) bergantung pada *native Win32 theme* (mode terang) yang tidak mendukung transparansi penuh, sulit diwarnai ulang tanpa *owner-drawing*, dan rentan *flicker* saat diperbarui serentak.
* **Kinerja & Estetika Grafik Telemetri:** Menggambar tiga grafik tren (*Daya Surya vs Beban*, *Suhu Maks*, dan *Oksigen*) dengan kurva halus, pendaran garis, dan isian gradien semi-transparan menggunakan `TAChart` default berbasis GDI akan menghasilkan garis bergerigi (*aliased*) dan lambat jika di-*redraw* terlalu sering.
* **Kebocoran Memori/Lag pada Log Konsol:** Menggunakan `TMemo` atau `TRichEdit` untuk *Log Kejadian & Konsol Sistem* yang memiliki pewarnaan teks berbeda (`INFO`, `PERINGATAN`, `SISTEM`) dan pemfilteran langsung akan melambat drastis saat baris log menumpuk selama 30 hari simulasi.



**Solusi:**

* **Akselerasi GPU via `TBGLVirtualScreen` (BGRABitmap + OpenGL):** Pertahankan strategi pemisahan 4 lapisan *caching* pada blueprint, tetapi gunakan **`TBGLVirtualScreen`** (membutuhkan paket `BGRABitmapPack` + `LazOpenGLContext`) alih-alih `TBGRAVirtualScreen` murni. Komposisi lapisan statis (Lapisan 1 & 2) tetap di-*render* ke `TBGRABitmap` lalu diunggah sebagai tekstur GPU (`IBGLTexture`), sedangkan Lapisan 3 & 4 (rotasi panel, *pan/zoom*, *alpha blending*, dan *glow* yang telah dipra-render) digambar langsung oleh GPU. Ini menurunkan beban CPU secara drastis sekaligus mengaktifkan VSync bebas *tearing*.


* **Gunakan `BGRAControls` untuk Antarmuka Tema Gelap:** Instal paket **`BGRAControls`** melalui *Online Package Manager* (OPM) Lazarus. Ganti kontrol standar Win32 di Panel Header dan Panel Kanan dengan komponen `TBCPanel`, `TBCButton` (mendukung *state* normal/hover/clicked dengan gaya datar bertepi tipis), dan `TBCMaterialDesignButton`. Untuk *toggle switch* (`AKTIF`) dan *slider* (`Pendingin Lokal`, `Target Orbit`), buat turunan ringan `TCustomControl`/`TGraphicControl` yang digambar dengan `TBGRABitmap`, serta aktifkan `DoubleBuffered := True` pada `MainForm` dan seluruh panel kontainer.
* **Render Grafik Telemetri Secara Kustom (Ring Buffer):** Alih-alih `TAChart` standar, gunakan satu **`TBGRAVirtualScreen`** khusus untuk Panel Grafik Bawah. Simpan riwayat data satu siklus orbit (90 menit) dalam *ring buffer* tetap (misalnya 90–180 titik data). Gambar kurva dengan `DrawPolyLineAntialias` dan area bawah kurva menggunakan `FillPoly` dengan *linear gradient scanner* (`TBGRAGradientScanner`). Batasi frekuensi *redraw* grafik menjadi **1 kali per detik simulasi** (atau maksimal 2 Hz pada kecepatan 60x). Jika tetap memilih `TAChart`, wajib hubungkan properti `TChart.Drawer` ke `TBGRABitmapDrawer` dan bungkus pembaruan seri dengan `DisableRedrawing` / `EnableRedrawing`.
* **Gunakan `TVirtualStringTree` atau `TListBox` Owner-Draw untuk Konsol Log:** Hindari `TMemo`. Gunakan `TVirtualStringTree` (tersedia di OPM) atau `TListBox` dengan `Style := lbOwnerDrawFixed` agar pewarnaan kategori (`INFO`, `PERINGATAN`, `SISTEM`) dan *filtering* instan tanpa *flicker*. Terapkan batas kapasitas (misalnya 300 entri terakhir) agar pemakaian RAM konstan.

---

## 2. Risiko Performa dan Mesin Simulasi

**Risiko:**

* **UI Freeze saat Akselerasi 20x–60x:** Jika kalkulasi termodinamika, jaringan kelistrikan, aliran udara antar-modul, dan degradasi komponen dijalankan di *Main Thread* melalui `TTimer`, eksekusi hingga 60 langkah fisika dalam satu detik riil akan memblokir *message queue* Windows dan membuat UI tersendat (*stutter*).


* **Ketidakpresisian `TTimer` & Windows Modal Loop:** `TTimer` di Windows mengandalkan pesan `WM_TIMER` dengan resolusi kasar (~15,6 ms) yang menyebabkan animasi patah-patah. Lebih parah lagi, saat pemain menggeser atau mengubah ukuran jendela (*drag/resize*), Windows masuk ke *modal loop* yang menghentikan eksekusi `TTimer` sementara, lalu memicu lonjakan waktu (*delta-time spike*) saat jendela dilepas.
* **Bahaya `Application.ProcessMessages`:** Memanggil `Application.ProcessMessages` di dalam loop simulasi untuk mencegah aplikasi "Not Responding" adalah sumber *bug re-entrancy* yang sulit dilacak—misalnya pemain mengklik tombol `EKSEKUSI REBOOST` atau menutup aplikasi saat perhitungan iterasi fisika belum tuntas, yang berujung pada *Access Violation* atau korupsi data.

**Solusi:**

* **Pisahkan Mesin Simulasi ke `TThread` (Worker Thread):** Buat kelas `TSimulationThread = class(TThread)` yang menjalankan seluruh kalkulasi fisika secara independen dari UI. Gunakan *high-resolution timer* berbasis `GetTickCount64` atau `QueryPerformanceCounter` dengan pola **Fixed Timestep Accumulator** (1 langkah = 1 detik simulasi) serta batas pengaman *max steps per frame* (misalnya maksimal 10 langkah per iterasi *accumulator*) sesuai rancangan blueprint.


* **Pola *Double-Buffered State Snapshot* (Hindari `Synchronize` di Loop Cepat):** Jangan memanggil `TThread.Synchronize` pada setiap *tick* simulasi karena akan memaksa *worker thread* berhenti menunggu *Main Thread*. Gunakan struktur `TSimSnapshot` (record datar berisi metrik header, status 8 modul, posisi kru, dan titik grafik terbaru) yang dilindungi `TCriticalSection`:
1. `TSimulationThread` menghitung seluruh fisika pada objek internal (privat).
2. Setelah satu siklus selesai, thread mengunci `TCriticalSection` selama < 0,1 ms hanya untuk menyalin nilai ringkas ke `FSharedSnapshot`, lalu segera membuka kunci.
3. *Main Thread* mengunci `TCriticalSection` sejenak untuk menyalin `FSharedSnapshot` ke salinan lokal sebelum menggambar kanvas (30–60 FPS) dan memperbarui label teks UI (dibatasi 4 Hz melalui `TTimer` 250 ms).


* **Gunakan `TThread.Queue` untuk Event Diskret:** Untuk pemicu yang jarang terjadi—seperti penambahan baris log baru, peringatan kritis, atau mekanisme jeda otomatis (*auto-pause*) saat anomali muncul—gunakan **`TThread.Queue`** (bersifat *asynchronous/non-blocking*) untuk mengirim notifikasi ke *Main Thread*.
* **Hilangkan `Application.ProcessMessages`:** Jangan pernah menggunakannya pada loop simulasi atau render. Jika aplikasi memiliki proses berat satu kali (seperti serialisasi *save/load* atau ekspor log), jalankan pada `TThread` terpisah.

---

## 3. Risiko Sistem Audio

**Risiko:**

* **Keterbatasan Monofonik API Windows Standar:** Fungsi bawaan Windows (`MMSystem.PlaySound`) hanya mampu memutar satu suara pada satu waktu. Saat suara klik tombol atau alarm peringatan diputar, suara dengungan latar mesin stasiun (*ambient loop*) akan langsung terpotong.
* **Latensi Tinggi & *Audio Clipping*:** Penggunaan MCI atau `TMediaPlayer` memiliki jeda ratusan milidetik dan sering *hang* saat pemutaran berulang cepat. Selain itu, pada kecepatan simulasi 20x–60x, pemicuan beberapa alarm atau klik tombol secara bersamaan tanpa pembatasan kanal akan menyebabkan distorsi (*clipping*) dan kebocoran *audio handle*.

**Solusi:**

* **Rekomendasi Utama — `BASS.dll` (Un4seen):** Sangat stabil di ekosistem FPC/Lazarus (header `bass.pas` resmi tersedia), ukuran pustaka kecil (~150 KB), mendukung *multi-channel mixing* puluhan suara secara simultan dengan latensi sangat rendah, serta mendukung format `.ogg`/`.mp3`/`.wav` langsung dari memori (*memory stream*).
* *Strategi Memori:* Muat suara latar stasiun sebagai *stream* (`BASS_StreamCreateFile` dengan flag `BASS_SAMPLE_LOOP`), sedangkan efek suara pendek (klik tombol, sakelar, bunyi bip alarm) muat ke RAM sebagai *sample* (`BASS_SampleLoad`) dengan batas polifoni (misalnya `max := 4` kanal per SFX).
* *Catatan Lisensi:* `BASS.dll` gratis untuk proyek non-komersial, tetapi memerlukan lisensi komersial jika game akan dijual.


* **Alternatif Gratis & Open-Source (Komersial-Friendly):** Jika menargetkan distribusi komersial tanpa biaya lisensi, gunakan **`uos` (United OpenLib of Sound)** yang merupakan *wrapper* native Lazarus, **`SDL2_mixer`**, atau **`miniaudio`** (pustaka C *single-header* berlisensi MIT/Public Domain yang dikompilasi menjadi DLL tipis dengan *binding* Pascal).
* **Implementasikan `TAudioManager` dengan *Debouncing* & *Priority Ducking*:**
* Terapkan *cooldown* minimal (misalnya 300–500 ms) per ID suara agar alarm pada kecepatan 60x tidak saling bertumpuk.
* Gunakan fitur *volume sliding* (`BASS_ChannelSlideAttribute`) untuk menurunkan volume *ambient* secara halus (*ducking*) saat alarm kritis berbunyi, serta hentikan/redam SFX simulasi secara otomatis ketika game masuk ke mode Jeda.



---

## 4. Risiko Input dan Handling Event

**Risiko:**

* **Konflik *Feedback Loop* UI–Simulasi:** Panel Kanan diperbarui secara berkala dari data simulasi (4 kali per detik). Jika kode pembaruan UI mengubah nilai `Slider.Position` atau `Toggle.Checked` secara terprogram, LCL dapat memicu event `OnChange` secara tidak sengaja—sehingga aplikasi mengira pemain baru saja menggeser slider dan mengirim nilai lama kembali ke simulasi.


* **Race Condition saat Menggeser Slider / Klik Cepat:** Menekan banyak tombol kontrol secara berurutan (misalnya mematikan daya `SCILAB`, menutup sekat kedap udara, lalu menggeser slider pendingin lokal) atau melakukan *drag* slider secara cepat akan mengirim modifikasi langsung ke variabel simulasi yang sedang dibaca `TSimulationThread`.
* **Latensi `OnClick` & Konflik Navigasi Kanvas:** Event `OnClick` baru dieksekusi saat tombol mouse dilepas (`MouseUp`), terasa lamban untuk tombol kontrol waktu (`||`, `1x`–`60x`) dan sakelar darurat. Selain itu, interaksi gabungan pada kanvas (klik kiri seleksi, *drag* klik kanan untuk *pan*, roda mouse untuk *zoom*) rentan kehilangan status jika kursor keluar dari batas kanvas saat sedang melakukan *drag*.



**Solusi:**

* **Terapkan *Thread-Safe Command Queue*:** Larang keras *event handler* UI mengubah variabel simulasi secara langsung. Bungkus setiap aksi pemain menjadi *record* perintah (misalnya `TSimCommand` berisi `CmdType`, `TargetModuleID`, dan `FloatValue`) lalu masukkan ke antrean (`TCommandQueue` yang dilindungi `TCriticalSection`). `TSimulationThread` menguras dan mengeksekusi antrean ini secara berurutan di awal setiap *tick* (dan tetap memproses perintah kritis seperti isolasi sekat atau perubahan prioritas saat mode Jeda aktif).
* **Gunakan Guard Flag `FIsUpdatingUI` & Status Dragging:**
```pascal
// Di dalam prosedur RefreshInspectorUI (dipanggil 4 Hz)
FIsUpdatingUI := True;
try
  if not FDraggingCoolantSlider then
    SliderCoolant.Position := Round(SelectedMod.CoolantTarget);
  ToggleMainPower.Checked := SelectedMod.PowerEnabled;
finally
  FIsUpdatingUI := False;
end;

// Di dalam event OnChange komponen
procedure TMainForm.SliderCoolantChange(Sender: TObject);
begin
  if FIsUpdatingUI then Exit;
  SimEngine.EnqueueCommand(cmdSetCoolant, FSelectedModID, SliderCoolant.Position);
end;

```


* **Pemisahan `OnMouseDown` vs `OnClick`:**
* Gunakan **`OnMouseDown`** untuk aksi respons cepat yang aman diulang (tombol kecepatan waktu, pemilih mode overlay, seleksi modul di kanvas).
* Tetap gunakan **`OnClick`** (atau tambahkan status konfirmasi/cooldown) untuk tombol berisiko tinggi yang menghabiskan sumber daya seperti `EKSEKUSI REBOOST` dan `KONFIRMASI KARGO` agar pemain dapat membatalkan klik dengan menggeser kursor keluar tombol sebelum melepas mouse.


* Untuk *slider*, terapkan *throttling* atau kirim perintah perubahan nilai saat `OnMouseUp` (sementara tampilan teks persen di sebelahnya langsung berubah secara lokal saat digeser).


* **Manajemen Kamera & *Hit-Testing* Berbasis Koordinat Dunia:** Simpan state kamera (`FCamX`, `FCamY`, `FCamZoom`) dengan fungsi pemetaan dua arah `ScreenToWorld` dan `WorldToScreen`. Aktifkan `SetCaptureControl` (atau pantau `ssRight in Shift` di `OnMouseMove`) agar *panning* tetap mulus meski kursor keluar sejenak dari kanvas. Lakukan *hit-testing* berdasarkan *bounding box* objek dari Z-order teratas (panel surya/radiator/pintu sekat lebih dulu, baru badan modul).

---

## 5. Risiko Kompatibilitas Windows & Distribusi

**Risiko:**

* **Masalah High-DPI Scaling (125%–200% di Windows 10/11):** Tanpa dukungan DPI yang tepat, Windows akan melakukan *bitmap stretching* sehingga teks dan garis skematis menjadi buram. Sebaliknya, jika LCL Scaling aktif tetapi koordinat `BGRABitmap` tidak disesuaikan dengan faktor skala fisik, posisi klik mouse (*hit-testing*) akan meleset dari gambar modul dan tata letak Panel Kanan akan saling menumpuk atau terpotong.
* **Konflik Arsitektur 32-bit vs 64-bit:** Ketidakcocokan arsitektur antara executable Lazarus dan pustaka eksternal (`BASS.dll` 32-bit vs `.exe` 64-bit) menyebabkan kegagalan peluncuran instan (`0xc000007b`). Selain itu, target 32-bit membatasi alokasi memori saat menyimpan beberapa *layer cache* `BGRABitmap` beresolusi tinggi.
* **Ketergantungan Font & Aset Eksternal:** Desain UI sangat mengandalkan proporsi tipografi teknis/monospaced agar angka telemetri (`101 kPa | 680 ppm`, `418.4 km`) tidak meluber. Jika font tidak terpasang di Windows pengguna, *fallback* ke font default akan merusak keselarasan kolom.


* **Ukuran Executable Besar & *False Positive* Antivirus:** Kompilasi default Lazarus menyertakan informasi *debug* (20–50 MB), sedangkan penggunaan *packer* seperti UPX untuk mengecilkan ukuran sering memicu deteksi palsu oleh Windows Defender.

**Solusi:**

* **Konfigurasi High-DPI di Project Options & Kanvas:**
* Buka **Project Options → Application**: Centang **Use LCL scaling (Hi-DPI)** dan setel **DPI awareness** ke **`Per-Monitor V2 (pmV2)`** (atau minimal `on (True)`).
* Susun seluruh panel (`Header`, `Canvas`, `Bottom`, `Right`) menggunakan **Anchor Editor**, properti `Align`, dan `Constraints.MinWidth`/`MinHeight` agar responsif dari 1366x768 hingga 4K—hindari posisi koordinat piksel statis.
* Pada kanvas `BGRABitmap`, gunakan fungsi `Scale96ToForm()` untuk ukuran teks/ikon prosedural serta perhitungkan `GetCanvasScaleFactor` pada ukuran buffer gambar dan fungsi `ScreenToWorld` agar akurasi klik tetap presisi di semua skala DPI.


* **Standarisasi Target 64-bit (`x86_64-win64`):** Tetapkan **Target OS: `Win64**` dan **Target CPU: `x86_64**` di *Project Options → Config and Target*. Arsitektur 64-bit memberikan ruang memori leluasa untuk *caching* grafis dan optimasi register SIMD yang lebih cepat bagi `BGRABitmap`. Pastikan seluruh DLL pendukung (`bass.dll`, dll.) adalah kompilasi 64-bit yang diletakkan di direktori yang sama dengan `.exe`.
* **Pemuatan Font Privat & Manajemen Resource:**
* Sertakan file font `.ttf` yang digunakan (misalnya *Rajdhani* atau *JetBrains Mono*) sebagai resource aplikasi via **Project Options → Resources** (atau simpan di folder `/assets/fonts`).
* Muat font secara privat khusus untuk proses aplikasi saat `FormCreate` menggunakan Windows API **`AddFontMemResourceEx`** (dari `TResourceStream`) atau `AddFontResourceEx(PChar(FontPath), FR_PRIVATE, nil)`, lalu lepaskan saat `FormDestroy`. Pengguna tidak perlu menginstal font ke sistem Windows.
* Gunakan **Build Modes** terpisah (`Debug` dan `Release`). Pada mode `Release`: nonaktifkan *Generate info for debugger* (`-g-`), aktifkan *Optimization level 3* (`-O3`), *Smart linking* (`-CX -XX`), dan *Strip symbols* (`-Xs`) agar ukuran `.exe` turun menjadi kisaran 3–6 MB tanpa menyentuh UPX.
* Kemas distribusi akhir sebagai arsip ZIP portabel atau installer ringan berbasis **Inno Setup** agar seluruh struktur folder (`/assets`, DLL 64-bit, dan lokasi penulisan *save game* diarahkan ke `GetAppConfigDir(False)` / `%APPDATA%` alih-alih `Program Files` yang bersifat *read-only*).



Jika fondasi di atas—khususnya pemisahan `TSimulationThread` dengan *Command Queue*, *rendering* hibrida `TBGLVirtualScreen`, serta *Hi-DPI scaling*—diterapkan sejak hari pertama, proyek **HELIOS-IV** akan berjalan mulus layaknya aplikasi native kelas profesional tanpa hambatan klasik Win32 GDI. Jika Anda ingin langsung melangkah ke tahap implementasi, bagian mana yang ingin Anda buatkan kerangka kodenya terlebih dahulu (misalnya struktur `TSimulationThread` + *Snapshot*, atau *prototype* kanvas `TBGLVirtualScreen` dengan *pan/zoom*)?

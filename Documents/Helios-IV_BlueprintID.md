# HELIOS-IV: Kendali Operasi Stasiun Orbital
**Dokumen Blueprint Desain Game, Arsitektur Konseptual & Konfigurasi Balancing**  
*Target Platform: Aplikasi Desktop 2D Single-Window (Lazarus IDE / Free Pascal / BGRABitmap)*

---

## 1. Judul, Perspektif Visual & Konsep Inti

* **Judul Game:** **HELIOS-IV: Kendali Operasi Stasiun Orbital**
* **Bidang Simulasi:** Pengoperasian Stasiun Luar Angkasa pada Orbit Rendah Bumi (ketinggian nominal 420 km).
* **Premis Singkat:** Pemain bertugas sebagai Direktur Operasi Penerbangan yang mengendalikan seluruh subsistem vital sebuah stasiun luar angkasa modular secara waktu nyata. Di tengah siklus siang-malam orbital yang ekstrem, keterbatasan suplai dari Bumi, dan ancaman lingkungan antariksa, pemain harus menjaga keselamatan kru sekaligus menuntaskan kontrak riset ilmiah.
* **Perspektif Visual 2D:** Tampak atas skematis ortografis bergaya layar telemetri ruang kendali gelap. Modul stasiun digambarkan sebagai silinder teknis dan simpul penghubung dengan potongan visual ringkas yang menampakkan jalur daya, pipa pendingin, status pintu kedap udara, serta posisi kru secara langsung di dalam ruangan.
* **Daya Tarik Utama:** Simulasi ekosistem tertutup yang ketat secara termodinamika dan logistik. Tidak ada tindakan yang berdiri sendiri; menyalakan perangkat riset menambah beban listrik, menghasilkan limbah panas yang harus dibuang oleh radiator eksternal, dan memaksa penyesuaian sudut panel surya yang pada gilirannya meningkatkan hambatan atmosfer tipis dan mempercepat penurunan orbit.

---

## 2. Core Gameplay Loop & Kondisi Akhir

### Siklus Permainan Mikro (Skala Detik hingga Menit)
1. **Observasi Telemetri:** Memantau indikator global di Panel Header, grafik tren di Panel Bawah, serta lapisan warna status pada kanvas stasiun.
2. **Diagnosis & Seleksi:** Mengklik modul, sambungan, atau perangkat eksternal yang menunjukkan anomali untuk membaca rincian parameternya pada inspektor di Panel Kanan.
3. **Intervensi Sistem:** Mengatur alokasi daya, membuka atau menutup katup sekat kedap udara, menyetel kecepatan pompa pendingin, memutar sudut panel surya, atau menugaskan kru melakukan perbaikan.
4. **Verifikasi Kestabilan:** Mengamati perubahan kurva telemetri dan konfirmasi log sistem hingga seluruh parameter kembali ke ambang operasi normal.

### Siklus Permainan Makro (Skala Orbit 90 Menit hingga Harian)
1. **Manajemen Siklus Terang-Gerhana:** Memaksimalkan pengisian baterai selama 55 menit fase terkena sinar matahari agar cadangan energi cukup menopang operasi selama 35 menit fase bayangan Bumi.
2. **Pemeliharaan Orbit & Logistik:** Melakukan pembakaran mesin pendorong berkala untuk mengompensasi peluruhan ketinggian orbit serta menyetujui jadwal penambatan pesawat kargo suplai oksigen, air, dan suku cadang.
3. **Ekspansi & Riset:** Memasang modul baru sesuai anggaran misi dan mengalokasikan sisa daya untuk menjalankan eksperimen ilmiah bernilai tinggi.

### Kondisi Akhir
* **Kondisi Menang:** Berhasil mempertahankan operasi stasiun selama durasi kontrak penuh (30 hari simulasi), menjaga indeks keselamatan rata-rata minimal 85 persen, dan menuntaskan 5 proyek eksperimen orbital utama.
* **Kondisi Kalah:** Terjadi salah satu kegagalan fatal berikut: dekompresi tak terkendali pada seluruh modul hunian aktif, konsentrasi karbon dioksida atau suhu ruang melewati batas bertahan hidup kru melampaui toleransi waktu darurat, kehabisan daya listrik total yang mematikan sistem penunjang kehidupan secara permanen, atau ketinggian orbit merosot di bawah 250 km yang memicu kejatuhan stasiun ke atmosfer.
* **Mode Berkelanjutan:** Setelah target kontrak tercapai, pemain dapat melanjutkan operasi tanpa batas waktu dengan laju keausan komponen yang terus meningkat untuk mengejar rekor durasi bertahan hidup tertinggi.

---

## 3. Mekanika, Variabel & Sistem Simulasi

### Pemetaan Subsistem dan Variabel Utama

| Subsistem | Variabel Utama | Satuan | Rentang Operasi Nominal |
| :--- | :--- | :--- | :--- |
| **Kelistrikan (EPS)** | Pembangkitan Surya, Beban Total, Cadangan Baterai, Efisiensi Sel Surya | kW, kW, kWh, persen | Cadangan baterai 30 hingga 100 persen; efisiensi sel di atas 80 persen |
| **Manajemen Termal (ATCS)** | Suhu Kabin Modul, Beban Panas Internal, Daya Buang Radiator, Suhu Fluida Pendingin | $^\circ\text{C}$, kW termal, kW termal, $^\circ\text{C}$ | Suhu kabin 18 hingga 26 $^\circ\text{C}$; suhu fluida di bawah 65 $^\circ\text{C}$ |
| **Penunjang Kehidupan (ECLSS)** | Tekanan Total Kabin, Tekanan Parsial Oksigen, Kadar Karbon Dioksida, Cadangan Air, Integritas Lambung | kPa, kPa, ppm, liter, persen | Tekanan 98 hingga 103 kPa; Oksigen 19 hingga 23 kPa; Karbon Dioksida di bawah 1.000 ppm |
| **Orbital & Propulsi (GNC)** | Ketinggian Orbit, Laju Peluruhan Orbit, Cadangan Propelan Hidrazin, Fase Sudut Orbit | km, meter per hari, kg, derajat | Ketinggian 380 hingga 430 km; peluruhan 50 hingga 150 meter per hari |
| **Kru & Misi** | Stamina Kru, Progres Eksperimen, Cadangan Suku Cadang | persen, persen, kg | Stamina di atas 40 persen agar laju perbaikan tetap optimal |

### Hubungan Sebab-Akibat Antar-Variabel
* **Kelistrikan dan Siklus Orbit:** Selama fase gerhana Bumi, pembangkitan panel surya turun menjadi nol kilowatt dan seluruh kebutuhan perangkat dialihkan sepenuhnya ke baterai. Semakin besar beban listrik yang dipertahankan saat gerhana, semakin dalam siklus pengosongan baterai, yang perlahan menurunkan kapasitas maksimum baterai dalam jangka panjang.
* **Konversi Daya ke Panas:** Hampir seluruh energi listrik yang dikonsumsi di dalam modul berubah menjadi panas internal. Pompa sirkulasi memindahkan panas tersebut ke radiator eksternal untuk dilepaskan ke ruang hampa. Ketika sisi stasiun menghadap matahari penuh, radiasi panas eksternal mengurangi efisiensi pembuangan panas radiator sehingga suhu fluida pendingin lebih cepat naik.
* **Metabolisme Kru dan Kualitas Udara:** Setiap anggota kru terus-menerus mengonsumsi oksigen dan melepaskan karbon dioksida serta panas tubuh. Unit pemurni udara membutuhkan daya listrik konstan untuk menyerap karbon dioksida. Jika daya ke unit ini dipangkas demi menyelamatkan baterai, kadar karbon dioksida meningkat melewati 3.000 ppm dan memicu penurunan stamina serta kecepatan kerja kru secara drastis.
* **Geometri Panel dan Hambatan Atmosfer:** Memperluas ukuran stasiun dengan modul tambahan atau memosisikan panel surya tegak lurus terhadap arah gerak orbital memperbesar luas penampang hambatan udara tipis. Hal ini mempercepat peluruhan ketinggian orbit sehingga memaksa pembakaran propelan lebih sering.

### Mekanisme Krisis Berantai
Hantaman mikrometeorit yang merusak satu sirip radiator memangkas kapasitas pembuangan panas sebesar 40 persen. Suhu di modul baterai mulai melampaui 45 $^\circ\text{C}$, yang memicu pengurangan otomatis keluaran daya baterai guna mencegah kerusakan termal permanen. Penurunan suplai listrik ini membuat unit pemurni udara dan pompa pendingin cadangan kehilangan daya. Tanpa intervensi cepat berupa pemadaman modul laboratorium non-esensial, isolasi pintu kedap udara, dan penugasan perbaikan luar angkasa oleh kru, lonjakan karbon dioksida dan panas akan melumpuhkan seluruh stasiun dalam hitungan menit.

### Eskalasi Kesulitan & Kejadian Acak
* **Degradasi Bertahap:** Setiap pompa, segel pintu, dan sel surya mengalami keausan harian. Tanpa jadwal perawatan preventif menggunakan suku cadang, efisiensi komponen menurun dan konsumsi daya untuk hasil kerja yang sama terus meningkat.
* **Kejadian Acak Berbasis Probabilitas:**
  * *Badai Radiasi Matahari:* Memicu lonjakan degradasi panel surya, gangguan pembacaan telemetri sementara, dan memaksa kru berlindung di modul inti berlapis pelindung selama beberapa jam simulasi.
  * *Hantaman Mikrometeorit:* Merusak komponen eksternal atau lambung secara instan dengan risiko kebocoran sekunder.
  * *Kebocoran Mikro Lambung:* Penurunan tekanan udara secara perlahan pada satu modul tertentu yang menuntut pelacakan cepat, isolasi sekat, dan penambalan sebelum oksigen terkuras.
  * *Peringatan Puing Antariksa:* Memberikan tenggat waktu ketat bagi pemain untuk mengeksekusi manuver penghindaran dengan mengorbankan cadangan propelan, atau mengambil risiko benturan fisik pada modul acak.
  * *Penundaan Wahana Kargo:* Menggeser jadwal kedatangan suplai selama beberapa hari sehingga memaksa penjatahan ketat atas air, oksigen, dan suku cadang.

---

## 4. Pemetaan Antarmuka (MainForm) & Alur Interaksi

### Panel Header (Atas)
* **Kontrol Waktu:** Penunjuk hari dan jam simulasi, indikator fase orbital (Terang atau Gerhana beserta sisa durasinya), serta grup tombol kecepatan waktu (Jeda, 1x, 5x, 20x, 60x).
* **Indikator Metrik Vital Global:** Empat blok ringkasan angka beserta bilah kemajuan warna untuk Neraca Daya Netto (kW), Cadangan Baterai (persen), Rata-rata Tekanan dan Kadar Karbon Dioksida kabin, serta Ketinggian Orbit (km).
* **Skor & Peringatan Kritis:** Penunjuk Indeks Performa Misi (skala 0 hingga 1.000) dan tombol peringatan status kritis yang menyala kuning atau merah; mengklik tombol peringatan langsung memusatkan pandangan kanvas ke modul sumber masalah.

### Panel Utama (Tengah) & Panel Bawah
* **Kanvas Interaktif BGRABitmap:** Menampilkan keseluruhan konfigurasi stasiun luar angkasa. Klik kiri memilih modul, pintu sekat, panel surya, radiator, atau pelabuhan tambat. Seret tombol kanan mouse menggeser kamera secara bebas, sedangkan putaran roda mouse mengatur tingkat perbesaran bertahap.
* **Pemilih Mode Overlay (Bilah Kecil di Tepi Kanvas):** Empat tombol radio untuk mengganti lapisan visualisasi data antara Tampilan Skematis Normal, Peta Panas Termal, Aliran Kelistrikan, dan Tekanan Atmosfer.
* **Panel Bawah (Terbagi Dua Kolom):**
  * *Kolom Kiri (Grafik Telemetri Tren):* Menampilkan kurva garis waktu nyata untuk perbandingan pembangkitan versus beban daya, tren suhu tertinggi modul, dan cadangan oksigen selama satu siklus orbit terakhir.
  * *Kolom Kanan (Log Kejadian & Konsol Sistem):* Daftar kronologis peristiwa sistem dengan tombol penyaring tingkat keparahan (Semua, Peringatan, Kritis). Mengklik entri log yang berkaitan dengan modul tertentu akan langsung menyeleksi modul tersebut.

### Panel Kanan (Inspektor & Kontrol)
* **Inspektor Properti Kontekstual (Bagian Atas):** Isinya berubah total mengikuti objek yang dipilih di kanvas:
  * *Saat memilih Modul Internal:* Menampilkan kondisi fisik, suhu, tekanan, dan konsumsi daya modul tersebut; dilengkapi sakelar toggle pemutus daya utama, tombol perintah buka atau tutup sekat kedap udara di setiap sisi modul, slider batas daya pendingin lokal, serta tombol perintah penugasan perbaikan bagi kru.
  * *Saat memilih Panel Surya atau Radiator:* Menampilkan efisiensi terkini dan luas hambatan udara; dilengkapi slider sudut kemiringan manual, toggle mode pelacakan matahari otomatis, serta tombol pelipatan darurat untuk mengurangi hambatan saat badai atau manuver.
  * *Saat tidak ada objek terpilih:* Menampilkan Ringkasan Global Stasiun, daftar alokasi tugas seluruh kru, serta tombol antrean pemasangan modul baru.
* **Kontrol Operasi & Manuver (Bagian Tengah):** Dropdown pilihan prioritas pemadaman otomatis saat daya kritis, slider target ketinggian orbit, tombol eksekusi pembakaran mesin pendorong beserta estimasi pemakaian propelan, dan tombol konfirmasi jadwal penambatan kargo.
* **Pengaturan Simulasi (Bagian Bawah):** Toggle tampilan grid latar, toggle label angka ringkas di atas modul, serta dropdown pengaturan jeda otomatis saat peringatan kritis muncul.

### Alur Sinkronisasi Kanvas ke Panel Kanan
Ketika pengguna mengklik sebuah area di kanvas, sistem memetakan koordinat layar ke koordinat stasiun dan mencocokkannya dengan batas geometri objek teratas. Objek terpilih segera ditandai dengan bingkai sorotan kontras tinggi di kanvas. Secara serentak, seluruh komponen input di Panel Kanan mengambil nilai aktual objek tersebut dan menyesuaikan visibilitas tombol aksinya. Setiap kali pengguna menggeser slider atau menekan sakelar di Panel Kanan, nilai target baru langsung dikirim ke pengelola status simulasi, memengaruhi perhitungan pada siklus logika berikutnya, dan memunculkan perubahan visual langsung pada aliran atau indikator modul di kanvas.

---

## 5. Strategi Rendering BGRABitmap & Optimasi Performa

### Pemisahan Lapisan Rendering

| Urutan Lapisan | Nama Lapisan | Frekuensi Pembaruan | Elemen Visual Prosedural |
| :--- | :--- | :--- | :--- |
| **Lapisan 1** | Latar Antariksa & Horizon | Hanya saat ukuran jendela berubah atau perubahan signifikan fase orbit | Latar gelap pekat, taburan titik bintang statis, dan gradasi lengkungan atmosfer Bumi yang bergeser antara biru terang dan gelap malam. |
| **Lapisan 2** | Struktur Statis Stasiun | Hanya saat modul baru terpasang, kamera diubah skalanya, atau integritas lambung berubah | Badan silinder modul, rangka penghubung, garis pipa permanen, dan tekstur garis panel bertepi halus (*anti-aliased*) yang disimpan di buffer perantara. |
| **Lapisan 3** | Animasi & Aliran Dinamis | Setiap bingkai gambar (30 hingga 60 kali per detik) | Perubahan sudut visual panel surya dan radiator, garis putus-putus bergerak sepanjang jalur kabel daya dan pipa pendingin sesuai besar aliran, semburan partikel lingkaran transparan pada mesin pendorong, serta ikon posisi kru yang bergerak antar-modul. |
| **Lapisan 4** | Overlay Data & Interaksi | Setiap bingkai gambar | Sapuan warna semi-transparan di atas modul sesuai mode overlay aktif (misalnya gradasi biru ke merah untuk suhu), bingkai sorotan modul terpilih, cincin peringatan berdenyut untuk modul bermasalah, dan label angka ringkas. |

### Teknik Optimasi Beban CPU
* **Caching Buffer Berjenjang:** Lapisan 1 dan Lapisan 2 disimpan sebagai gambar tersimpan di memori. Pada setiap siklus gambar rutin, mesin grafis cukup menyalin hasil gabungan lapisan statis tersebut ke buffer utama sebelum menggambar Lapisan 3 dan Lapisan 4 di atasnya, sehingga prosesor tidak perlu menghitung ulang ratusan garis rangka modul puluhan kali setiap detik.
* **Pra-Rendering Aset Pendaran Ringan:** Efek pendaran lampu indikator, efek semburan gas pendorong, dan simbol kru dibuat sekali saja saat aplikasi pertama kali berjalan ke dalam potongan gambar kecil dengan kanal transparansi. Saat simulasi berjalan, efek tersebut cukup ditempel berulang kali tanpa komputasi efek kabur atau bayangan jatuh waktu nyata yang mahal di CPU.
* **Pembaruan Grafik Terjadwal:** Grafik telemetri di Panel Bawah tidak digambar ulang pada setiap bingkai kanvas utama, melainkan diperbarui setiap satu detik waktu simulasi atau ketika data baru dicatat ke dalam riwayat, sehingga menjaga penggunaan prosesor tetap rendah bahkan pada monitor beresolusi tinggi.
* **Penundaan Render Saat Tidak Aktif:** Penggambaran kanvas dihentikan sementara saat jendela aplikasi diminimalkan, dan penggunaan teknik penyalinan buffer ganda murni memastikan antarmuka bebas kedipan.

---

## 6. Arsitektur State & Siklus Simulasi (Konseptual)

### Hirarki Entitas & Modul
* **Pengelola Dunia Simulasi (Tingkat Puncak):** Menyimpan jam simulasi, posisi sudut orbit, status pencahayaan matahari, daftar kejadian acak aktif, riwayat metrik untuk grafik, dan status target kontrak misi.
* **Stasiun Induk:** Bertindak sebagai koordinator jaringan internal yang memetakan keterhubungan fisik antar-modul (modul mana terhubung ke modul mana melalui pintu sekat mana), menghitung neraca daya terpadu, serta mengelola distribusi cairan pendingin dan cadangan logistik bersama.
* **Modul Stasiun (Entitas Node):** Menyimpan data mandiri berupa volume ruangan, daftar perangkat terpasang, suhu kabin, tekanan udara, komposisi gas, dan persentase integritas lambung. Setiap sambungan antar-modul dikelola oleh entitas Pintu Sekat yang menentukan status keterbukaan aliran udara dan lintasan gerak kru.
* **Entitas Pendukung:** Mencakup daftar Unit Kru (menyimpan lokasi modul saat ini, tingkat stamina, dan tugas perbaikan atau riset yang sedang dijalankan) serta entitas Wahana Kunjungan yang melacak posisi pendekatan, status tambat, dan muatan kargo.

### Pemisahan Ritme Logika dan Penggambaran Layar
* **Siklus Logika Tetap:** Perhitungan fisika dan neraca sumber daya selalu dijalankan menggunakan langkah waktu simulasi yang seragam (satu langkah logika mewakili satu detik waktu simulasi). Urutan pembaruan di dalam satu langkah selalu tetap: pembaruan posisi orbit dan pencahayaan, perhitungan produksi dan alokasi listrik, kalkulasi perpindahan panas, pembaruan konsumsi dan penyaringan atmosfer per modul, evaluasi pergerakan kru, lalu pengecekan kondisi bahaya.
* **Siklus Penggambaran Independen:** Penggambaran kanvas BGRABitmap dipicu oleh pewaktu layar terpisah dengan target 30 hingga 60 bingkai per detik. Proses gambar hanya membaca kondisi terkini dari Pengelola Dunia Simulasi tanpa pernah memodifikasi variabel fisika.
* **Pembatasan Pembaruan Kontrol Antarmuka:** Penyegaran label angka, bilah kemajuan, dan daftar kontrol standar pada Panel Header dan Panel Kanan dibatasi sekitar empat kali per detik agar sistem antarmuka desktop tetap responsif dan tidak terbebani antrean pembaruan tampilan teks.

### Penanganan Perubahan Kecepatan Waktu
* **Mode Jeda:** Siklus logika dihentikan sepenuhnya sehingga tidak ada perubahan nilai fisika maupun konsumsi sumber daya. Namun, siklus penggambaran layar dan seluruh interaksi pengguna (menggeser kamera, mengecek modul, mengatur katup atau prioritas daya) tetap aktif penuh agar pemain dapat menyusun strategi penanganan darurat tanpa tekanan waktu.
* **Mode Akselerasi Waktu (5x hingga 60x):** Mesin simulasi mengeksekusi beberapa langkah logika tetap secara berturut-turut di antara dua bingkai gambar untuk menjaga kestabilan numerik dan akurasi hukum kekekalan energi tanpa memperbesar ukuran langkah waktu. Terdapat batas pengaman jumlah langkah maksimum per siklus pewaktu agar antarmuka tidak membeku pada perangkat spesifikasi rendah, disertai mekanisme perlambatan otomatis kembali ke kecepatan normal atau jeda seketika apabila anomali kritis terdeteksi.

---

## 7. Sistem Progresi, Penilaian & Target Pemain

### Sistem Penilaian Performa
Skor akhir dan Indeks Performa Misi dihitung secara kumulatif dari empat komponen utama yang dievaluasi setiap pergantian hari simulasi:
1. **Stabilitas Keselamatan (Bobot Terbesar):** Diukur dari persentase durasi seluruh modul berpenghuni berada dalam zona suhu, tekanan, dan kualitas udara aman tanpa catatan cedera kru atau pemadaman darurat.
2. **Efisiensi Sumber Daya:** Menilai seberapa optimal daya surya dimanfaatkan, minimnya siklus pengosongan baterai yang terlalu dalam, serta hematnya penggunaan propelan dalam menjaga ketinggian orbit ideal.
3. **Produktivitas Riset:** Dihitung dari jumlah proyek eksperimen yang berhasil diselesaikan tepat waktu tanpa terhenti di tengah jalan akibat kekurangan daya atau suhu ruang yang tidak stabil.
4. **Disiplin Logistik & Pemeliharaan:** Mengukur ketepatan jadwal penerimaan pesawat kargo tanpa penalti keterlambatan serta keberhasilan menjaga rata-rata kondisi mekanis komponen di atas ambang keausan kritis.

### Target Jangka Pendek & Jangka Panjang
* **Target Jangka Pendek (Per Orbit hingga Harian):** Menjaga cadangan baterai selalu di atas 25 persen pada akhir setiap fase gerhana, menuntaskan jadwal perawatan harian sebelum efisiensi pompa merosot di bawah 80 persen, dan menyeimbangkan pembuangan panas saat menjalankan perangkat riset berdaya tinggi.
* **Target Jangka Panjang (Mingguan hingga Akhir Kontrak):** Mengembangkan konfigurasi awal tiga modul menjadi kompleks delapan modul terpadu yang mencakup laboratorium biologi, modul pembangkit tambahan, dan ruang penyimpanan kriogenik; meningkatkan efisiensi sistem daur ulang air dan oksigen hingga melampaui 85 persen; serta menuntaskan lima eksperimen utama agensi antariksa.

### Elemen Pendorong Pengulangan (Replayability)
* **Variasi Profil Orbit Awal:** Pemain dapat memilih skenario orbit yang berbeda sebelum memulai, seperti orbit sangat rendah yang memudahkan pengiriman kargo lebih sering tetapi menuntut koreksi propelan jauh lebih besar, atau orbit berinklinasi tinggi dengan paparan radiasi matahari yang lebih agresif.
* **Kebebasan Topologi Perakitan Modul:** Karena pemain bebas menentukan pelabuhan tambat mana yang dipasangi modul ekspansi baru, struktur fisik stasiun yang berbeda akan menciptakan titik rawan pemutusan daya, distribusi panas, dan rute evakuasi kru yang unik di setiap sesi permainan.
* **Skenario Tantangan & Variasi Benih Acak:** Tersedia mode pemulihan krisis yang langsung menempatkan pemain di tengah stasiun dengan separuh sistem rusak pada menit pertama, serta sistem pengacakan jadwal anomali yang memastikan tidak ada dua sesi permainan dengan pola gangguan yang identik.

---

## 8. Konfigurasi & Balancing Data Simulasi

### 8.1. Konstanta Global & Parameter Lingkungan

| Parameter | Nilai Konfigurasi | Satuan | Keterangan Mekanis |
| :--- | :---: | :--- | :--- |
| **Durasi 1 Orbit Penuh** | 90 | menit | 55 menit Fase Terang (0,917 jam) + 35 menit Fase Gerhana (0,583 jam) |
| **Efisiensi Pengisian Baterai** | 90 | persen | 10% daya pengisian hilang menjadi limbah panas pada modul baterai |
| **Konversi Listrik ke Panas** | 100 | persen | 1 kW beban listrik di dalam modul menghasilkan 1 kWt beban panas internal |
| **Ambang Degradasi Baterai** | Di bawah 30 | persen SoC | Pengosongan di bawah 30% mempercepat penurunan kapasitas maksimum baterai |
| **Kapasitas Panas Udara Kabin** | 0,04 | $\text{kWh} / (^\circ\text{C} \cdot 100\,\text{m}^3)$ | Menentukan seberapa cepat suhu modul naik/turun saat neraca panas tidak imbang |
| **Rasio Elektrolisis Air ke $O_2$** | 1,125 | liter air / kg $O_2$ | Jumlah air yang dipecah generator ECLSS untuk menghasilkan 1 kg oksigen |
| **Batas Bahaya $CO_2$** | 1.000 / 3.000 / 5.000 | ppm | Waspada / Penalti Stamina Kru / Keracunan Kritis (memicu kondisi kalah) |

### 8.2. Tabel Utama Balancing 8 Modul Stasiun
Tiga modul pertama merupakan **Konfigurasi Awal (Starter)**, sedangkan modul ke-4 hingga ke-8 merupakan **Modul Ekspansi**.

| No | Nama Modul (ID) | Massa Kering (ton) | Volume Kabin ($\text{m}^3$) | Daya Siaga / Aktif (kW) | Pembangkit Surya Maks (kW) | Kapasitas Baterai (kWh) | Panas Siaga / Aktif (kWt) | Buang Radiator Terang / Gerhana (kWt) | Luas Hambatan Normal / Terlipat ($\text{m}^2$) |
| :-: | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **1** | **Modul Inti Kendali** *(CORE)* | 20,0 | 80 | 1,8 / 3,5 | 18,0 | 14,0 | 1,8 / 3,5 | 7,0 / 9,0 | 28 / 14 |
| **2** | **Simpul & Tambat** *(NODE)* | 12,0 | 45 | 0,5 / 1,5 | 0,0 | 4,0 | 0,5 / 1,5 | 1,0 / 1,2 | 10 / 10 |
| **3** | **Hunian & ECLSS** *(HAB)* | 16,0 | 75 | 1,5 / 3,5 | 0,0 | 4,0 | 1,5 / 3,5 | 1,5 / 1,8 | 12 / 12 |
| **4** | **Rangka Surya & EPS** *(SOLAR)* | 14,5 | 0* | 0,3 / 0,8 | 36,0 | 40,0 | 0,5 / 1,2 | 2,0 / 2,5 | 65 / 18 |
| **5** | **Rangka Radiator** *(ATCS)* | 11,0 | 15 | 0,5 / 2,2 | 0,0 | 2,0 | 0,5 / 2,2 | 28,0 / 36,0 | 35 / 12 |
| **6** | **Lab Riset Utama** *(SCILAB)* | 15,0 | 70 | 2,5 / 9,5 | 0,0 | 4,0 | 2,5 / 9,5 | 1,5 / 1,8 | 14 / 14 |
| **7** | **Lab Biologi & Hidroponik** *(BIOLAB)* | 13,5 | 65 | 2,0 / 6,5 | 0,0 | 4,0 | 2,0 / 6,5 | 1,5 / 1,8 | 13 / 13 |
| **8** | **Penyimpanan Kriogenik** *(CRYO)* | 10,5 | 50 | 0,5 / 3,0 | 0,0 | 6,0 | 0,5 / 3,0 | 2,0 / 2,4 | 11 / 11 |

*\*Catatan: Modul `SOLAR` berupa rangka luar tak bertekanan (0 $\text{m}^3$), sehingga tidak memerlukan suplai udara dan perbaikannya hanya dapat dilakukan melalui penugasan EVA (luar wahana) atau lengan robotik.*

### 8.3. Kapasitas Logistik, Fungsi Khusus & Parameter Ekspansi

| ID Modul | Kapasitas $O_2$ (kg) | Kapasitas Air (L) | Kapasitas Hidrazin (kg) | Kapasitas Suku Cadang (kg) | Slot Kru Maks | Fungsi & Aturan Khusus |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| **CORE** | 40 | 150 | 400 | 100 | 2 | Memiliki pelindung radiasi (tempat berlindung kru saat badai matahari) dan mesin pendorong utama. |
| **NODE** | 15 | 50 | 100 | 80 | 2 | Menyediakan 4 port sambungan modul dan 1 port tambat pesawat kargo; dilengkapi 1 airlock EVA. |
| **HAB** | 45 | 250 | 0 | 60 | 4 | Unit ECLSS utama: kapasitas serap $CO_2$ 6,5 kg/hari, daur ulang air 85%, pemulihan stamina kru +25%/jam. |
| **SOLAR** | 0 | 0 | 0 | 0 | 0 | Pelipatan panel menurunkan pembangkitan daya menjadi 15%, tetapi memangkas hambatan udara hingga 72%. |
| **ATCS** | 0 | 0 | 0 | 40 | 1 | Daya pompa dapat diatur 25%–100% via slider; efisiensi buang panas sebanding langsung dengan kecepatan pompa. |
| **SCILAB** | 10 | 40 | 0 | 50 | 2 | Menjalankan eksperimen fisika/material; laju riset +10%/hari (tanpa kru) atau +25%/hari (dengan 1 kru aktif). |
| **BIOLAB** | 15 | 120 | 0 | 40 | 2 | Saat aktif: pakai 1,5 L/hari air, hasilkan +0,45 kg/hari $O_2$, serap 0,55 kg/hari $CO_2$, dan jalankan riset biologi. |
| **CRYO** | 180 | 800 | 1.500 | 600 | 1 | Jika daya diturunkan ke Siaga (0,5 kW), pendingin kriogenik mati dan terjadi penguapan (*boil-off*) $O_2$ sebesar 2,5 kg/hari. |

### 8.4. Metabolisme, Konsumsi & Performa Kru
Semua angka dinyatakan **per 1 anggota kru**. Stasiun awal dimulai dengan **2 kru** dan dapat menampung hingga **6 kru** setelah ekspansi.

| Atribut Kru | Kondisi Istirahat / Normal | Kondisi Kerja Berat / Perbaikan | Satuan | Dampak pada Sistem |
| :--- | :---: | :---: | :--- | :--- |
| **Konsumsi Oksigen ($O_2$)** | 0,84 | 1,25 | kg / hari | Ditarik langsung dari modul tempat kru berada |
| **Produksi Karbon Dioksida ($CO_2$)** | 1,00 | 1,50 | kg / hari | Menaikkan konsentrasi ppm di modul tersebut |
| **Konsumsi Air Bruto** | 3,50 | 4,20 | liter / hari | Dengan daur ulang 85% di `HAB`, kehilangan bersih hanya **0,53 L/hari** |
| **Panas Tubuh Metabolik** | 0,12 | 0,25 | kWt | Ditambahkan ke beban panas modul tempat kru berada |
| **Perubahan Stamina** | +25 (di `HAB`) / -2 (jaga) | -12 (dalam) / -25 (EVA) | persen / jam | Di bawah 40%, kecepatan perbaikan dan riset turun 50% |
| **Laju Perbaikan Modul** | — | +8 (dalam) / +5 (EVA) | persen integritas / jam | Mengonsumsi **2,5 kg suku cadang** per +10% perbaikan integritas |

### 8.5. Parameter Orbital, Propulsi & Degradasi Komponen
* **Peluruhan Ketinggian Orbit:**
  * Dihitung dari rasio *Luas Hambatan Total ($\text{m}^2$) dibagi Massa Total Stasiun (ton)*.
  * **Ketinggian 420 km (Nominal):** 63 meter/hari per satuan rasio ($\text{m}^2/\text{ton}$).
  * **Ketinggian 380 km (Batas Bawah Aman):** 125 meter/hari per satuan rasio.
  * **Ketinggian 320 km (Kritis):** 340 meter/hari per satuan rasio.
* **Konsumsi Propelan (Manuver *Reboost* & Penghindaran Puing):**
  * **Kenaikan Orbit (*Reboost*):** **0,25 kg hidrazin per ton massa total stasiun untuk setiap +1 km ketinggian** (Contoh: menaikkan stasiun 120 ton sebesar +2 km menghabiskan 60 kg hidrazin).
  * **Manuver Penghindaran Puing:** Membutuhkan pembakaran cepat setara 0,40 kg hidrazin per ton massa stasiun (menurunkan risiko benturan ke 0%).
* **Laju Degradasi Harian Komponen (Tanpa Kejadian Acak):**
  * **Sel Surya (`CORE`, `SOLAR`):** Turun **0,4% efisiensi per hari** (melonjak menjadi 3,0%/hari saat Badai Radiasi).
  * **Pompa Pendingin (`ATCS`) & Unit ECLSS (`HAB`):** Turun **1,2% kondisi per hari** saat beban penuh.
  * **Segel Pintu & Lambung Modul:** Turun **0,2% integritas per hari** akibat siklus pemuaian panas siang-malam orbital.
* **Muatan Standar 1 Pesawat Kargo Suplai (Datang tiap 7 Hari):**
  * Membawa total kapasitas 1.200 kg (kombinasi default yang dapat disesuaikan pemain sebelum peluncuran: 120 kg $O_2$, 300 L air, 500 kg hidrazin, dan 280 kg suku cadang).

### 8.6. Verifikasi Neraca Simulasi (*Sanity Check*)

| Metrik Keseimbangan | Stasiun Awal (3 Modul, 2 Kru) | Stasiun Penuh (8 Modul Aktif, 6 Kru) | Analisis Gameplay |
| :--- | :---: | :---: | :--- |
| **Massa Kering Total** | 48,0 ton | 112,5 ton | Stasiun penuh (+logistik ~125 ton) realistis setara stasiun orbital modern |
| **Beban Listrik Aktif** | 8,5 kW | 30,5 kW | — |
| **Kebutuhan Energi 1 Orbit** *(termasuk rugi baterai)* | 13,30 kWh | 47,73 kWh | — |
| **Produksi Surya 1 Orbit** *(55 menit terang, eff 100%)* | 16,50 kWh *(Surplus +3,20 kWh)* | 49,50 kWh *(Surplus +1,77 kWh)* | Pada stasiun penuh, degradasi sel surya sebesar 5% saja sudah memaksa pemain memadamkan sebagian lab saat gerhana atau segera merawat panel |
| **Pengosongan Baterai per Gerhana** | 4,96 dari 22,0 kWh (turun ke 77%) | 17,79 dari 78,0 kWh (turun ke 77%) | Cadangan cukup aman di kondisi prima, tetapi menyusut cepat jika terjadi kerusakan baterai atau pelipatan panel surya |
| **Panas Internal vs Buang Radiator (Terang)** | 8,74 kWt vs 9,50 kWt | 31,22 kWt vs 44,50 kWt | Margin awal sangat ketat (+0,76 kWt); di stasiun penuh, kerusakan 40% pada `ATCS` langsung menciptakan defisit panas di fase terang |
| **Laju Peluruhan Orbit (di 420 km)** | ~65 meter / hari | ~95 meter / hari | Membutuhkan koreksi propelan rutin setiap 5–7 hari; pelipatan panel surya memangkas peluruhan stasiun penuh menjadi ~52 m/hari |

---

## 9. Konfigurasi Kejadian Acak & Skenario Krisis

### 9.1. Aturan Global Pengelola Kejadian (*Event Director*)

| Parameter Direktur | Nilai Konfigurasi | Satuan | Fungsi Mekanis |
| :--- | :---: | :--- | :--- |
| **Masa Tenang Awal (*Grace Period*)** | 3 | hari simulasi | Tidak ada kejadian acak pada Hari 1–3 agar pemain sempat menstabilkan stasiun awal |
| **Batas Kejadian Aktif Serentak** | 2 | kejadian | Maksimal 2 kejadian aktif bersamaan (kecuali kebocoran sekunder akibat benturan) |
| **Jeda Global Antar-Kejadian** | 18 | jam simulasi | Waktu minimum setelah satu kejadian dipicu sebelum undian kejadian baru dibuka |
| **Interval Evaluasi Undian** | 6 | jam simulasi | Probabilitas harian dibagi rata menjadi 4 kali pengecekan per hari |
| **Faktor Eskalasi Mingguan** | +15 | persen relatif / minggu | Mulai Minggu ke-2, peluang dasar seluruh kejadian meningkat bertahap hingga Hari ke-30 |
| **Perlindungan Anti-Sepi** | +2 | persen / hari tanpa kejadian | Jika 5 hari berturut-turut tanpa kejadian, peluang naik bertahap agar tempo tetap hidup |

### 9.2. Tabel Konfigurasi Induk 5 Kejadian Acak
Seluruh nilai probabilitas berikut berlaku untuk skenario **Orbit Nominal (420 km, Inklinasi Sedang)**.

| ID Kejadian | Nama Kejadian | Probabilitas Harian Dasar | Peringatan Dini (*Lead Time*) | Durasi Kejadian | Jeda Ulang Khusus (*Cooldown*) | Target Sistem |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **EVT_SOLAR_STORM** | **Badai Radiasi Matahari** | 6,0% | 30 menit | 3 – 8 jam (2 – 5 orbit) | 5 hari | Panel Surya, Sensor, Kru |
| **EVT_MICROMETEOROID** | **Hantaman Mikrometeorit** | 5,0% + 0,02% per $\text{m}^2$ hambatan | 0 menit (Instan) | Instan (kerusakan menetap) | 3 hari | Radiator, Panel Surya, atau Lambung |
| **EVT_MICRO_LEAK** | **Kebocoran Mikro Lambung** | 6,0% (+3,0% per modul di bawah 80% integritas) | Terdeteksi saat tekanan turun 1,5 kPa | Hingga ditambal kru | 3 hari | 1 Modul Bertekanan acak |
| **EVT_SPACE_DEBRIS** | **Peringatan Puing Antariksa** | 5,0% | 45 – 90 menit | Instan pada titik pendekatan | 4 hari | Seluruh Stasiun / 1 Modul acak |
| **EVT_CARGO_DELAY** | **Penundaan Wahana Kargo** | 18,0% per jadwal kargo* | 24 jam sebelum jadwal tambat | Tunda 2 – 4 hari | 1 siklus kargo (7 hari) | Logistik & Jadwal Tambat `NODE` |

*\*Catatan: `EVT_CARGO_DELAY` hanya dievaluasi satu kali pada H-1 sebelum jadwal kedatangan kargo rutin (Hari ke-6, 13, 20, dan 27), setara probabilitas harian efektif sekitar 2,6%.*

### 9.3. Matriks Dampak Numerik, Mitigasi & Biaya Pemulihan

#### A. Badai Radiasi Matahari (`EVT_SOLAR_STORM`)
| Aspek | Kondisi Tanpa Mitigasi | Kondisi Dengan Mitigasi | Keterangan Mekanis |
| :--- | :--- | :--- | :--- |
| **Degradasi Sel Surya** | **3,0% / hari** (0,125% / jam) | **1,5% / hari** (panel dilipat) | Kembali ke 0,4%/hari saat badai usai; pelipatan memangkas daya surya menjadi 15% |
| **Dampak ke Kru** | Stamina **-18% / jam**; Penalti Keselamatan **-15 poin / jam** | **0 penalti** jika kru berlindung di `CORE` | Tugas EVA otomatis dikunci hingga badai berakhir |
| **Gangguan Telemetri** | Derau pembacaan **$\pm 8\%$** pada sensor non-kritis | Tidak dapat dimitigasi penuh | Pengukuran daya dan suhu di grafik berfluktuasi semu selama badai |

#### B. Hantaman Mikrometeorit (`EVT_MICROMETEOROID`)
| Target Hantaman (Bobot) | Penurunan Kondisi / Integritas | Dampak Langsung ke Subsistem | Biaya & Mode Pemulihan |
| :--- | :---: | :--- | :--- |
| **Radiator `ATCS` / `CORE` (35%)** | Integritas **-30% hingga -45%** | Daya buang panas merosot proporsional hingga **-40%** | Wajib EVA; 6 – 9 jam kerja kru; **7,5 – 11,25 kg** suku cadang |
| **Panel Surya `SOLAR` / `CORE` (35%)** | Efisiensi **-15% hingga -25%** | Pembangkitan puncak surya langsung terpotong permanen | Wajib EVA; 3 – 5 jam kerja kru; **3,75 – 6,25 kg** suku cadang |
| **Lambung Modul Bertekanan (30%)** | Integritas **-20% hingga -35%** | **60% peluang** langsung memicu `EVT_MICRO_LEAK` tingkat Sedang | Perbaikan internal; 2,5 – 4,5 jam kerja; **5,0 – 8,75 kg** suku cadang |

#### C. Kebocoran Mikro Lambung (`EVT_MICRO_LEAK`)
Terbagi menjadi dua tingkat keparahan: **Minor (bobot 75%)** dari keausan segel alami, dan **Sedang (bobot 25% atau pemicu mikrometeorit)**.

| Parameter Kebocoran | Tingkat Minor | Tingkat Sedang | Catatan Simulasi |
| :--- | :---: | :---: | :--- |
| **Laju Penurunan Tekanan** | **-2,5 kPa / jam** | **-6,0 kPa / jam** | Berlaku untuk modul terisolasi; terbagi rata ke modul terhubung jika pintu sekat terbuka |
| **Kehilangan Oksigen ($O_2$)** | **0,40 kg / jam** | **1,10 kg / jam** | Terus menyedot tangki utama selama katup kompensasi tekanan `ECLSS` aktif |
| **Ambang Bahaya Kru** | Di bawah **70 kPa** (stamina -20%/jam) | Di bawah **40 kPa** (fatal dalam 10 menit) | Menutup pintu sekat mengisolasi kebocoran hanya di 1 modul |
| **Pemulihan (Penambalan)** | **1,5 jam** kerja + **3,0 kg** suku cadang | **3,0 jam** kerja + **6,0 kg** suku cadang | Jika tekanan ruang di bawah 60 kPa, laju kerja kru melambat 35% (wajib baju bertekanan) |

#### D. Peringatan Puing Antariksa (`EVT_SPACE_DEBRIS`)
| Keputusan Pemain | Biaya Langsung | Risiko Tabrakan | Dampak Apabila Tabrakan Terjadi |
| :--- | :--- | :---: | :--- |
| **Eksekusi Manuver Penghindaran** | **0,40 kg hidrazin / ton massa stasiun** (~20 kg awal; ~50 kg stasiun penuh) | **0%** | Bonus kenaikan orbit **+0,5 hingga +1,2 km**; eksperimen sensitif getaran di `SCILAB` tertunda 2 jam |
| **Abaikan / Propelan Tidak Cukup** | 0 kg hidrazin | **25% – 45%** (ditampilkan pada peringatan) | Jika meleset: aman. Jika menghantam 1 modul acak: integritas **-60% hingga -85%**, kebocoran berat **-18 kPa / jam**, putus daya lokal, dan kru di dalam modul cedera (**-60% stamina**) |

#### E. Penundaan Wahana Kargo (`EVT_CARGO_DELAY`)
| Opsi Respons | Durasi Penundaan | Kapasitas Muatan Kargo | Dampak Skor & Logistik |
| :--- | :--- | :--- | :--- |
| **Terima Penjadwalan Ulang** | **+2 hingga +4 hari** (siklus berikutnya bergeser mengikuti kedatangan aktual) | **1.200 kg** (penuh) | Tidak ada penalti skor; memaksa cadangan menahan konsumsi ekstra (stasiun 6 kru butuh cadangan ekstra ~15 kg $O_2$ dan ~10 L air untuk 3 hari) |
| **Minta Peluncuran Darurat** | **+1 hari** | Dipangkas menjadi **750 kg** | Penalti Indeks Performa Misi **-40 poin** akibat biaya darurat agensi |

### 9.4. Pengubah Probabilitas Berdasarkan Skenario Orbit

| Skenario Orbit | Badai Radiasi | Mikrometeorit | Kebocoran Mikro | Puing Antariksa | Penundaan Kargo | Karakteristik Tantangan |
| :--- | :---: | :---: | :---: | :---: | :---: | :--- |
| **Orbit Nominal (420 km)** | 1,0x | 1,0x | 1,0x | 1,0x | 1,0x | Pengalaman standar seimbang |
| **Orbit Sangat Rendah (360 km)** | 0,8x | 1,0x | 1,2x | 1,6x | 0,6x | Kargo lebih andal, tetapi boros propelan karena hambatan tinggi dan padat puing |
| **Orbit Inklinasi Tinggi ($51,6^\circ+$)** | 2,0x | 1,2x | 1,0x | 1,3x | 1,3x | Sering menghadapi badai matahari; panel surya cepat aus dan kru sering berlindung di `CORE` |
| **Mode Krisis / Veteran** | 1,5x | 1,5x | 1,5x | 1,5x | 1,5x | Jeda global turun ke 10 jam dan batas kejadian serentak naik menjadi 3 |

### 9.5. Verifikasi Frekuensi 30 Hari (*Sanity Check*)

| Kejadian Acak | Ekspektasi Jumlah Kemunculan (30 Hari) | Kisaran Tipikal per Sesi | Beban Sumber Daya Tambahan per Sesi |
| :--- | :---: | :---: | :--- |
| **Badai Radiasi Matahari** | ~1,9 kali | 1 – 3 kali | Degradasi panel ekstra ~2% – 5% |
| **Hantaman Mikrometeorit** | ~2,2 kali | 2 – 3 kali | ~15 – 25 kg suku cadang + 1 – 2 misi EVA |
| **Kebocoran Mikro Lambung** | ~2,1 kali *(termasuk sekunder)* | 2 – 3 kali | ~8 – 15 kg suku cadang + ~3 – 8 kg $O_2$ hilang |
| **Peringatan Puing Antariksa** | ~1,6 kali | 1 – 2 kali | ~40 – 100 kg hidrazin (jika semua dihindari) |
| **Penundaan Wahana Kargo** | ~0,7 kali | 0 – 1 kali | Menguji batas cadangan 3 hari penuh |
| **Total Gangguan per Kontrak** | **~8,5 kejadian** | **6 – 11 kejadian** | Rata-rata **1 kejadian tiap 3,2 hari**, cukup menantang tanpa membuat pemain kewalahan |

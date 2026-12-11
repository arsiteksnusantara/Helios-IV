### 1. **ABYSSAL-IX: Deep-Sea Trench Command**

*(Tema: Stasiun Riset Modular di Dasar Palung Laut — Kedalaman 6.000 Meter)*

Kebalikan ekstrem dari ruang hampa: alih-alih menahan udara agar tidak keluar, Anda menahan **tekanan hidrostatik 600 atmosfer** agar tidak meremukkan lambung stasiun.

* **Empat Subsistem Saling Terkait:**
* **Geothermal & Battery (`GEO-PWR`):** Daya berasal dari turbin ventilasi hidrotermal dasar laut. Arus panas bawah laut tidak stabil—terkadang melonjak (risiko *overvoltage*), terkadang mati (wajib pindah ke baterai).
* **Hull Pressure & Ballast (`HYDRO`):** Mengatur tekanan internal, pompa bilga, dan katup pemberat. Retakan mikro di kedalaman ini langsung menyemburkan air bertekanan tinggi yang bisa menenggelamkan satu kompartemen dalam hitungan menit.
* **Gas Mix (`HELIOX`):** Di kedalaman ekstrem, udara biasa beracun. Anda harus menyeimbangkan rasio **Helium-Oksigen** dan penyerap $CO_2$ agar kru tidak terkena narkosis atau keracunan oksigen.
* **Sonar & Tether (`COMMS`):** Mengelola kabel serat optik ke kapal permukaan (jalur suplai kargo *bathysphere* dan data riset).


* **Krisis Unik:** Gempa tektonik dasar laut (memutus kabel suplai sementara), semburan lumpur panas (*black smoker*) yang menyumbat filter pendingin, serta kebocoran air laut yang memaksa Anda menyegel pintu kedap air (*bulkhead*) dan memompa air keluar.
* **Mode Overlay Dashboard:** `Schematic`, `Hull Stress` (peta regangan tekanan), `Flooding/Bilge` (level air tiap ruang), dan `Sonar/Thermal Plume`.

---

### 2. **BOREALIS-IV: Nuclear Icebreaker Operations**

*(Tema: Kapal Pemecah Es Bertenaga Nuklir dalam Ekspedisi Arktik 30 Hari)*

Menggabungkan manajemen ruang mesin kompartemen ala *HELIOS-IV* dengan navigasi rute dinamis melintasi lautan es yang terus bergerak.

* **Empat Subsistem Saling Terkait:**
* **Modular Reactor (`CORE-NUC`):** Mengatur batang kendali (*control rods*), sirkuit pendingin primer air laut, dan turbin uap. Jika *intake* air laut tersumbat es, suhu reaktor melonjak drastis.
* **Propulsion & Hull Heating (`DRIVE`):** Membagi daya listrik antara baling-baling pemecah es dan pemanas lambung anti-beku. Menerobos es tebal membutuhkan daya dorong maksimal yang memicu panas berlebih di ruang mesin.
* **Crew & Medical (`HAB-MED`):** Menjaga suhu kabin di tengah suhu luar `-45 °C`, stamina kru dek, dan perawatan hipotermia.
* **Ice Radar & Routing (`NAV`):** Memilih jalur di peta es satelit—jalur pendek memiliki es sangat tebal (boros daya & merusak lambung), jalur memutar berisiko terjebak badai salju (*blizzard*).


* **Krisis Unik:** Kapal terjepit es yang membeku (*ice-locked*), sumbatan es pada pipa pendingin reaktor, kebakaran ruang turbin (butuh isolasi oksigen ruangan), dan badai Arktik yang memutus radar satelit.
* **Mode Overlay Dashboard:** `Deck Schematic`, `Thermal/Frost` (titik beku vs panas mesin), `Power Bus`, dan `Ice Radar`.

---

### 3. **GRIDLOCK: Blackstart Control**

*(Tema: Pusat Kendali Jaringan Listrik & Reaktor Modular Kota Mandiri)*

Alih-alih mengelola satu wahana, Anda menjadi **Grid Dispatch Director** yang mengoperasikan jaringan energi tertutup sebuah kota kubah/pulau terisolasi selama 30 hari cuaca ekstrem.

* **Empat Subsistem Saling Terkait:**
* **Generation Mix (`GEN`):** Mengatur keseimbangan antara Pembangkit Surya/Angin (fluktuatif mengikuti cuaca), Reaktor Modular Kecil (stabil tapi lambat dinaik-turunkan), dan Turbin Gas Cadangan (cepat tapi boros bahan bakar).
* **Frequency & Load (`FREQ`):** Menjaga frekuensi jaringan tepat di **`50,00 Hz`**. Jika beban kota melebihi pasokan, frekuensi jatuh dan memicu pemadaman berantai (*cascading blackout*); jika terlalu tinggi, transformator terbakar.
* **Substation Thermal (`THERM`):** Setiap gardu induk dan kabel transmisi memiliki batas beban panas. Memindahkan arus terlalu besar lewat satu jalur akan melelehkan trafo.
* **Public Priority & Fuel (`OPS`):** Memutuskan sektor mana yang dipadamkan terlebih dahulu saat krisis (*load shedding*: Industri, Perumahan, Transportasi, atau Rumah Sakit) sambil mengatur jadwal kapal tanker bahan bakar.


* **Krisis Unik:** Gelombang panas ekstrem (beban AC melonjak 160%), sambaran petir yang memutus gardu utama, serangan siber (*telemetry spoofing* di grafik beban), dan pemulihan *Blackstart* (menyalakan ulang jaringan dari kondisi mati total secara bertahap tanpa membuat generator anjlok lagi).
* **Mode Overlay Dashboard:** `Grid Topology`, `Line Load/Heat`, `Voltage/Frequency`, dan `Sector Priority`.

---

Dari ketiga konsep di atas, apakah ada satu yang paling menarik untuk kita bedah lebih dalam menjadi dokumen desain (*blueprint* subsistem & tata letak *MainForm*)?

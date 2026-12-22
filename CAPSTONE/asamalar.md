---
title: "CAPSTONE — Aşamalar, kabul kriterleri ve ipuçları"
type: capstone
---

# Aşamalar

Her aşamanın teslimi deponda bir klasör ya da dosyadır. Kabul kriteri karşılanmadan sonraki aşamaya geçme. İpuçları kademelidir: önce **İpucu 1**'i oku, yetmezse 2'yi. 3. ipucu neredeyse çözümdür; yalnız takıldıysan aç.

| # | Aşama | Teslim | Kabul kriteri | Puan kalemi ([rubrik](rubrik.md)) |
|---|---|---|---|---|
| 1 | Gereksinim | `docs/gereksinimler.md` | ≥10 fonksiyonel + ≥5 fonksiyonel olmayan gereksinim; her biri **test edilebilir** tek cümle ("Sistem hızlı olmalı" değil, "Ajan kuyruğu 1M olayda p95 < 50 ms"). Her gereksinim bir testle ya da ölçümle eşleşir. | Doğruluk, Dokümantasyon |
| 2 | Mimari | ER diyagramı (Mermaid) + `adr/ADR-001..003.md` | Normalizasyon gerekçesi (hangi bağımlılıklar, hangi normal form); her ADR'de **reddedilen ≥1 alternatif** ve nedeni. | Tasarım |
| 3 | Uygulama | `schema/`, `migrations/`, `hd_api` | Boş veritabanında **tek komutla** kurulur; iki kez çalıştırılınca hata vermez. Kabul testleri **T01–T03, T07** geçer. | Doğruluk, Test |
| 4 | İş operasyonları | `queries/` (≥8 rapor) | **T04–T06, T09** geçer. Raporlardan en az biri 5+ tablo, CTE ve window function içerir; her raporun beklenen sonucu kontrol veri setinde `EXCEPT` ile doğrulanır. | Doğruluk |
| 5 | Performans | `perf/rapor.md` + veri üreteci | ≥1M olay (deterministik üreteç, `random()` varsa `setseed`); en yavaş 3 sorgu; her biri için önce/sonra **üçer koşum**, plan kanıtı, yazma maliyeti. Ajan kuyruğu < 50 ms. | Performans |
| 6 | İşlem ve güvenlik | `security/` + iki oturumlu test betiği | **T08, T10** geçer. İki oturumlu betik: (a) aynı ticket'a eşzamanlı iki atamada kayıp güncelleme olmaz; (b) havuzlu bağlantıda `SET` vs `SET LOCAL` farkı gösterilir. | Güvenlik ve eşzamanlılık |
| 7 | Üretim simülasyonu | `ops/runbook.md` | `pg_dump` + geri yükleme tatbikatı **ölçülmüş süreyle**; "yanlışlıkla `DROP TABLE`" → kurtarma; parmak izi ile doğrulama; RPO 15 dk / RTO 1 saat hedefini nasıl karşıladığın (WAL arşivi, PITR) ve neyi ölçemediğin açıkça. **T11, T12** geçer. | Operasyon |
| 8 | Test ve teslim | `tests/` + `README.md` | Tek komut: kurulum + kabul testleri + kendi testlerin (fonksiyonel, negatif, sınır, güvenlik). Tüm kabul testleri GECTI. README: kurulum, mimari özeti, bilinen sınırlar. | Test, Dokümantasyon |

---

## Kademeli ipuçları

### Aşama 2–3: şema

<details><summary>İpucu 1</summary>

Kiracı izolasyonunu yalnız RLS'e bırakma: K2'yi **bileşik yabancı anahtarla** veritabanı düzeyinde imkânsız kıl. M18a'daki "tekil FK çapraz kiracıya izin verdi" bulgusunu hatırla.
</details>

<details><summary>İpucu 2</summary>

Durumu ticket tablosunda bir sütun olarak mı tutacaksın, olaylardan mı türeteceksin? İkisi de geçerli. Sütun tutarsan tetikleyiciyle güncellemen ve olaylarla tutarlılığını test etmen gerekir. Türetirsen sorgu maliyeti artar. Kararını ADR'ye yaz.
</details>

<details><summary>İpucu 3</summary>

`UNIQUE (kiraci_id, id)` + `FOREIGN KEY (kiraci_id, acan_id) REFERENCES kullanici (kiraci_id, id)`. Yönetici için de aynı desen: `FOREIGN KEY (kiraci_id, yonetici_id) REFERENCES kullanici (kiraci_id, id)`. Döngülü yönetici verisini tek `INSERT` ifadesiyle yükle: kısıtlar ifade sonunda denetlenir.
</details>

### Aşama 4: mesai dakikası

<details><summary>İpucu 1</summary>

Dakika dakika saymak doğru ama yavaştır (kabul testi bunu yapar). Gün gün düşün: her gün için `[gün 09:00, gün 18:00)` aralığı ile `[a, b)` aralığının kesişimi.
</details>

<details><summary>İpucu 2</summary>

Saat dilimi tuzağı: "günün 09:00'ı" **yerel** saattir. `timestamp` (saat dilimsiz) üzerinde gün üret, sonra `AT TIME ZONE 'Europe/Istanbul'` ile `timestamptz`'ye çevir. Sonucunu `SET TimeZone = 'UTC'` ve `SET TimeZone = 'America/New_York'` oturumlarında ayrı ayrı test et: aynı çıkmalı.
</details>

<details><summary>İpucu 3</summary>

`generate_series(date, date, interval)` **`timestamptz`** döndürür (date'ten timestamptz'ye örtük dönüşüm tercih edilir) ve oturumun saat dilimine kayar. Argümanları `::timestamp`'e çevir. Her gün için: `greatest(0, least(b, gun_bitis) - greatest(a, gun_baslangic))`, hafta sonu (`isodow`) ve tatil hariç.
</details>

### Aşama 4: ilk yanıt ve durum

<details><summary>İpucu 1</summary>

Kontrol verisindeki olay türlerini ve kimin yaptığını say: `SELECT tur, k.rol, count(*) FROM hd_girdi.ticket_olay o JOIN hd_girdi.kullanici k ON k.id = o.yapan_id GROUP BY 1, 2;`. Hangileri "yanıt"?
</details>

<details><summary>İpucu 2</summary>

"En son durum olayı" bir **top-1-per-group** problemidir ([M06b](../modules/M06b_set_lateral.md) `LATERAL`, `DISTINCT ON`, [M12](../modules/M12_window_functions.md) `row_number()`). Ticket 12 ve 16'ya özellikle bak.
</details>

### Aşama 6: RLS

<details><summary>İpucu 1</summary>

Testte `hd_uygulama` rolü görünümünü okuyor ama tüm kiracıları görüyorsa: görünüm **sahibinin** yetkisiyle çalışıyordur. Sahibin süper kullanıcı ya da tablo sahibi ise RLS atlanır.
</details>

<details><summary>İpucu 2</summary>

PostgreSQL 15+: `CREATE VIEW ... WITH (security_invoker = true)`. Bu durumda çağıran rolün alttaki tablolara okuma yetkisi olmalıdır; satırları RLS sınırlar. Tablo sahibine de uygulamak için `FORCE ROW LEVEL SECURITY`.
</details>

<details><summary>İpucu 3</summary>

Politika: `USING (kiraci_id = nullif(current_setting('app.kiraci', true), '')::bigint)`. `true` argümanı ayar yoksa hata yerine `NULL` döndürür; `nullif` boş metni `NULL` yapar; `NULL` ile karşılaştırma hiçbir satırı geçirmez (fail-closed).
</details>

### Aşama 6: KVKK

<details><summary>İpucu 1</summary>

Kişisel veri yalnız `kullanici` tablosunda değildir. T10, şemandaki **her tablonun her satırını** metne çevirip müşterinin adını ve e-postasını arar. Bir "silme log'u" tablosu e-posta tutuyorsa test kalır.
</details>

<details><summary>İpucu 2</summary>

Silme ≠ `DELETE`. Ticket'lar ve olaylar istatistik için kalmalı (T10 `v_sla`'nın 30 satır kalmasını bekler). Kişiyi anonimleştir, müşterinin **yazdığı** mesaj metinlerini temizle, işlemi yalnız kimlik numarasıyla kaydet.
</details>

### Aşama 7: operasyon

<details><summary>İpucu 1</summary>

Gecelik `pg_dump` RPO 15 dakikayı karşılamaz. Neyin karşıladığını [M19](../modules/M19_operasyon.md) §5 B'de bul ve kendi ortamında hangisini **ölçebildiğini**, hangisini yalnız tasarlayabildiğini dürüstçe ayır.
</details>

[⬅️ CAPSTONE](README.md)

---
title: "FINAL — Karma problemler: çözümler"
type: final
---

# Karma problemler — çözümler

SQL çözümlerinin sonuçları eğitim veri setinde (PostgreSQL 17.5 uyumlu motor) çalıştırılarak alındı. Başka bir doğru yazım aynı satırları vermelidir.

**K1.** Araç: LEFT JOIN + koşulu `ON`'da (WHERE'de değil).
```sql
SELECT k.id, k.isim, count(s.id) > 0 AS siparisi_var
FROM kullanicilar k
LEFT JOIN siparisler s ON s.kullanici_id = k.id AND s.durum <> 'iptal'
WHERE k.aktif
GROUP BY k.id, k.isim ORDER BY k.id;
```
9 satır; `true`: 4, 5, 6, 7, 9. `false`: 1, 2, 3, 8 (8'in tek siparişi iptal). `s.durum <> 'iptal'` WHERE'e yazılsaydı siparişsiz kullanıcılar kaybolurdu (yanılgı 7).

**K2.** Araç: top-1-per-group.
```sql
SELECT DISTINCT ON (kullanici_id) kullanici_id, id, toplam_tutar
FROM siparisler ORDER BY kullanici_id, toplam_tutar DESC, id;
-- ya da
SELECT kullanici_id, id, toplam_tutar FROM (
  SELECT *, row_number() OVER (PARTITION BY kullanici_id ORDER BY toplam_tutar DESC, id) AS r FROM siparisler) x
WHERE r = 1;
```
Sonuç (kullanıcı, sipariş, tutar): (4, 2, 75000) · (5, 3, 55000) · (6, 10, 38000) · (7, 5, 3500) · (8, 6, 1500) · (9, 7, 30000). İki sorgunun iki yönlü `EXCEPT`'i 0 satır.

**K3.** Muhasebe haklı. 8 ve 10 numaralı siparişlerin ikişer kalemi var; JOIN her sipariş satırını kalem sayısı kadar çoğaltır (fan-out). 5300 + 38000 = 43 300 fazla sayıldı: 313 300 + 43 300 = 356 600. Düzeltme: kalemlere ihtiyaç yoksa JOIN'i kaldır (`SELECT sum(toplam_tutar) FROM siparisler`). Kalemden bir şey gerekiyorsa önce kalemleri sipariş başına topla, sonra birleştir.

**K4.**
```sql
SELECT u.ad, sum(sk.miktar) AS adet
FROM siparis_kalemleri sk JOIN urunler u ON u.id = sk.urun_id JOIN siparisler s ON s.id = sk.siparis_id
WHERE s.durum <> 'iptal'
GROUP BY u.ad ORDER BY adet DESC, u.ad LIMIT 3;
```
USB-C Hub 10 Port 4 · Mekanik Klavye Cherry 2 · Samsung Galaxy S24 2.

**K5.** `GROUP BY s.id HAVING s.toplam_tutar <> sum(sk.miktar * sk.birim_fiyat)` → bu veri setinde **0 satır** (tutarlı). Garanti yolları:
- (a) `toplam_tutar`'ı saklama, görünümde hesapla.
- (b) Kalem tablosuna `AFTER INSERT/UPDATE/DELETE` tetikleyicisi ile başlığı güncelle ([M15b](../modules/M15b_trigger_plpgsql.md)).
- (c) Toplamı tutarlılık için `DEFERRABLE INITIALLY DEFERRED` bir kısıt tetikleyicisiyle işlem sonunda denetle.

Seçim: okuma ağırsa (b) ya da (c); yazma ağırsa ya da tutarsızlık riski kabul edilemezse (a).

**K6.** 9 Kadin Kislik Mont, 10 Erkek Spor Ayakkabi. `NOT IN (SELECT urun_id FROM siparis_kalemleri)` burada **güvenli**: `urun_id NOT NULL` kısıtlı, alt sorgu NULL döndüremez. Ama bu, şemaya bağlı kırılgan bir varsayımdır; `NOT EXISTS` her durumda doğrudur (yanılgı 2).

**K7.**
```sql
SELECT durum, count(*), round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS yuzde
FROM siparisler GROUP BY durum ORDER BY count(*) DESC, durum;
```
teslim_edildi 5 (50.0) · beklemede, hazirlaniyor, iptal, kargolandi, odendi 1'er (10.0). Window function agregadan **sonra** çalışır: `sum(count(*)) OVER ()`.

**K8.** 0 satır (kural sağlanıyor). Sürekli denetim seçenekleri:
- (1) Kuralı ihlal eden satırları döndüren bir görünüm ve bunu izleyen zamanlanmış iş/alarm.
- (2) Durum geçişini kontrol eden tetikleyici: `durum` `hazirlaniyor`'a geçerken başarılı ödeme yoksa hata.
- (3) Uygulamada durum makinesi.

(2) veritabanı garantisidir, (1) yalnız tespit eder.

**K9.** iPhone 15 Pro 5.00 (1) · Mekanik Klavye Cherry 5.00 (1) · Dell XPS 15 Laptop 4.50 (2) · MacBook Pro 14 inc 4.00 (1) · Samsung Galaxy S24 3.00 (1) · PC Gaming Tower 2.00 (1). Filtre `y.onaylandi` `ON`'da olmalı; yorum sayısında `count(y.*)` ya da `count(y.id)` (`count(*)` LEFT JOIN'de eşleşmeyen satırı 1 sayar).

**K10.** `toplam_tutar - lag(toplam_tutar) OVER (PARTITION BY kullanici_id ORDER BY id)` → (1, 45000, NULL) · (2, 75000, 30000) · (8, 5300, -69700).

**K11.** Recursive CTE ile her kategoriyi köküne eşle, kökleri **LEFT JOIN** ile başa al:
```sql
WITH RECURSIVE agac AS (
  SELECT id, id AS kok FROM kategoriler WHERE ust_id IS NULL
  UNION ALL
  SELECT k.id, a.kok FROM kategoriler k JOIN agac a ON k.ust_id = a.id
), satis AS (
  SELECT a.kok, sk.miktar * sk.birim_fiyat AS tutar
  FROM agac a JOIN urunler u ON u.kategori_id = a.id
  JOIN siparis_kalemleri sk ON sk.urun_id = u.id
  JOIN siparisler s ON s.id = sk.siparis_id AND s.durum <> 'iptal'
)
SELECT k.ad, coalesce(sum(st.tutar), 0) AS ciro
FROM kategoriler k LEFT JOIN satis st ON st.kok = k.id
WHERE k.ust_id IS NULL GROUP BY k.ad ORDER BY ciro DESC;
```
Elektronik 311 800.00 · Giyim 0. Tek zincirde INNER JOIN yazılırsa Giyim kaybolur.

**K12.** Kayıp güncelleme (lost update): iki işlem aynı değeri okur, ikisi de "okunan − 1" yazar. Düzeltmeler:
- (1) Tek ifadede atomik güncelleme: `UPDATE urunler SET stok_adedi = stok_adedi - 1 WHERE id = $1 AND stok_adedi > 0 RETURNING stok_adedi`. Satır kilidi ikinciyi bekletir, koşul yeniden değerlendirilir.
- (2) Okuma-karar-yazma gerekiyorsa `SELECT … FOR UPDATE`.

`SERIALIZABLE` + yeniden deneme de olur, ama burada pahalı ([M13a](../modules/M13a_transaction_acid_izolasyon.md), [M14](../modules/M14_kilitler_deadlock.md)).

**K13.** B-tree baştaki joker karakteri kullanamaz. `CREATE EXTENSION pg_trgm; CREATE INDEX … USING gin (ad gin_trgm_ops);` ([M10b](../modules/M10b_ozel_index_tipleri.md)). Ölç:
- Önce/sonra `EXPLAIN (ANALYZE, BUFFERS)`, üçer koşum.
- 3 karakterden kısa aramalar (trigram oluşmaz, index yardım etmez).
- Index boyutu ve yazma maliyeti.

Alternatif: tam metin arama (`tsvector`) kelime bazlı aramada daha uygundur.

**K14.**
1. `EXPLAIN (ANALYZE, BUFFERS)` ile planı al, tahmini ve gerçek `rows`'u karşılaştır.
2. Yükleme sonrası istatistikler eski olabilir: `ANALYZE` tablo, planı tekrar al ([M17](../modules/M17_performans_tuning.md) Örnek 9).
3. Yükleme şişme ya da sıralama bozulması yarattıysa (BRIN, korelasyon) boyutlara ve `pg_stat_user_tables`'a bak. Kilit bekleme olasılığını `pg_stat_activity.wait_event` ile ele.

Kural: tek değişiklik, yeniden ölç.

**K15.**
- Tablo: `urun_fiyat_gecmisi(urun_id, fiyat, gecerli_baslangic timestamptz, gecerli_bitis timestamptz)`.
- Kayıt: `AFTER UPDATE OF fiyat ON urunler … WHEN (OLD.fiyat IS DISTINCT FROM NEW.fiyat)` tetikleyicisi.
- Riskler:
  - Tetikleyici her güncellemeyi yavaşlatır.
  - Toplu güncellemelerde geçmiş tablo hızla büyür (bölümleme, saklama süresi).
  - Aynı anda iki güncelleme aralıkları çakıştırmasın: `EXCLUDE USING gist (urun_id WITH =, tstzrange(...) WITH &&)` ([M10b](../modules/M10b_ozel_index_tipleri.md)).

**K16.** `ORDER BY` içine giren tanımlayıcı parametre olamaz: kullanıcı girdisi SQL'e gömülüyor, injection. Düzeltme:
- Beyaz liste: `{'toplam_tutar': 'toplam_tutar', 'tarih': 'olusturma'}` eşlemesi; listede yoksa varsayılan.
- Tanımlayıcıyı güvenli birleştirme ile ekle: `format('%I', ...)` ya da psycopg `sql.Identifier`.
- Yön için de beyaz liste: `ASC`/`DESC`.

([M16a](../modules/M16a_sql_injection.md) Örnek 17.)

**K17.** `CHECK (durum IN (...))` kısıtını değiştirmek: yeni kısıtı `NOT VALID` ile ekle (anlık, `ACCESS EXCLUSIVE` ama kısa). Sonra `VALIDATE CONSTRAINT` (`SHARE UPDATE EXCLUSIVE`, okuma ve yazmalarla eşzamanlı). Sonra eski kısıtı düşür. Her adımda `SET lock_timeout = '3s'` ve yeniden deneme. Uygulamayı yeni değeri **yazmadan önce** okuyabilir hale getir (expand → contract) ([M08b](../modules/M08b_er_tasarim_migration.md)). `enum` tipi olsaydı: `ALTER TYPE … ADD VALUE` (işlem içinde kısıtları var).

**K18.**
```sql
SELECT id, ad, fiyat,
       round(avg(fiyat) OVER (PARTITION BY kategori_id), 2) AS kategori_ort,
       fiyat > avg(fiyat) OVER (PARTITION BY kategori_id) AS ortalamanin_ustunde
FROM urunler ORDER BY id;
```
Laptop kategorisi (4): ortalama 60 000; MacBook `true`, Dell `false`. Tek ürünlü kategorilerde ürün kendi ortalamasıdır → `false`.

**K19.** Kanıt geri yükleme tatbikatıdır ([M19](../modules/M19_operasyon.md) §5 A):
1. Yedeğin ayrı bir veritabanına **geri yüklenebildiği** ve süresi (RTO'nun gerçek değeri).
2. Kaynakla geri yüklenenin **eşitliği**: tablo başına satır sayısı + içerik parmak izi (`md5(string_agg(... ORDER BY pk))`) + nesne envanteri (görünüm, index, yetki, rol).
3. Yedeğin **yaşı/kapsamı**: en son başarılı yedeğin zamanı → RPO. WAL arşivi varsa son arşivlenen WAL.

**K20.**
- Roller: `uygulama` (giriş), satıcıya özel DB rolü **yok**.
- Kimlik: oturum ayarıyla, `SET LOCAL app.satici = $1` her işlemin içinde.
- Politika: `ALTER TABLE urunler ENABLE/FORCE ROW LEVEL SECURITY; CREATE POLICY p ON urunler USING (satici_id = nullif(current_setting('app.satici', true), '')::int) WITH CHECK (satici_id = nullif(current_setting('app.satici', true), '')::int);`. `WITH CHECK` başkasının adına ürün yazmayı engeller.
- Havuz tuzağı: `transaction` kipinde `SET` (LOCAL olmadan) bir sonraki istemciye sızar; her zaman `SET LOCAL` ([M16b](../modules/M16b_yetkilendirme_rls.md) Örnek 9).
- Ayar yoksa: fail-closed, `NULL` → 0 satır.

[⬅️ Problemler](02_karma_problemler.md) · [FINAL](00_harita.md)

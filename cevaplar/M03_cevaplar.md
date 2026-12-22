---
title: "M03 — Cevap Anahtarı"
type: cevap
modul: "[[M03_join_turleri|M03]]"
---

# M03 — Cevap Anahtarı

## Kontrol soruları

**1.** İki hata: (Tuzak 1) `WHERE s.durum = 'teslim_edildi'` eşleşmeyen satırların NULL'unu UNKNOWN yapıp eler → `LEFT JOIN` fiilen `INNER JOIN` olur, siparişsiz adresler kaybolur; (Tuzak 5) `count(*)` NULL'lu satırı da sayar → siparişsiz adres 1 gösterir. Düzeltme:
```sql
SELECT a.id, count(s.id) AS teslim FROM adresler a
LEFT JOIN siparisler s ON s.adres_id = a.id AND s.durum = 'teslim_edildi'
GROUP BY a.id ORDER BY a.id;
```
`EXPLAIN`: hatalı sürümde planner join'i `Hash Join`'e (iç birleşime) indirir; düzeltilmiş sürümde `Hash Left Join`/`Hash Right Join` kalır.

**2.** Her kalemin `siparis_id`'si tam bir siparişe eşleşir (FK) ve her siparişin en az bir kalemi vardır → sonuç = kalem sayısı = 12 (doğrulandı). Kalemi olmayan sipariş varsa (`INNER JOIN`'de düşer) ya da kalemin siparişi yoksa 12'den az; sipariş tarafında aynı anahtarlı birden çok satır olsaydı (anahtar benzersiz değil) fazla olurdu.

**3.** Fan-out: `siparisler` kalemlerle join'lenince her sipariş kalem sayısı kadar tekrarlanır, `sum(toplam_tutar)` tekrarlı toplanır. Düzeltmeler: (a) önce kalem düzeyinde topla, sonra join'le (alt sorgu/CTE içinde `GROUP BY siparis_id`); (b) ciroyu tek kaynaktan hesapla — ya yalnız `siparisler.toplam_tutar` (join'siz) ya da yalnız `sum(miktar * birim_fiyat)`. Tercih: (a)/(b) — doğru taneciği (grain) korur; `sum(DISTINCT toplam_tutar)` **yanlış** bir "düzeltme"dir (eşit tutarlı iki farklı siparişi teke indirir).

**4.** Hata değil. `Hash Right Join` planner'ın **küçük tabloyu** hash tarafına koymak için tarafları çevirmesidir: `A LEFT JOIN B` ≡ `B RIGHT JOIN A`. Anlamsal olarak sorgun neyse odur; Örnek 14'teki asıl alarm `LEFT JOIN` yazıp planda düz `Hash Join` görmektir.

**5.** Evet, değişir — `NATURAL JOIN` aynı adlı **tüm** sütunlarda eşitlik arar; yeni ortak `guncelleme` sütunu join koşuluna sessizce eklenir ve satırların çoğu eşleşmez. Kurgu:
```sql
CREATE TABLE test_m03.a (id int, ad text); CREATE TABLE test_m03.b (id int, puan int);
INSERT INTO test_m03.a VALUES (1,'x'),(2,'y'); INSERT INTO test_m03.b VALUES (1,10),(2,20);
SELECT count(*) FROM test_m03.a NATURAL JOIN test_m03.b;          -- 2
ALTER TABLE test_m03.a ADD guncelleme timestamptz DEFAULT now();
ALTER TABLE test_m03.b ADD guncelleme timestamptz DEFAULT now() - interval '1 day';
SELECT count(*) FROM test_m03.a NATURAL JOIN test_m03.b;          -- 0
```
Kural: `JOIN ... ON` (ya da `USING (id)`) ile join sütunlarını açıkça yaz.

## Laboratuvar çözüm notları

- **SV1:** 7 eşleşme; `LEFT` +1 (siparişsiz adres 4) = 8; `RIGHT` +3 (adressiz siparişler) = 10; `FULL` = 7 + 1 + 3 = 11.
- **SV2** (doğrulanmış): (a) **0** — iptal edilen tek sipariş adressizdir ve `WHERE` eşleşmeyenleri eler; (b) **4** — `ON`'daki koşul eşleşmeyi sınırlar, dört adresin hepsi NULL'larla korunur; (c) **1** — adresli iptal siparişi olmadığı için `s.durum = 'iptal'` hiçbir satırda TRUE değildir; `OR s.id IS NULL` **hiç siparişi olmayan** adresi (4) kurtarır. Bu, Örnek 8'deki anti-join deseninin bir varyantıdır.
- **SV3** (doğrulanmış):
```sql
-- 1) üç yol da kullanıcı 1, 2, 3, 10'u verir
SELECT k.id FROM kullanicilar k LEFT JOIN siparisler s ON s.kullanici_id = k.id WHERE s.id IS NULL;
SELECT id FROM kullanicilar k WHERE NOT EXISTS (SELECT 1 FROM siparisler s WHERE s.kullanici_id = k.id);
SELECT id FROM kullanicilar EXCEPT SELECT kullanici_id FROM siparisler;
-- 2) count(s.id): siparişsizler 0
SELECT k.id, count(s.id) FROM kullanicilar k LEFT JOIN siparisler s ON s.kullanici_id = k.id GROUP BY k.id ORDER BY k.id;
-- 3) hiç satılmamış ürünler 0 ile (Kadin Kislik Mont, Erkek Spor Ayakkabi)
SELECT u.id, u.ad, coalesce(sum(sk.miktar), 0) AS adet
FROM urunler u LEFT JOIN siparis_kalemleri sk ON sk.urun_id = u.id GROUP BY u.id, u.ad ORDER BY u.id;
-- 4) self-join
SELECT c.ad, coalesce(p.ad, '(kök)') AS ust FROM kategoriler c LEFT JOIN kategoriler p ON p.id = c.ust_id ORDER BY c.id;
-- 5) fan-out: join'li 130600.00, doğru 125300.00
SELECT sum(toplam_tutar) FROM siparisler WHERE kullanici_id = 4;
```
- **SV4** (M05'ten sonra; doğrulanmış):
```sql
SELECT a.id, a.sehir,
       count(s.id)                                         AS siparis,
       count(s.id) FILTER (WHERE s.durum = 'teslim_edildi') AS teslim,
       coalesce(sum(s.toplam_tutar), 0)                    AS ciro
FROM adresler a LEFT JOIN siparisler s ON s.adres_id = a.id
GROUP BY a.id, a.sehir ORDER BY ciro DESC, a.id;
-- 1 Istanbul 3 3 125300.00 · 2 Ankara 2 0 80000.00 · 3 Izmir 2 1 73000.00 · 4 Istanbul 0 0 0
```
Kalem toplamı (`sum(miktar * birim_fiyat)`) her siparişte `toplam_tutar`'a eşittir (doğrulandı); ciroyu kalemlerden hesaplıyorsan önce sipariş başına toplayıp sonra adresle join'le. Planda iki `LEFT JOIN` de *Left/Right* join olarak kalmalı. SQLite'ta `FILTER` 3.30+ ile desteklenir; eski sürümde `sum(CASE WHEN ... THEN 1 ELSE 0 END)`.

[⬅️ Modül](../modules/M03_join_turleri.md) · [Cevap dizini](README.md)

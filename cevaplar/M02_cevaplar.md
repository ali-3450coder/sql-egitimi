---
title: "M02 — Cevap Anahtarı"
type: cevap
modul: "[[M02_select_temelleri|M02]]"
---

# M02 — Cevap Anahtarı

## Kontrol soruları

**1.** `siparisler.adres_id` NULL içerir → `a.id NOT IN (..., NULL)` hiçbir satır için TRUE olamaz → 0 satır. Doğrusu:
```sql
SELECT * FROM adresler a WHERE NOT EXISTS (SELECT 1 FROM siparisler s WHERE s.adres_id = a.id);  -- adres 4
```
Alternatif `NOT IN (SELECT adres_id FROM siparisler WHERE adres_id IS NOT NULL)` doğru sonucu verir, ama planda `NOT EXISTS` bir **Hash Anti Join** olur; `NOT IN` ise NULL semantiği yüzünden anti join'e çevrilemez ve `hashed SubPlan` (büyük veride düz `SubPlan`) olarak kalır. `NOT EXISTS` hem NULL-güvenli hem ölçeklenir.

**2.** `x` NULL olan satırlarda `x > 0` de `NOT (x > 0)` de UNKNOWN'dur; iki `FILTER` da o satırı saymaz. Ölçüm: `adres_id > 0` → 7, `NOT (adres_id > 0)` → 0, toplam 10; eksik 3 satır NULL'dur. İki değerli mantıkta `P` ile `NOT P` toplamı her zaman satır sayısıdır; bu fark yalnız üç değerli mantıkta mümkündür.

**3.** Eşit `olusturma` değerine sahip satırların sırası tanımsızdır ve her sorguda değişebilir → sayfa sınırındaki bir satır iki sayfada görünebilir, bir başkası hiç görünmeyebilir. Düzeltme: benzersiz bir tie-breaker ekle — `ORDER BY olusturma DESC, id DESC`. Kanıt: aynı sayfalama sorgusunu tie-breaker'lı çalıştır ve tüm sayfaların id'lerini birleştir; tekrar ve eksik olmamalı (`count(*) = count(DISTINCT id)`).

**4.** Mantıksal değerlendirme sırası `FROM → WHERE → SELECT → ORDER BY`. `WHERE` çalışırken `kdvli` takma adı henüz yoktur → `column "kdvli" does not exist`. `ORDER BY` `SELECT`'ten **sonra** değerlendirildiği için takma adı görür. Düzeltme: `WHERE fiyat * 1.2 > 100` ya da alt sorgu.

**5.** PostgreSQL'de `lower()`/`ILIKE` veritabanının `LC_CTYPE` ayarına bağlıdır: UTF-8 bir locale'de (ör. `en_US.UTF-8`, `tr_TR.UTF-8`) `Ş → ş` katlanır, `C` locale'inde yalnız ASCII katlanır. Türkçe olmayan bir locale'de `lower('I')` `i` verir (`ı` değil). SQLite'ın yerleşik `lower()`/`LIKE` yalnız ASCII harfleri katlar → `ŞULE` `şule` ile eşleşmez. İki motorda çalışan güvenilir yol: arama için **normalize edilmiş** bir sütun tutmak (uygulamada Türkçe kurallarla küçük harfe çevrilip yazılır) ve onunla eşitlik/`LIKE` yapmak. Ayrıntı ve iki motorda doğrulanmış tablo modülün Türkçe harf katlama bölümündedir.

## Laboratuvar çözüm notları

- **SV1:** `kosul_true = 7`, `kosul_false = 0`, `toplam = 10`; eksik 3 satır UNKNOWN (adres_id NULL).
- **SV2** (doğrulanmış): (a) `NOT IN (1, 2, NULL)` → **0**; (b) `IN (1, 2, NULL)` → **5**; (c) toplam 10 etmez; (d) NULL'u çıkarınca (a) → 2 (adres_id 3 olan iki sipariş), (b) → 5. Kök neden SV1 ile aynı: NULL'lu karşılaştırma UNKNOWN.
- **SV3** (doğrulanmış):
```sql
SELECT id FROM siparisler WHERE adres_id IS NULL;                                       -- 5, 6, 7
SELECT id FROM adresler a WHERE NOT EXISTS (SELECT 1 FROM siparisler s WHERE s.adres_id = a.id);  -- 4
SELECT ad, fiyat * 1.2 AS kdvli FROM urunler ORDER BY kdvli DESC, id LIMIT 5;           -- id: eşit fiyatlarda kararlı sıra
SELECT ad FROM urunler WHERE lower(ad) LIKE '%pro%';                                     -- iki motorda da çalışır (ASCII arama)
SELECT id, adres_id FROM siparisler ORDER BY adres_id IS NULL, adres_id, id;             -- NULL'lar iki motorda da sonda
```
- **SV4:** `... WHERE lower(durum) LIKE lower(:aranan) ORDER BY toplam_tutar DESC, id LIMIT 3 OFFSET (:sayfa - 1) * 3`. Adressiz siparişler görünmeli — bu yüzden `adresler` ile `INNER JOIN` yapılmaz (gerekirse `LEFT JOIN`). Tie-breaker `id` (benzersiz). `LIMIT` varken `Sort Method: top-N heapsort`, `LIMIT` kaldırılınca `quicksort`. SQLite'ta `ILIKE` yoktur ve `lower()` ASCII'dir. `OFFSET 50000` için veritabanı 50 003 satırı üretip 50 000'ini atar; çözüm anahtar tabanlı sayfalama (`WHERE (toplam_tutar, id) < (:son_tutar, :son_id)`).

[⬅️ Modül](../modules/M02_select_temelleri.md) · [Cevap dizini](README.md)

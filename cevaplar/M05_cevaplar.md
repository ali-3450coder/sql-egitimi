---
title: "M05 — Cevap Anahtarı"
type: cevap
modul: "[[M05_aggregate_group_by|M05]]"
---

# M05 — Cevap Anahtarı

## Kontrol soruları

**S1.** `LEFT JOIN` siparişi olmayan kullanıcıyı NULL'lu **bir** satırla korur; `count(*)` satır saydığı için o kullanıcıya 1 yazar. Sütun toplamı **14**'tür (4 siparişsiz kullanıcı × 1 + 10 sipariş). Doğrusu `count(s.id)` → toplam 10 (doğrulandı).

**S2.** `kullanici_id` ne `GROUP BY`'da ne bir aggregate içinde → `must appear in the GROUP BY clause`. Düzeltmeler:
```sql
SELECT durum, kullanici_id, count(*) FROM egitim.siparisler GROUP BY durum, kullanici_id;   -- durum × kullanıcı kırılımı
SELECT durum, count(DISTINCT kullanici_id) AS kullanici, count(*) FROM egitim.siparisler GROUP BY durum;  -- durum başına özet
```
Bir durumda birden fazla kullanıcı varsa ilki daha çok satır döndürür; ikincisi her durum için tek satırdır. Soru "durum başına" ise ikincisi doğrudur.

**S3.** PostgreSQL, `HAVING`'deki **aggregate içermeyen** ve gruplama sütununa dayanan koşulları planlamada otomatik olarak `WHERE`'e indirir: iki sorgunun planı aynıdır (`Filter`/`Index Cond: musteri_id < 100` taramada). Ölçülen %40 fark gerçek değildir — ilk koşumun soğuk önbelleği, `Planning Time` dalgalanması veya tek koşum gürültüsüdür. Üçer koşumla `Execution Time` bantları örtüşür.

**S4.** `Batches: 41 ... Disk Usage: 31624kB` (ve `temp read/written`): `HashAggregate` 200 000 grubu `work_mem × hash_mem_multiplier`'a sığdıramadı, gruplar diske bölündü. Düzeltme:
```sql
BEGIN; SET LOCAL work_mem = '64MB';
EXPLAIN (ANALYZE, BUFFERS) SELECT musteri_id, count(*) FROM test_perf.siparis GROUP BY musteri_id;   -- Batches: 1, temp yok
COMMIT;
```
Sunucu genelinde aynı değer: her bağlantının her bellek düğümü bu kadar ayırabilir → yük altında bellek tükenir.

**S5.** `HAVING count(*) >= 2` ile yayınlanan iki kişilik gruplarda bir üye kendi maaşını ve ortalamayı bilir: **diğerinin maaşı = 2 × ortalama − kendi maaşı**. Bu tabloda iki kişilik gruplar `muhendislik/Ankara` (155000, 148000) ve `satis/Istanbul` (95000, 102000):
```sql
SELECT departman, sehir, count(*), avg(maas) FROM test_m05.calisan GROUP BY 1, 2 HAVING count(*) = 2;
-- muhendislik/Ankara avg 151500 → 155000'lik kişi: 2*151500 - 155000 = 148000
```
Eşik en az **3** olmalı (k-anonimlik, k = 3): o zaman bir üye yalnız diğer iki kişinin **toplamını** bulabilir. Ama farklı kırılımlı raporlar birleştirilerek fark saldırısı hâlâ mümkündür (SV4.4) — tamamlayıcı bastırma gerekir.

**S6.** Genellikle ikincisi daha hızlıdır: PostgreSQL 17'de `count(DISTINCT ...)` her grup için **sıralama** yapar ve paralelleşmez; `SELECT DISTINCT` ön adımı `HashAggregate` ve paralel plan kullanabilir. Fark **veriye bağlıdır** (grup sayısı, tekrar oranı, `work_mem`). Kural: büyük tablolarda `count(DISTINCT)`'i iki aşamalı `DISTINCT` + `count(*)` ile yeniden yazmayı **ölçerek** dene; küçük gruplarda fark önemsizdir.

## Laboratuvar çözüm notları

- **SV1:** (1) `adet` toplamı 10 — her satır tam bir gruba düşer, bu **zorunludur**. (2) `a ≠ b` satırları siparişi olmayan kullanıcılardır (`a = 1`, `b = 0`). (3) "Kaç müşteri hiç sipariş vermedi?" sorusunu `a = 0` ile aramak yanlış sonuç (0) verir — `a` hiçbir zaman 0 değildir.
- **SV2:** (a) modüldeki katlanır çıktı. (b) İki planın aynı olduğunu (S3) gör. (c) `work_mem` düştükçe `Batches` artar, `512MB`'da 1; süre ile `Batches` doğrusal değildir (§9.3 tablosu).
- **SV3:** modüldeki `<details>` bloğunda doğrulanmış çözüm.
- **SV4:** çözümler ve doğrulanmış çıktılar modülün §8'indedir. Özet: (1) 1 kişilik gruplar (`satis/Izmir`, `ik/Istanbul`, `yonetim/Istanbul`) maaşı doğrudan ifşa eder, 2 kişilik gruplar S5'teki hesapla; (2) k = 3 ile yalnız `muhendislik/Istanbul` kalır; (3) `CASE WHEN count(*) >= 3 THEN avg(maas) END` ile kişi sayısı korunur, ortalama gizlenir; (4) departman toplamı − yayınlanan alt grupların toplamı = bastırılan grubun toplamı; (5) savunma: her yayında **tüm** raporların birleşimini denetleyen tamamlayıcı bastırma ya da gürültü (diferansiyel mahremiyet) gerekir.

[⬅️ Modül](../modules/M05_aggregate_group_by.md) · [Cevap dizini](README.md)

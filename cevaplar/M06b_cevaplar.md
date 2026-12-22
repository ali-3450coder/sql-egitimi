---
title: "M06b — Cevap Anahtarı"
type: cevap
modul: "[[M06b_set_lateral|M06b]]"
---

# M06b — Cevap Anahtarı

## Kontrol soruları

**1.** **0 satır.** `EXCEPT` küme farkıdır ve A \ A = ∅ (doğrulandı).

**2.** `UNION ALL` tekrarları korur: 10 sipariş + 8 yorum satırı = 18 kayıt. "Kaç farklı kullanıcı" sorusu için **`UNION`** (tek kelime) → 6. Alternatif: `count(DISTINCT kullanici_id)` dış sorguda.

**3.** `ROW_NUMBER()` 10 milyon satırın tamamını numaralayıp sonra 10'unu tutar. `LATERAL` + `LIMIT` her kategori için `(kategori_id, fiyat DESC)` index'inden yalnız ilk 10 girdiyi okur:
```sql
SELECT k.id, u.* FROM kategoriler k
CROSS JOIN LATERAL (SELECT * FROM urun u WHERE u.kategori_id = k.id ORDER BY u.fiyat DESC LIMIT 10) u;
```
Okunan satır sayısı 10 000 000'dan 5 × 10 = 50'ye iner (§9.2).

**4.** NULL-güvenli iki yol: `NOT EXISTS (SELECT 1 FROM t WHERE t.y = x)` ve `EXCEPT` (`SELECT x ... EXCEPT SELECT y FROM t`). `NOT EXISTS` dış tablonun satırlarını (kopyalar dahil) korur; `EXCEPT` küme işlemidir, kopyaları eler (`EXCEPT ALL` bag farkı yapar ve sayıları düşer). Kopyaları korumak gerekiyorsa `NOT EXISTS`.

**5.** MySQL `UNION`'da tipleri gevşek birleştirir (sonuç sütunu metin olur); PostgreSQL sütun tipini ilk dalın `integer`'ından çıkarır ve `'abc'`'yi integer'a çeviremez → `invalid input syntax for type integer: "abc"` (doğrulandı). Taşırken tipleri açıkça hizala: `SELECT 1::text UNION SELECT 'abc'`.

## Laboratuvar çözüm notları

SV görevlerinin her biri §5'teki bir örneğin yeniden üretimidir; doğrulanmış çıktılar ilgili örneklerdedir. Kontrol listesi:
- Küme işlemlerinde (`UNION/INTERSECT/EXCEPT` ve `ALL` biçimleri) sonuç sayısını önce kâğıtta hesapla, sonra çalıştır.
- Top-N per group: `ROW_NUMBER()` sürümü ile `LATERAL ... LIMIT` sürümünü aynı index ile `EXPLAIN (ANALYZE, BUFFERS)` altında karşılaştır; `LATERAL`'ın avantajı **grup başına az, bölüm başına çok** satırda büyür (CMP03b'deki 21× ile M06b'deki 2500× farkının sebebi dağılımdır).
- Sonucu doğrularken iki sorgunun aynı satırları verdiğini `EXCEPT ALL` ile iki yönde kontrol et.

[⬅️ Modül](../modules/M06b_set_lateral.md) · [Cevap dizini](README.md)

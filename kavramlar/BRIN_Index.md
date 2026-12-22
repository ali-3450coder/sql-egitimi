---
id: BRIN_Index
title: "BRIN Index"
type: kavram
tags:
  - brin
  - index
  - correlation
  - cluster
  - postgresql
---

# BRIN Index

> **Tanım:** Blok aralığı index'i: her *n* sayfalık aralık için yalnız özet (çoğunlukla min/max) tutar. Çok küçüktür; değeri, sütun değerlerinin **fiziksel sırayla korele** olmasına bağlıdır.

## Nasıl çalışır

- Tablo `pages_per_range` (varsayılan 128) sayfalık aralıklara bölünür; her aralık için tek bir özet satırı saklanır.
- Sorguda planner, koşulla çakışamayacak aralıkları atlar; kalan aralıkların **tüm** satırları `Bitmap Heap Scan` ile okunup koşul yeniden kontrol edilir (*lossy*).
- `pg_stats.correlation` ±1'e yakınsa aralıklar dar ve ayrık olur → çok sayfa atlanır. Korelasyon yoksa her aralığın min/max'ı geniştir → hiçbir şey atlanmaz.
- Yeni eklenen sayfalar özetlenene kadar (VACUUM / `autosummarize` / `brin_summarize_new_values`) her sorguda taranır.

## Örnek

```sql
CREATE INDEX ix_olay_zaman_brin ON olay USING brin (olusturma);
-- yalnız ekleme yapılan, zamanla büyüyen log tablosu: index KB düzeyinde kalır
SELECT correlation FROM pg_stats WHERE tablename = 'olay' AND attname = 'olusturma';
```

## Yaygın hata

Rastgele sıradaki bir sütuna (UUID, müşteri kimliği) BRIN kurmak: index oluşur ama hiçbir aralığı eleyemez, sorgu tam tarama kadar pahalı olur. Ayrıca sık `UPDATE` edilen tablolarda korelasyon zamanla bozulur.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M10b — Özel Index Tipleri](../modules/M10b_ozel_index_tipleri.md)

## 🔗 İlgili Kavramlar

- [B-tree Index](B_tree_Index.md)
- `CLUSTER`
- `correlation`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
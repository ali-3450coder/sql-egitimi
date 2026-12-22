---
id: GiST_Index
title: "GiST Index"
type: kavram
tags:
  - gist
  - index
  - aralık
  - knn
  - postgresql
---

# GiST Index

> **Tanım:** Genelleştirilmiş arama ağacı: her düğüm, altındaki değerleri kapsayan bir **özet** (ör. sınırlayıcı kutu, aralık) tutar. Çakışma, kapsama, geometri, `EXCLUDE` kısıtları ve **en yakın komşu** (KNN) sıralaması için kullanılır.

## Nasıl çalışır

- Arama, sorgu koşuluyla özeti çakışan dallara iner; özetler kayıplı olabildiği için yapraktaki satırlar yeniden kontrol edilir.
- Aralık tipleri (`&&`, `@>`, `<@`), geometrik tipler, `tsvector`, `pg_trgm` (`gist_trgm_ops`) ve `btree_gist` ile skaler tipler desteklenir.
- **KNN:** `ORDER BY sutun <-> deger LIMIT k` index'ten en yakından uzağa sırayla okunur (`point`, `pg_trgm` gibi `<->` operatörü olan tiplerde; aralık tiplerinde `<->` yoktur).
- `EXCLUDE USING gist (oda WITH =, donem WITH &&)` çakışan rezervasyonu veritabanı düzeyinde engeller.

## Örnek

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE TABLE rezervasyon (
  oda int, donem tstzrange,
  EXCLUDE USING gist (oda WITH =, donem WITH &&)
);
SELECT ad FROM dukkan ORDER BY konum <-> point(41.0, 29.0) LIMIT 5;  -- KNN
```

## Yaygın hata

GIN ile GiST'i karıştırmak: tam metin/dizi "içerir" sorgularında GIN genelde daha hızlı okur, GiST daha hızlı güncellenir; KNN ve `EXCLUDE` ise yalnız GiST (veya SP-GiST) ile olur. Eşitlik için `btree_gist` eklemeden skaler sütunu `EXCLUDE`'a koymaya çalışmak da yaygın bir hatadır.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M10b — Özel Index Tipleri](../modules/M10b_ozel_index_tipleri.md)
- [M09 — Veri Bütünlüğü](../modules/M09_veri_butunlugu.md)

## 🔗 İlgili Kavramlar

- [GIN Index](GIN_Index.md)
- [BRIN Index](BRIN_Index.md)
- `EXCLUDE_constraint`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
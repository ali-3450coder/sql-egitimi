---
id: GIN_Index
title: "GIN Index"
type: kavram
tags:
  - gin
  - index
  - jsonb
  - fulltext
  - dizi
  - postgresql
---

# GIN Index

> **Tanım:** Ters (inverted) index: her **öğe** (dizi elemanı, jsonb anahtarı/değeri, sözcük, trigram) için o öğeyi içeren satırların listesini tutar. "İçinde X geçen satırlar" sorgularının index'idir.

## Nasıl çalışır

- Bir satır birden çok öğe üretir; her öğe için posting list/tree'ye satır adresi eklenir.
- Desteklenen operatörler **opclass'a** bağlıdır: diziler `@>`, `<@`, `&&`, `=`; `jsonb_ops` `@>`, `?`, `?|`, `?&`, `@?`, `@@`; `jsonb_path_ops` yalnız `@>`, `@?`, `@@`; `tsvector` `@@`; `pg_trgm` `LIKE`/`ILIKE`/`~`.
- Yazma pahalıdır (bir satır = çok index girdisi); `fastupdate` açıkken girdiler önce *pending list*'e yazılır, VACUUM veya liste dolunca ana yapıya taşınır.
- GIN **sıralama yapmaz**: `ORDER BY ... <->` için kullanılamaz.

## Örnek

```sql
CREATE INDEX ix_urun_etiket ON urun USING gin (etiketler);
SELECT * FROM urun WHERE etiketler @> ARRAY['indirim'];
CREATE INDEX ix_ad_trgm ON urun USING gin (ad gin_trgm_ops);  -- pg_trgm eklentisi
SELECT * FROM urun WHERE ad ILIKE '%klavye%';
```

## Yaygın hata

Yoğun yazılan tabloya "her ihtimale karşı" GIN eklemek: her `INSERT`/`UPDATE` onlarca index girdisi üretir. Ayrıca `jsonb_path_ops` ile `?` (anahtar var mı) sorgusunun index kullanacağını beklemek — o opclass `?`'i desteklemez.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M10b — Özel Index Tipleri](../modules/M10b_ozel_index_tipleri.md)

## 🔗 İlgili Kavramlar

- [GiST Index](GiST_Index.md)
- [B-tree Index](B_tree_Index.md)
- `opclass`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
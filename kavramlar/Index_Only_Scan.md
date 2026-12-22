---
id: Index_Only_Scan
title: "Index Only Scan"
type: kavram
tags:
  - index-only-scan
  - covering-index
  - include
  - performans
---

# Index Only Scan

> **Tanım:** Sorgunun ihtiyaç duyduğu tüm sütunlar index'te varsa satırları heap'e gitmeden index'ten okuma. Satırın görünürlüğü için **visibility map** kullanılır; sayfa *all-visible* değilse heap'e yine gidilir (`Heap Fetches`).

## Nasıl çalışır

- Index satırın görünürlük bilgisini (xmin/xmax) taşımaz. Bu yüzden her girdi için sayfanın visibility map'te *all-visible* işaretli olup olmadığına bakılır; değilse heap okunur.
- VACUUM visibility map'i günceller; sık değişen tabloda `Heap Fetches` yüksek kalır ve kazanç kaybolur.
- `INCLUDE` (B-tree PG 11+, GiST PG 12+, SP-GiST PG 14+) arama anahtarı olmayan sütunları yaprağa ekleyerek *covering index* kurar.

## Örnek

```sql
CREATE INDEX ix_siparis_musteri_inc ON siparis (musteri_id) INCLUDE (tutar);
VACUUM siparis;
EXPLAIN (ANALYZE) SELECT musteri_id, tutar FROM siparis WHERE musteri_id = 42;
-- Index Only Scan ... Heap Fetches: 0
```

## Yaygın hata

`SELECT *` yazıp Index Only Scan beklemek (tek eksik sütun planı değiştirir) ya da yeni yüklenmiş, henüz VACUUM görmemiş tabloda `Heap Fetches` = satır sayısı görüp index'i suçlamak.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
- [M17 — Performans Tuning](../modules/M17_performans_tuning.md)
- [CMP-03a — CMP-03a: Planın Dili ve Fiziksel Yerleşim](../modules/CMP03a_plan_dili_fiziksel_yerlesim.md)

## 🔗 İlgili Kavramlar

- [B-tree Index](B_tree_Index.md)
- `visibility_map`
- `covering_index`
- [VACUUM](VACUUM.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
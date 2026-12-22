---
id: B_tree_Index
title: "B-tree Index"
type: kavram
tags:
  - b-tree
  - index
  - postgresql
  - performans
---

# B-tree Index

> **Tanım:** PostgreSQL'in varsayılan index tipi: sıralı, dengeli ağaç. Eşitlik, aralık, `ORDER BY`, `IS NULL` ve (uygun koşulla) önek `LIKE` sorgularını hızlandırır.

## Nasıl çalışır

- Yapraklar anahtarları **sıralı** tutar ve birbirine bağlıdır; aralık sorgusu bir kez aşağı inip yaprak zincirinde ilerler.
- Yükseklik çok yavaş büyür: tipik bir tamsayı index'inde 3 seviye milyonlarca, 4 seviye milyarlarca satıra yeter.
- Çok sütunlu index soldan sağa sıralıdır: `(a, b)` index'i `a = ?` ve `a = ? AND b > ?` için idealdir; yalnız `b` koşulunda ancak zayıf bir *skip/full index scan* olarak kullanılabilir.
- `LIKE 'abc%'` yalnız `C` collation'da ya da `text_pattern_ops` opclass'ıyla index kullanır.

## Örnek

```sql
CREATE INDEX ix_siparis_musteri_tarih ON siparis (musteri_id, tarih);
EXPLAIN SELECT * FROM siparis
WHERE musteri_id = 42 AND tarih >= DATE '2026-01-01' ORDER BY tarih;  -- tek index, sıralama bedava
```

## Yaygın hata

Sütunu fonksiyona sokup index beklemek: `WHERE lower(eposta) = ...` düz `eposta` index'ini kullanamaz → ifade index'i gerekir: `CREATE INDEX ON kullanici (lower(eposta));`. Tablonun büyük bölümünü döndüren sorguda index'in kullanılmaması ise hata değil, doğru karardır.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
- [M10b — Özel Index Tipleri](../modules/M10b_ozel_index_tipleri.md)
- [M17 — Performans Tuning](../modules/M17_performans_tuning.md)

## 🔗 İlgili Kavramlar

- `Seq_Scan`
- `Bitmap_Scan`
- [Index Only Scan](Index_Only_Scan.md)
- `covering_index`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
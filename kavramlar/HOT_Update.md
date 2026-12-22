---
id: HOT_Update
title: "HOT Update (Heap Only Tuple)"
type: kavram
tags:
  - hot-update
  - heap
  - fillfactor
  - mvcc
  - postgresql
---

# HOT Update (Heap Only Tuple)

> **Tanım:** Heap-Only Tuple: hiçbir index'li sütunu değiştirmeyen ve yeni sürümün **aynı sayfaya** sığdığı `UPDATE`'lerde PostgreSQL yeni index girdisi yazmaz; index eski sürümü gösterir, eski sürüm yenisine zincirlenir.

## Nasıl çalışır

- Normal `UPDATE` yeni bir satır sürümü yazar **ve** her index'e yeni girdi ekler. HOT'ta yalnız heap'e yazılır.
- İki koşul: (1) index'lerin kapsadığı hiçbir sütun değişmemeli (PG 16+'da BRIN gibi *özetleyen* index'ler istisna), (2) sayfada yer olmalı.
- `fillfactor` (ör. 80–90) sayfada boşluk bırakarak HOT oranını artırır; zincir, sayfa içi budama (pruning) ile kısaltılır.
- İzleme: `pg_stat_user_tables.n_tup_hot_upd / n_tup_upd`.

## Örnek

```sql
ALTER TABLE oturum SET (fillfactor = 85);   -- yeni sayfalar için geçerli
UPDATE oturum SET son_erisim = now() WHERE id = 7;   -- son_erisim index'li değilse HOT olabilir
SELECT n_tup_upd, n_tup_hot_upd FROM pg_stat_user_tables WHERE relname = 'oturum';
```

## Yaygın hata

Sık güncellenen bir sütuna (ör. `son_erisim`, `durum`) index eklemek ve böylece tablodaki **tüm** güncellemeleri HOT dışı bırakmak. Index eklemeden önce o sütunun güncelleme sıklığını sor.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
- [M13b — MVCC İçten Dışa](../modules/M13b_mvcc_icten_disa.md)

## 🔗 İlgili Kavramlar

- [MVCC (Multi-Version Concurrency Control)](MVCC.md)
- `fillfactor`
- `visibility_map`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
---
id: UPSERT_MERGE
title: "UPSERT ve MERGE"
type: kavram
tags:
  - upsert
  - merge
  - on-conflict
  - postgresql
---

# UPSERT ve MERGE

> **Tanım:** Bir satırı "varsa güncelle, yoksa ekle" işlemini **tek ve yarışsız** bir ifadede yapmak. PostgreSQL'de `INSERT ... ON CONFLICT` (unique kısıta dayanır) ve SQL standardı `MERGE` (birleştirme koşuluna dayanır, PG 15+; `NOT MATCHED BY SOURCE` ve `RETURNING` PG 17+).

## Nasıl çalışır

- `ON CONFLICT (anahtar) DO UPDATE SET x = EXCLUDED.x` çakışmayı **unique index** üzerinden yakalar; eşzamanlı iki istekte biri bekler, sonra güncelleme dalına girer → yarış yok.
- `ON CONFLICT` bir unique kısıt ya da unique index ister; yoksa hata verir.
- `MERGE` dalları sırayla dener; ilk eşleşen dal çalışır. `WHEN NOT MATCHED BY SOURCE` hedefte olup kaynakta olmayan satırlar içindir.
- `MERGE` eşzamanlı eklemelere karşı `ON CONFLICT` kadar korumalı değildir: iki oturum aynı yeni anahtarı ekleyebilir ve biri unique hatası alır.

## Örnek

```sql
INSERT INTO stok (urun_id, adet) VALUES (7, 5)
ON CONFLICT (urun_id) DO UPDATE SET adet = stok.adet + EXCLUDED.adet
RETURNING urun_id, adet, (xmax = 0) AS yeni_mi;
```

## Yaygın hata

Önce `SELECT`, yoksa `INSERT` yazmak (TOCTOU yarışı: iki istek ikisi de "yok" görür). Ya da boş bir kaynak tabloyla `WHEN NOT MATCHED BY SOURCE THEN DELETE` çalıştırıp hedefi boşaltmak.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M09b — UPSERT, MERGE ve JSON](../modules/M09b_upsert_merge_json.md)
- [M09 — Veri Bütünlüğü](../modules/M09_veri_butunlugu.md)

## 🔗 İlgili Kavramlar

- [Snapshot](Snapshot.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)

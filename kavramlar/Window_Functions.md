---
id: Window_Functions
title: "Window Functions"
type: kavram
tags:
  - window
  - over
  - partition-by
  - analitik
  - postgresql
---

# Window Functions

> **Tanım:** Pencere fonksiyonları, satırları `GROUP BY` gibi **birleştirmeden** her satır için ilişkili satırlar kümesi (pencere) üzerinde hesap yapar: sıralama, kümülatif toplam, önceki/sonraki satır, hareketli ortalama.

## Nasıl çalışır

- `fonk() OVER (PARTITION BY ... ORDER BY ... çerçeve)`: `PARTITION BY` grupları ayırır, `ORDER BY` sırayı, çerçeve (`ROWS`/`RANGE`/`GROUPS BETWEEN ...`) hesaba giren satırları belirler.
- `ORDER BY` varken varsayılan çerçeve `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`'dur: aynı sıralama değerine sahip **eş** satırlar birlikte dahil olur.
- Sıralama fonksiyonları: `row_number` (benzersiz), `rank` (boşluklu), `dense_rank` (boşluksuz).
- Pencere fonksiyonları `SELECT` aşamasında hesaplanır; `WHERE` içinde kullanılamaz → alt sorgu/CTE ile sar.

## Örnek

```sql
SELECT * FROM (
  SELECT musteri_id, tarih, tutar,
         row_number() OVER (PARTITION BY musteri_id ORDER BY tarih DESC) AS rn,
         sum(tutar)   OVER (PARTITION BY musteri_id ORDER BY tarih)      AS kumulatif
  FROM siparis
) x WHERE rn = 1;   -- her müşterinin son siparişi
```

## Yaygın hata

`last_value(x) OVER (ORDER BY t)` yazıp bölümün son değerini beklemek: varsayılan çerçeve **geçerli satırda** biter. Doğrusu: `... ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING`.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M12 — Window Functions](../modules/M12_window_functions.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](../modules/M06b_set_lateral.md)
- [CMP-01 — CMP-01: Window Functions Farkları](../modules/CMP01_window_functions_farklari.md)

## 🔗 İlgili Kavramlar

- `PARTITION_BY`
- `Frame_Specs`
- `ROW_NUMBER`
- `WindowAgg`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
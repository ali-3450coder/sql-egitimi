---
id: NOT_IN_Tuzagi
title: "NOT IN NULL Tuzağı"
type: kavram
tags:
  - not-in
  - null
  - anti-join
  - performans
---

# NOT IN NULL Tuzağı

> **Tanım:** `x NOT IN (alt sorgu)`: alt sorgu **en az bir NULL** döndürürse ifade hiçbir satır için TRUE olamaz (eşleşen satırda FALSE, diğerlerinde UNKNOWN) → sorgu **0 satır** döner. `NOT EXISTS` bu tuzağa düşmez.

## Nasıl çalışır

- `x NOT IN (a, b, NULL)` ≡ `x <> a AND x <> b AND x <> NULL`. Son terim her zaman UNKNOWN olduğundan sonuç en iyi ihtimalle UNKNOWN'dur; `WHERE` yalnız TRUE'yu geçirir.
- `x`'in kendisi NULL ise ve alt sorgu boş değilse de sonuç UNKNOWN'dur.
- Alt sorgu **boşsa** `NOT IN` her satır için TRUE döner (x NULL olsa bile).
- `NOT EXISTS (SELECT 1 ... WHERE i.k = d.k)` satır bazında "eşleşen satır var mı" sorar; NULL'lar yalnızca eşleşmez, sonucu zehirlemez. Planner bunu verimli bir *anti join*'e çevirir.

## Örnek

```sql
-- Siparişi olmayan müşteriler
SELECT * FROM musteri m
WHERE m.id NOT IN (SELECT musteri_id FROM siparis);        -- siparis.musteri_id'de tek NULL → 0 satır
SELECT * FROM musteri m
WHERE NOT EXISTS (SELECT 1 FROM siparis s WHERE s.musteri_id = m.id);  -- doğru
```

## Yaygın hata

Testte doğru çalışan `NOT IN` sorgusunun, alt sorgu sütununa ilk NULL girdiği gün **sessizce** boş sonuç vermesi. Sütun `NOT NULL` olsa bile alışkanlık olarak `NOT EXISTS` yaz.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M02 — SELECT Temelleri](../modules/M02_select_temelleri.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](../modules/M06a_subquery_exists.md)
- [M06b — Küme Operatörleri (UNION/INTERSECT/EXCEPT) + LATERAL](../modules/M06b_set_lateral.md)

## 🔗 İlgili Kavramlar

- [NULL Semantiği](NULL_Semantigi.md)
- [Üç Değerli Mantık](Uc_Degerli_Mantik.md)
- `EXISTS`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
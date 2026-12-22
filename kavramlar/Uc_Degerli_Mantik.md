---
id: Uc_Degerli_Mantik
title: "Üç Değerli Mantık"
type: kavram
tags:
  - null
  - mantık
  - unknown
  - where
---

# Üç Değerli Mantık

> **Tanım:** SQL'de mantıksal ifadeler TRUE, FALSE veya **UNKNOWN** olabilir. NULL ile karşılaştırma UNKNOWN üretir; ama UNKNOWN'un sonucu **nerede** kullanıldığına göre değişir: `WHERE` onu reddeder, `CHECK` onu kabul eder.

## Nasıl çalışır

- `AND`: `FALSE AND UNKNOWN` = FALSE; `TRUE AND UNKNOWN` = UNKNOWN.
- `OR`: `TRUE OR UNKNOWN` = TRUE; `FALSE OR UNKNOWN` = UNKNOWN.
- `NOT UNKNOWN` = UNKNOWN.
- Yani NULL içeren her ifade UNKNOWN **değildir**: `NULL OR TRUE` TRUE'dur; `IS NULL`, `IS DISTINCT FROM`, `coalesce` TRUE/FALSE döner.
- **`WHERE`, `JOIN ... ON`, `HAVING`:** yalnız TRUE geçer.
- **`CHECK`:** yalnız FALSE reddedilir — UNKNOWN **geçer**. `CHECK (fiyat > 0)` NULL fiyatı kabul eder; NULL istenmiyorsa ayrıca `NOT NULL` gerekir.

## Örnek

```sql
SELECT (NULL::bool AND false) AS a,   -- false
       (NULL::bool OR  true)  AS b,    -- true
       (NULL::bool OR  false) AS c;    -- NULL (UNKNOWN)
CREATE TABLE u (fiyat numeric CHECK (fiyat > 0));
INSERT INTO u VALUES (NULL);           -- başarılı: CHECK UNKNOWN'u kabul eder
```

## Yaygın hata

`CHECK` kısıtının NULL'u da engellediğini sanmak; ya da `WHERE NOT (durum = 'iptal')` yazıp durumu NULL olan satırların da geleceğini düşünmek.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M02 — SELECT Temelleri](../modules/M02_select_temelleri.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](../modules/M06a_subquery_exists.md)

## 🔗 İlgili Kavramlar

- [NULL Semantiği](NULL_Semantigi.md)
- [NOT IN NULL Tuzağı](NOT_IN_Tuzagi.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
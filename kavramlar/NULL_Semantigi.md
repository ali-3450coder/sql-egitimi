---
id: NULL_Semantigi
title: "NULL Semantiği"
type: kavram
tags:
  - null
  - üç-değerli-mantık
  - unknown
---

# NULL Semantiği

> **Tanım:** SQL'de NULL bir değer değil, "bilinmiyor / yok" işaretidir. NULL ile yapılan karşılaştırmalar UNKNOWN verir; ama SQL'in farklı yerleri NULL'u farklı ele alır.

## Nasıl çalışır

- **Karşılaştırma:** `NULL = NULL` → UNKNOWN. Doğru test `IS NULL` / `IS NOT NULL`; NULL güvenli eşitlik `IS NOT DISTINCT FROM`.
- **Aggregate:** `sum`, `avg`, `count(sutun)` NULL'ları atlar; `count(*)` satır sayar. Tüm girdiler NULL ise `sum` NULL döner, 0 değil.
- **Gruplama/tekrar:** `GROUP BY`, `DISTINCT`, `UNION` NULL'ları **eşit** kabul eder (tek grup).
- **UNIQUE:** varsayılanda birden çok NULL'a izin verir; PG 15+'da `UNIQUE NULLS NOT DISTINCT` ile engellenir.
- **Sıralama:** PostgreSQL'de NULL varsayılanda en **büyük** sayılır (`ASC`'de sonda); `NULLS FIRST/LAST` ile değiştirilir.

## Örnek

```sql
SELECT NULL = NULL          AS esit,      -- NULL (UNKNOWN)
       NULL IS NULL          AS bos,       -- true
       coalesce(NULL, 0) + 1 AS deger;     -- 1
SELECT count(*), count(indirim), sum(indirim) FROM siparis;
```

## Yaygın hata

`WHERE indirim <> 10` yazıp indirimi NULL olan satırların da geleceğini sanmak — gelmez. Niyet buysa: `WHERE indirim IS DISTINCT FROM 10`.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M01 — İlişkisel Model & Küme-Temelli Düşünme](../modules/M01_iliskisel_model.md)
- [M02 — SELECT Temelleri](../modules/M02_select_temelleri.md)
- [M06a — Subquery — Korelasyon, EXISTS/IN, NOT IN NULL Tuzağı](../modules/M06a_subquery_exists.md)
- [M09 — Veri Bütünlüğü](../modules/M09_veri_butunlugu.md)

## 🔗 İlgili Kavramlar

- [Üç Değerli Mantık](Uc_Degerli_Mantik.md)
- [NOT IN NULL Tuzağı](NOT_IN_Tuzagi.md)
- `COALESCE`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
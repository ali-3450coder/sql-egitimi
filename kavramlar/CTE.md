---
id: CTE
title: "CTE (Common Table Expression)"
type: kavram
tags:
  - cte
  - with
  - recursive
  - postgresql
  - sqlite
  - mysql
---

# CTE (Common Table Expression)

> **Tanım:** `WITH ad AS (...)` ile tanımlanan, sorgu içinde ada sahip alt sorgu. PG 12+ bazı CTE'leri ana sorguya **gömer** (inline), bazılarını **bir kez hesaplar** (materialize). `RECURSIVE` ile hiyerarşi ve graf gezilir.

## Nasıl çalışır

PG 12+'da kural:
- CTE **yan etkisizse**, **özyinelemeli değilse** ve sorguda **tek kez** başvuruluyorsa → varsayılan olarak **inline** edilir (dış sorgunun koşulları içeri itilebilir).
- **Birden fazla** kez başvuruluyorsa → varsayılan olarak bir kez hesaplanır (materialize).
- `AS MATERIALIZED` / `AS NOT MATERIALIZED` bu kararı zorlar.
- Veri değiştiren CTE'ler (`WITH x AS (DELETE ... RETURNING ...)`) ve `RECURSIVE` CTE'ler her zaman tam bir kez çalışır.

`RECURSIVE`: önce tohum (anchor) sorgusu, sonra her turda bir önceki turun satırlarıyla özyineli kısım çalışır; yeni satır kalmayınca durur.

## Örnek

```sql
WITH RECURSIVE ast AS (
  SELECT id, yonetici_id, ad, 1 AS seviye FROM personel WHERE id = 1
  UNION ALL
  SELECT p.id, p.yonetici_id, p.ad, a.seviye + 1
  FROM personel p JOIN ast a ON p.yonetici_id = a.id
)
SELECT * FROM ast;
```

## Yaygın hata

(1) "CTE her zaman optimizasyon çiti" sanmak — bu PG 11 ve öncesi için doğruydu. (2) Döngü içeren veride `UNION ALL` ile özyineleme: sonsuz döngü. `UNION` (tekrarı eler), yol dizisiyle döngü kontrolü ya da PG 14+'da `CYCLE` yan tümcesi kullan.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M07 — CTE — Common Table Expressions](../modules/M07_cte.md)
- [M15b — Trigger + PL/pgSQL](../modules/M15b_trigger_plpgsql.md)
- [M18b — Capstone II — Analitik + Tuning + Güvenlik](../modules/M18b_capstone_analitik_tuning.md)

## 🔗 İlgili Kavramlar

- `Writable_CTE`
- `Recursive_CTE`
- `MATERIALIZED`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
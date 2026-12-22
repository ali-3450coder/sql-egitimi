---
id: EXPLAIN_ANALYZE
title: "EXPLAIN ANALYZE"
type: kavram
tags:
  - explain
  - analyze
  - plan
  - postgresql
  - performans
---

# EXPLAIN ANALYZE

> **Tanım:** Sorguyu **gerçekten çalıştırıp** planı tahmini ve gerçek değerlerle birlikte gösterir. `INSERT/UPDATE/DELETE` ile kullanıldığında veri **değişir** — bu yüzden `BEGIN; ... ROLLBACK;` içinde çalıştırılır.

## Nasıl çalışır

- Düz `EXPLAIN` yalnız planı ve tahmini (`cost`, `rows`) gösterir; sorgu çalışmaz.
- `EXPLAIN ANALYZE` her düğüme `actual time=ilk..son`, `rows`, `loops` ekler. `actual time` ve `rows` **döngü başına ortalamadır**; düğümün toplam satırı ≈ `rows × loops`.
- `BUFFERS` seçeneği önbellekten (`hit`) ve diskten (`read`) okunan sayfaları gösterir (PG 17'de açıkça yazılmalı; PG 18'de varsayılan).
- Zamanlama ölçümü ek yük getirir; çok satırlı düğümlerde süre gerçekten biraz şişer (`TIMING OFF` ile azaltılır).

## Örnek

```sql
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) DELETE FROM siparis WHERE tarih < DATE '2020-01-01';
ROLLBACK;  -- silinen satırlar geri gelir
```

## Yaygın hata

(1) Yazan bir ifadeyi `ROLLBACK` sarmalı olmadan `EXPLAIN ANALYZE` ile "denemek" — ifade gerçekten çalışır. (2) İç düğümde `actual time=0.05 rows=1 loops=100000` görüp "0.05 ms" sanmak: o düğümün toplam süresi ≈ 0.05 × 100000 = 5 sn.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M11 — Query Planner + EXPLAIN ANALYZE](../modules/M11_query_planner_explain.md)
- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](../modules/M04a_join_mekanigi.md)
- [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
- [M17 — Performans Tuning](../modules/M17_performans_tuning.md)

## 🔗 İlgili Kavramlar

- `Query_Planner`
- [Cost Model (Maliyet Modeli)](cost_model.md)
- `loops_carpani`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
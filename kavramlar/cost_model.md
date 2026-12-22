---
id: cost_model
title: "Cost Model (Maliyet Modeli)"
type: kavram
tags:
  - cost-model
  - planner
  - istatistik
  - seçicilik
  - postgresql
---

# Cost Model (Maliyet Modeli)

> **Tanım:** Planner her aday planın maliyetini **birimsiz** bir sayıyla tahmin eder ve en ucuzunu seçer. Maliyet, tahmini sayfa okuma ve satır işleme miktarlarının ayarlanabilir katsayılarla çarpımıdır.

## Nasıl çalışır

- Temel katsayılar (varsayılan): `seq_page_cost = 1`, `random_page_cost = 4`, `cpu_tuple_cost = 0.01`, `cpu_index_tuple_cost = 0.005`, `cpu_operator_cost = 0.0025`.
- Örnek: koşullu Seq Scan ≈ `sayfa × seq_page_cost + satır × (cpu_tuple_cost + cpu_operator_cost)`.
- Satır tahmini **seçicilikten** gelir: `pg_stats`'taki `null_frac`, `n_distinct`, en sık değerler (MCV) ve histogram. İstatistikler `ANALYZE` ile toplanır.
- Çok sütunlu koşullarda sütunlar **bağımsız** varsayılır; korelasyonlu sütunlarda tahmin bozulur → `CREATE STATISTICS` (tek tablo içinde) yardımcı olur.
- Katsayılar `SET`, `SET LOCAL`, rol/veritabanı veya (sayfa maliyetleri için) tablespace düzeyinde değiştirilebilir.

## Örnek

```sql
EXPLAIN SELECT * FROM siparis WHERE tutar > 900;
-- Seq Scan on siparis (cost=0.00..20834.00 rows=99600 width=...)
SELECT null_frac, n_distinct, most_common_vals FROM pg_stats
WHERE tablename = 'siparis' AND attname = 'durum';
```

## Yaygın hata

Kötü bir planı katsayılarla (`random_page_cost`, `enable_*`) "düzeltmeye" çalışmak. Yanlış planın en sık nedeni yanlış **satır tahminidir**: önce `EXPLAIN ANALYZE`'de tahmin ile gerçeği karşılaştır, sonra istatistiği düzelt.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M04b — Planner'ın Seçimi — Cost Model](../modules/M04b_planner_secimi.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](../modules/M11_query_planner_explain.md)

## 🔗 İlgili Kavramlar

- [EXPLAIN ANALYZE](EXPLAIN_ANALYZE.md)
- `pg_stats`
- `random_page_cost`
- `Query_Planner`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
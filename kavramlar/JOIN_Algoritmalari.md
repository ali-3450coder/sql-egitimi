---
id: JOIN_Algoritmalari
title: "JOIN Algoritmaları"
type: kavram
tags:
  - join
  - hash-join
  - nested-loop
  - merge-join
  - algoritma
---

# JOIN Algoritmaları

> **Tanım:** PostgreSQL iki tabloyu üç algoritmayla birleştirir: **Nested Loop**, **Hash Join**, **Merge Join**. Planner tahmini satır sayısı, index'ler, sıralı girdi ve `work_mem`'e göre en ucuz olanı seçer.

## Nasıl çalışır

- **Nested Loop:** dış tablonun her satırı için iç tarafta arama yapar. Dış taraf küçük ve iç tarafta index varsa en iyisidir; her tür koşulla (`<`, `BETWEEN`, fonksiyon) çalışır.
- **Hash Join:** küçük tarafı belleğe hash tablosu olarak kurar (*build*), büyük tarafı tek geçişte tarar (*probe*). Yalnız **eşitlik** koşulu; bellek `work_mem × hash_mem_multiplier`'ı aşarsa *batch*'lere bölünüp diske taşar.
- **Merge Join:** iki girdiyi join anahtarına göre sıralı okur ve fermuar gibi birleştirir. Yalnız eşitlik birleşme koşulu (`=`) kullanılabilir; aralık koşulu ancak ek *Join Filter* olur. Girdiler zaten sıralıysa (index) çok ucuzdur.

## Örnek

```sql
EXPLAIN (ANALYZE) SELECT count(*)
FROM siparis s JOIN musteri m ON m.id = s.musteri_id;
-- Hash Join ... Buckets: 262144  Batches: 1  Memory Usage: ...
```

## Yaygın hata

Bir algoritmayı "iyi" diğerini "kötü" sanmak ve üretimde `enable_nestloop = off` gibi bayraklarla planı zorlamak. Yanlış algoritma seçimi neredeyse her zaman **yanlış satır tahmininin** sonucudur; düzeltilecek olan istatistiktir ([cost model](cost_model.md)).

---

## 📚 Bu Kavramı Öğreten Modüller

- [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](../modules/M04a_join_mekanigi.md)
- [M04b — Planner'ın Seçimi — Cost Model](../modules/M04b_planner_secimi.md)
- [M11 — Query Planner + EXPLAIN ANALYZE](../modules/M11_query_planner_explain.md)

## 🔗 İlgili Kavramlar

- `Hash_Join`
- `Nested_Loop`
- `Merge_Join`
- `work_mem`

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
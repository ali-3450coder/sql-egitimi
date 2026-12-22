---
title: "Performans & Index Tasarımı"
type: moc
tags:
  - moc
  - harita
---

# 🗺️ Performans & Index Tasarımı

Sorgu hızlandırmanın sistematik yolu: ölç, darboğazı bul, tek değişiklik yap, yeniden ölç.

---

## Modüller

### 🟠 [M04a — JOIN Mekaniği — Üç Algoritma İçten Dışa](../modules/M04a_join_mekanigi.md)
> Merge 39ms / Hash 52ms / NL 66ms ölçümlü karşılaştırma. work_mem merdiveni, diske taşma cezası ~1.7×.

### 🟠 [M04b — Planner'ın Seçimi — Cost Model](../modules/M04b_planner_secimi.md)
> Maliyet aritmetiği elle doğrulandı: 6400×1 + 1M×0.01 = 16400.00. Bağımsızlık varsayımı çöküşü: tahmin 522 / gerçek 5000.

### 🟠 [M10a — İndeksleme — B-tree ve Seçim Stratejisi](../modules/M10a_btree_secim_stratejisi.md)
> Tez: satır%≠sayfa%. %10 satır → %99.5 sayfa dokunuldu. Seçicilik eşiği %38-40 (folklorun %5-10'unun çok üstünde).

### 🟠 [M10b — Özel Index Tipleri](../modules/M10b_ozel_index_tipleri.md)
> LIKE '%..%' index kullanamaz folkloru kırıldı: gin_trgm_ops ile 56×. BRIN değeri tablonun DÜZENİNDE.

### 🟠 [M11 — Query Planner + EXPLAIN ANALYZE](../modules/M11_query_planner_explain.md)
> Kötü planın ÜÇ sebebi: (a) tahmin hatası → ANALYZE, (b) maliyet hatası → cost param, (c) yeniden yaz → insan. geqo BELİRLENİMCİ kanıtlandı.

### 🔴 [M17 — Performans Tuning](../modules/M17_performans_tuning.md)
> ORDER BY+LIMIT ~650×, denorm okuma ~24×, covering index ~6.5×. 4 index INSERT'i ~11× yavaşlattı — over-indexing gerçek. Teşhis iş akışı: sargable yeniden yazım ~20×, CREATE STATISTICS tahmini 3 → 246 (gerçek 247), work_mem, bölümleme (DETACH 3 ms vs DELETE 362 ms).

### 🔴 [M19 — Operasyon](../modules/M19_operasyon.md)
> İzleme sorguları: pg_stat_statements, pg_stat_activity, kilit bekleme ağacı, şişme ve autovacuum, replikasyon gecikmesi — her birinde "ne aranır".

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
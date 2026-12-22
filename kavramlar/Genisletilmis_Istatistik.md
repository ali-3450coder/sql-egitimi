---
id: Genisletilmis_Istatistik
title: "Genişletilmiş İstatistik"
type: kavram
tags:
  - istatistik
  - planner
  - create-statistics
  - postgresql
---

# Genişletilmiş İstatistik

> **Tanım:** Planner her sütunun istatistiğini ayrı tutar ve koşulları **bağımsız** sayıp seçicilikleri çarpar. Sütunlar birbirine bağlıysa (il → ilçe) tahmin katlarca yanlış çıkar. `CREATE STATISTICS` sütun grupları için ek istatistik toplar.

## Nasıl çalışır

- `dependencies`: işlevsel bağımlılık derecesi (eşitlik koşullarının birlikte seçiciliği).
- `ndistinct`: sütun grubundaki farklı kombinasyon sayısı (`GROUP BY a, b` tahmini).
- `mcv`: en sık değer kombinasyonları.
- İstatistik `ANALYZE` ile toplanır; tanımlamak tek başına yetmez.
- Teşhis: `EXPLAIN ANALYZE`'da tahmini ve gerçek `rows` arasında 10×'ten büyük fark.

## Örnek

```sql
CREATE STATISTICS st_adres (dependencies, ndistinct) ON il, ilce FROM adres;
ANALYZE adres;
-- M17 Örnek 9: tahmin 3 → 246 (gerçek 247); grup tahmini 20000 → 810 (gerçek 810)
```

## Yaygın hata

Yanlış tahmini `enable_nestloop = off` gibi bayraklarla "çözmek": belirtiyi bastırır, nedeni bırakır.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M17 — Performans Tuning (Örnek 9)](../modules/M17_performans_tuning.md)
- [M04b — Planner Seçimi](../modules/M04b_planner_secimi.md)

## 🔗 İlgili Kavramlar

- [Maliyet modeli](cost_model.md)
- [EXPLAIN ANALYZE](EXPLAIN_ANALYZE.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)

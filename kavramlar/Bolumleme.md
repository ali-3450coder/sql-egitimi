---
id: Bolumleme
title: "Bölümleme (Partitioning)"
type: kavram
tags:
  - partitioning
  - bölümleme
  - performans
  - postgresql
---

# Bölümleme (Partitioning)

> **Tanım:** Büyük bir tabloyu bir anahtara (çoğunlukla tarih) göre fiziksel alt tablolara bölmek. Sorgu, bölüm anahtarıyla filtreliyorsa planner ilgisiz bölümleri hiç okumaz (**budama**); eski veri `DETACH`/`DROP` ile anında kaldırılır.

## Nasıl çalışır

- Türler: `RANGE` (tarih), `LIST` (bölge, kiracı), `HASH` (eşit dağıtım).
- Budama plan zamanında (sabit değer) ya da yürütme anında (parametre, `Subplans Removed`) yapılır.
- Bölüm anahtarı koşulda yoksa **her** bölüm taranır; bölümleme hızlandırmaz.
- PK/UNIQUE kısıtları bölüm anahtarını içermek zorundadır.
- Kapsam dışı satır hata verir: `DEFAULT` bölüm ya da gelecek bölümleri önceden oluşturan bir iş gerekir.

## Örnek

```sql
CREATE TABLE olay (id bigint, zaman timestamptz NOT NULL, veri jsonb) PARTITION BY RANGE (zaman);
CREATE TABLE olay_2025 PARTITION OF olay FOR VALUES FROM ('2025-01-01') TO ('2026-01-01');
ALTER TABLE olay DETACH PARTITION olay_2025;   -- arşivle, sonra DROP
```

## Yaygın hata

Her tabloyu "hızlanır" diye bölümlemek: sorgular bölüm anahtarıyla filtrelemiyorsa yalnız planlama yükü ve index sayısı artar.

---

## 📚 Bu Kavramı Öğreten Modüller

- [M17 — Performans Tuning (Örnek 12)](../modules/M17_performans_tuning.md)

## 🔗 İlgili Kavramlar

- [Maliyet modeli](cost_model.md)
- [VACUUM](VACUUM.md)

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)

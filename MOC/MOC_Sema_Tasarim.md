---
title: "Şema Tasarımı & Veri Bütünlüğü"
type: moc
tags:
  - moc
  - harita
---

# 🗺️ Şema Tasarımı & Veri Bütünlüğü

İyi bir şema geçersiz durumu temsil edilemez kılar.

---

## Modüller

### 🟡 [M08 — Şema Tasarımı + Normalizasyon](../modules/M08_normalizasyon.md)
> Üç anomali canlı gösterildi. BCNF bedeli: bağımlılık koruma feda edilebilir. JOIN ~172ms vs tek-tablo ~37ms (~4-5×).

### 🟡 [M09 — Veri Bütünlüğü](../modules/M09_veri_butunlugu.md)
> TOCTOU yarışı canlı kanıtlandı. CHECK(tutar>0) NULL'u kabul eder. Index'siz FK 2 büyüklük mertebesi cezalı.

### 🟢 [M00b — Veri Tipleri, DDL ve DML Temelleri](../modules/M00b_veri_tipleri_ddl_dml.md)
> Şemanın tuğlaları: tip seçimi, kısıt sözdizimi, varsayılanlar, üretilmiş sütunlar.

### 🟠 [M08b — ER Tasarımı, 4NF/5NF, Şema Göçü](../modules/M08b_er_tasarim_migration.md)
> Gereksinim → ER → şema. 4NF/5NF sahte satırları canlı. Göçte her DDL'in kilit seviyesi ölçüldü: NOT VALID + VALIDATE, CONCURRENTLY, expand-contract ile kesintisiz göç.

### 🟠 [M09b — UPSERT, MERGE ve JSON](../modules/M09b_upsert_merge_json.md)
> ON CONFLICT yarışsız ekle-güncelle, MERGE ... NOT MATCHED BY SOURCE kazası, jsonb ne zaman sütun olmalı, GIN jsonb_path_ops.

### 🔴 [M18a — Capstone I — Domain Tasarımı](../modules/M18a_capstone_tasarim.md)
> 10 tablo BCNF, 933K satır gerçekçi veri. Kiracı bütünlüğü açığı: tekil FK çapraz-kiracıya izin verdi, bileşik FK reddetti.

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
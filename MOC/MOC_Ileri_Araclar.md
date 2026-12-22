---
title: "İleri Araçlar"
type: moc
tags:
  - moc
  - harita
---

# 🗺️ İleri Araçlar

View, Materialized View, Trigger, PL/pgSQL ile veritabanı güçlendirme.

---

## Modüller

### 🟠 [M15a — View + Materialized View](../modules/M15a_view_materialized_view.md)
> View = saklanan sorgu, matview = tarifi iliştirilmiş tablo. REFRESH CONCURRENTLY diferansiyel. Matview RLS almaz.

### 🟠 [M15b — Trigger + PL/pgSQL](../modules/M15b_trigger_plpgsql.md)
> SECURITY DEFINER + sabitlenmemiş search_path = ayrıcalık yükseltme canlı gösterildi. Fonksiyon-içi retry para kaybettirir.

### 🟠 [M09b — UPSERT, MERGE ve JSON](../modules/M09b_upsert_merge_json.md)
> INSERT ... ON CONFLICT, MERGE + merge_action(), jsonb operatörleri, JSON_TABLE, jsonb_path_query.

### 🔴 [M18b — Capstone II — Analitik + Tuning + Güvenlik](../modules/M18b_capstone_analitik_tuning.md)
> ticket detay ~150×, cascade DELETE ~29×, RLS sayım ~16×. 3 index yazmayı ~2.5× yavaşlattı.

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
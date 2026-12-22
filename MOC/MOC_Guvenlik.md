---
title: "Güvenlik — Injection, Yetki, RLS"
type: moc
tags:
  - moc
  - harita
---

# 🗺️ Güvenlik — Injection, Yetki, RLS

Savunma derinliği: kanal ayrımı → en az yetki → satır güvenliği.

---

## Modüller

### 🟠 [M16a — Güvenlik I — SQL Injection](../modules/M16a_sql_injection.md)
> 5 vektör canlı: tautology / UNION / hata-tabanlı / boolean-blind / zaman-tabanlı. EXPLAIN bile bilgi sızdırır.

### 🔴 [M16b — Güvenlik II — Yetkilendirme + Row-Level Security](../modules/M16b_yetkilendirme_rls.md)
> Superuser tuzağı: aynı sorgu m16_kiraci_a ile 3 satır, superuser ile 5 satır. HAVUZ SIZMASI: SET → SET LOCAL.

### 🔴 [M19 — Operasyon: Yedek, Geri Yükleme, İzleme, Güvenlik](../modules/M19_operasyon.md)
> pgcrypto ile parola hash'i ve alan şifreleme, pg_hba/SCRAM/TLS, yedeklerin şifrelenmesi, en az ayrıcalıklı işletim.

### 🟠 [M15a — View + Materialized View](../modules/M15a_view_materialized_view.md)
> View = saklanan sorgu, matview = tarifi iliştirilmiş tablo. REFRESH CONCURRENTLY diferansiyel. Matview RLS almaz.

### 🟠 [M15b — Trigger + PL/pgSQL](../modules/M15b_trigger_plpgsql.md)
> SECURITY DEFINER + sabitlenmemiş search_path = ayrıcalık yükseltme canlı gösterildi. Fonksiyon-içi retry para kaybettirir.

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)
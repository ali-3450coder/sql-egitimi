---
title: "Motor Karşılaştırmaları — PG vs MySQL vs SQLite"
type: moc
tags:
  - moc
  - harita
---

# 🗺️ Motor Karşılaştırmaları — PG vs MySQL vs SQLite

Aynı SQL, farklı davranış. Fark iddiaları yazıldıkları sırada iki motorda da koşturuldu. **Not:** MySQL çıktıları bu sürümde yeniden çalıştırılmadı; kendi MySQL 8.4 kurulumunda doğrula. Hızlı başvuru tablosu: [REFERANS/motor_farklari.md](../REFERANS/motor_farklari.md).

---

## Modüller

### 🔴 [CMP-01 — CMP-01: Window Functions Farkları](../modules/CMP01_window_functions_farklari.md)
> SESSİZ FARK: aynı SQL, aynı veri → PG Ayşe(NULL!) / MySQL Ali(90) → en iyi 3'te üç farklı isim. Pencere paylaşımı ~2.05×.

### 🔴 [CMP-02 — CMP-02: Transaction İzolasyon & MVCC Farkları](../modules/CMP02_izolasyon_mvcc_farklari.md)
> Deadlock tespiti: MySQL ~11-17ms (anında) / PG ~1025ms. PG tablo 6.1× şişti, MySQL tablo sabit ama undo 32→64MB.

### 🔴 [CMP-03a — CMP-03a: Planın Dili ve Fiziksel Yerleşim](../modules/CMP03a_plan_dili_fiziksel_yerlesim.md)
> Aynı sorgu, aynı veri, aynı sonuç → PG 14ms, MySQL 990ms (~69×). Fark EXPLAIN ANALYZE'da değil, düz EXPLAIN'de gizli.

### 🔴 [CMP-03b — CMP-03b: Index'in İkinci Yüzü ⭐ MÜFREDAT SONU](../modules/CMP03b_indexin_ikinci_yuzu.md)
> ⭐ Müfredatın kapanış modülü. 'Diske taşma yavaşlatıyor' çıkarımı kontrol deneyiyle çürütüldü. Yedi başarı ölçütü modüllere haritalandı.

---
[⬆️ Ana Sayfa](../SQL_ANASAYFA.md)